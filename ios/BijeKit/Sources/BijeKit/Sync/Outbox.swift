import Foundation

/// Sends the outbox in order. A transient failure (network, 5xx, 401, 408, 429) stops the drain
/// and leaves the queue as is, for the next `flush()` (after a sync, a reconnect, a new send).
/// A definitive 4xx marks that message `failed` and moves on to the next one.
public actor Outbox {
    private let api: APIClient
    private let store: Store
    private let onProgress: @Sendable (_ clientId: String, _ fraction: Double?) -> Void
    private let backgroundActivity: BackgroundActivity?
    /// A message the server refused for good (a definitive 4xx), once marked failed.
    private let onRejected: @Sendable (_ item: OutboxRecord, _ error: APIError) -> Void
    /// A message the server accepted, with its conversation.
    private var onSent: @Sendable (_ conversationId: String) -> Void = { _ in }
    private var draining = false
    /// The store's generation when this outbox was made, for its session (#305): an answer that comes back after a
    /// logout throws `StoreError.wiped` (the drain stops) and writes nothing into the next account's store.
    private let generation: Int
    private var again = false

    /// `onProgress` receives upload fractions 0...1, then nil when the photo's (voice message's, file's, video's) send
    /// is over.
    /// `backgroundActivity` covers each drain, from its start to its end (the app's background task).
    public init(api: APIClient, store: Store,
                onProgress: @escaping @Sendable (_ clientId: String, _ fraction: Double?) -> Void = { _, _ in },
                backgroundActivity: BackgroundActivity? = nil,
                onRejected: @escaping @Sendable (_ item: OutboxRecord, _ error: APIError) -> Void = { _, _ in }) {
        self.api = api
        self.store = store
        generation = store.generation
        self.onProgress = onProgress
        self.backgroundActivity = backgroundActivity
        self.onRejected = onRejected
    }

    public func setOnSent(_ handler: @escaping @Sendable (_ conversationId: String) -> Void) {
        onSent = handler
    }

    /// Returns when the queue is empty or blocked by a transient failure. A call made while a
    /// drain is running only asks for one more pass and returns at once, possibly before the
    /// running drain has finished.
    public func flush() async {
        if draining {
            again = true
            return
        }
        draining = true
        // One activity covers the whole drain, including the passes later calls ask for.
        let end = await backgroundActivity?.begin("Envoi des messages")
        repeat {
            again = false
            await drain()
        } while again
        // Sent, discarded, or synced first: their files go.
        store.sweepOutboxFiles()
        draining = false
        await end?()
    }

    private func drain() async {
        while true {
            // Logged out: the queue now is the next account's, never sent from here.
            guard store.generation == generation else { return }
            let item: OutboxRecord
            do {
                // Again after the read: a wipe between the guard above and this read hands over the next account's entry.
                guard let next = try store.nextPendingOutboxItem(), store.generation == generation else { return }
                item = next
            } catch {
                Log.outbox.error("outbox unreadable: \(String(describing: error))")
                return   // unreadable store: stop rather than spin
            }
            do {
                var mediaId = item.mediaId
                // Once the upload succeeded the media id is stored: a retry does not upload again, unless the
                // server purged it meanwhile (unsent for 24 h): then once more, and the send goes again.
                var uploadedNow = false
                while true {
                    if item.hasUpload, mediaId == nil {
                        guard let uploaded = try await upload(item) else {
                            try store.failOutbox(clientId: item.clientId, generation: generation)
                            break
                        }
                        try store.setOutboxMedia(clientId: item.clientId, mediaId: uploaded, generation: generation)
                        mediaId = uploaded
                        uploadedNow = true
                    }
                    let request = SendMessageRequest(clientId: item.clientId, kind: item.kind, body: item.body,
                                                     mediaId: mediaId, replyToId: item.replyToId,
                                                     locale: SendMessageRequest.deviceLocale)
                    let message: MessageDTO
                    do {
                        message = try await api.sendMessage(conversationId: item.conversationId, request)
                    } catch let error as APIError where error.isUploadedMediaGone && item.hasUpload && !uploadedNow {
                        try store.setOutboxMedia(clientId: item.clientId, mediaId: nil, generation: generation)
                        mediaId = nil
                        continue
                    }
                    try store.completeOutbox(clientId: item.clientId, with: message, generation: generation)
                    if item.hasUpload { onProgress(item.clientId, nil) }
                    onSent(item.conversationId)
                    break
                }
            } catch let error as APIError where error.isDefinitive || (item.gifId != nil && error.code == "gifs_unavailable")
                        || (SlashCommands.isTranslationFailure(error) && item.kind == "text"
                            && SlashCommands.isTranslation(item.body ?? "")) {
                // A Klipy GIF answering 503 `gifs_unavailable` is a definitive failure of that item too (#13):
                // the queue moves on, the retry stays available. So is a `/traduire` the AI could not translate
                // (503 `ai_unavailable`, any 504): its text goes back into the field.
                if item.hasUpload { onProgress(item.clientId, nil) }
                // If the row cannot be marked failed it stays pending: stop, never resend in a loop.
                Log.outbox.notice("send refused: \(String(describing: error))")
                do { try store.failOutbox(clientId: item.clientId, generation: generation) } catch {
                    Log.outbox.error("refused send not marked failed: \(String(describing: error))")
                    return
                }
                onRejected(item, error)
            } catch {
                // Transport error (retried on the next flush) or a store write that failed.
                Log.outbox.notice("send stopped: \(String(describing: error))")
                if item.hasUpload { onProgress(item.clientId, nil) }
                return
            }
        }
    }

    /// Uploads the item's photo, voice message, file, video or GIF: its media id, or nil when its bytes are gone.
    private func upload(_ item: OutboxRecord) async throws -> String? {
        let clientId = item.clientId
        let progress = onProgress
        if let gifId = item.gifId {
            // A GIF of the picker (#13): the server fetches it from Klipy by id.
            return try await api.uploadGif(id: gifId).id
        }
        // A video waits on disk, read from there by the upload; its poster (if any) in the entry.
        if item.kind == "video" {
            let url = store.outboxFileURL(clientId: clientId)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try await api.uploadVideo(url, poster: item.imageData) { progress(clientId, $0) }.id
        }
        // A file's bytes wait on disk, a photo's or a voice message's in the entry.
        guard let bytes = item.kind == "file" ? store.outboxFileData(clientId: clientId) : item.imageData else { return nil }
        if item.kind == "file" {
            let file = item.file ?? FileDTO(name: FileAttachment.defaultName, size: bytes.count, mime: FileAttachment.defaultMime)
            return try await api.uploadFile(bytes, name: file.name, mime: file.mime) { progress(clientId, $0) }.id
        }
        let purpose: MediaPurpose = item.kind == "voice" ? .voice : .message
        return try await api.uploadMedia(bytes, purpose: purpose) { progress(clientId, $0) }.id
    }
}

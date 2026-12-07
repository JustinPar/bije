import Foundation
import GRDB

extension Store {
    /// Optimistic text send: a `pending` message row (shown at once) plus its outbox entry.
    /// Returns the new client id (a lowercase UUID, reused on every retry).
    @discardableResult
    public func enqueueText(conversationId: String, body: String, replyToId: String?, authorId: String,
                            now: Date = Date(), generation: Int? = nil) throws -> String {
        try enqueue(conversationId: conversationId, kind: "text", body: body, imageData: nil,
                    replyToId: replyToId, authorId: authorId, now: now, generation: generation)
    }

    /// Optimistic photo send. `jpeg` is the already prepared upload (see `ImagePreparer`), or an animated GIF or
    /// WebP kept as is with its `image` (#13); it stays in the outbox until the upload succeeds.
    @discardableResult
    public func enqueueImage(conversationId: String, jpeg: Data, caption: String, replyToId: String?,
                             authorId: String, image: ImageDTO? = nil, now: Date = Date(),
                             generation: Int? = nil) throws -> String {
        try enqueue(conversationId: conversationId, kind: "image", body: caption, imageData: jpeg,
                    replyToId: replyToId, authorId: authorId, now: now, image: image, generation: generation)
    }

    /// A GIF chosen in the picker (#13): no bytes, no caption; the pending bubble shows the preview of `gifId`
    /// at the preview's size, the outbox uploads it by id (`purpose=gif`).
    @discardableResult
    public func enqueueGif(conversationId: String, gifId: String, width: Int, height: Int, replyToId: String?,
                           authorId: String, now: Date = Date(), generation: Int? = nil) throws -> String {
        let clientId = UUID().uuidString.lowercased()
        try writer.write { db in
            try checkGeneration(generation)
            let order = try Self.nextLocalOrder(db)
            try MessageRecord(pendingClientId: clientId, conversationId: conversationId, authorId: authorId,
                              kind: "image", body: "", replyToId: replyToId, createdAt: now, localOrder: order,
                              image: ImageDTO(mime: "image/webp", width: width, height: height, animated: true)).insert(db)
            var entry = OutboxRecord(clientId: clientId, conversationId: conversationId, kind: "image", body: "",
                                     replyToId: replyToId, imageData: nil, mediaId: nil, localOrder: order, file: nil)
            entry.gifId = gifId
            try entry.insert(db)
        }
        return clientId
    }

    /// Optimistic voice send (#14). The m4a waits in the outbox (`imageData`) until the upload
    /// succeeds; the pending bubble already shows `durationMs`.
    @discardableResult
    public func enqueueVoice(conversationId: String, audio: Data, durationMs: Int, replyToId: String?,
                             authorId: String, now: Date = Date(), generation: Int? = nil) throws -> String {
        try enqueue(conversationId: conversationId, kind: "voice", body: "", imageData: audio,
                    replyToId: replyToId, authorId: authorId, now: now, voice: VoiceDTO(durationMs: durationMs),
                    generation: generation)
    }

    /// Optimistic file send. The staged copy (`StagedFile`) is moved to `outboxFileURL(clientId:)`, where it
    /// waits until the upload succeeds: up to 25 MB stay out of the database. The pending bubble already
    /// shows its name, type and size; `caption` is the body.
    @discardableResult
    public func enqueueFile(conversationId: String, staged: StagedFile, caption: String, replyToId: String?,
                            authorId: String, now: Date = Date(), generation: Int? = nil) throws -> String {
        try enqueue(conversationId: conversationId, kind: "file", body: caption, imageData: nil,
                    replyToId: replyToId, authorId: authorId, now: now, file: staged.file, moving: staged.url,
                    generation: generation)
    }

    /// Optimistic video send (spec 2026-11-12-video-messages-design.md). The compressed MP4 (`StagedVideo`) is
    /// moved to `outboxFileURL(clientId:)` like a file; its poster waits in the entry (`imageData`), so the pending
    /// bubble shows it at once with the length. `caption` is the body.
    @discardableResult
    public func enqueueVideo(conversationId: String, staged: StagedVideo, caption: String, replyToId: String?,
                             authorId: String, now: Date = Date(), generation: Int? = nil) throws -> String {
        try enqueue(conversationId: conversationId, kind: "video", body: caption, imageData: staged.poster,
                    replyToId: replyToId, authorId: authorId, now: now, moving: staged.url, video: staged.video,
                    generation: generation)
    }

    private func enqueue(conversationId: String, kind: String, body: String, imageData: Data?,
                         replyToId: String?, authorId: String, now: Date, voice: VoiceDTO? = nil,
                         file: FileDTO? = nil, moving fileURL: URL? = nil,
                         image: ImageDTO? = nil, video: VideoDTO? = nil, generation: Int? = nil) throws -> String {
        let clientId = UUID().uuidString.lowercased()
        try writer.write { db in
            try checkGeneration(generation)
            let order = try Self.nextLocalOrder(db)
            try MessageRecord(pendingClientId: clientId, conversationId: conversationId, authorId: authorId,
                              kind: kind, body: body, replyToId: replyToId, createdAt: now,
                              localOrder: order, voice: voice, file: file, image: image, video: video).insert(db)
            var entry = OutboxRecord(clientId: clientId, conversationId: conversationId, kind: kind, body: body,
                                     replyToId: replyToId, imageData: imageData, mediaId: nil,
                                     localOrder: order, file: file)
            entry.video = video
            try entry.insert(db)
            // Last, in the transaction: a file that cannot be moved rolls the rows back, and
            // `sweepOutboxFiles` never sees the file without its entry.
            if let fileURL {
                try FileManager.default.createDirectory(at: outboxFiles, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: fileURL, to: outboxFileURL(clientId: clientId))
            }
        }
        return clientId
    }

    /// Where the file of an outbox entry waits.
    public func outboxFileURL(clientId: String) -> URL {
        outboxFiles.appendingPathComponent(clientId, isDirectory: false)
    }

    /// The bytes of a file waiting in the outbox; nil once it is gone.
    public func outboxFileData(clientId: String) -> Data? {
        try? Data(contentsOf: outboxFileURL(clientId: clientId), options: .mappedIfSafe)
    }

    /// Deletes the files whose outbox entry is gone: sent, discarded, its echo synced before the answer, its
    /// conversation left. Runs under the write lock, like `enqueueFile`'s move, so a file is never taken for
    /// an orphan while its entry is being written.
    public func sweepOutboxFiles() {
        // No file waiting (the usual case): no transaction.
        guard (try? FileManager.default.contentsOfDirectory(atPath: outboxFiles.path))?.isEmpty == false else { return }
        try? writer.write { db in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: outboxFiles.path)) ?? []
            guard !names.isEmpty else { return }
            let queued = Set(try String.fetchAll(db, sql: "SELECT clientId FROM outbox"))
            for name in names where !queued.contains(name) {
                try? FileManager.default.removeItem(at: outboxFileURL(clientId: name))
            }
        }
    }

    /// Oldest outbox entry whose message is still `pending` (failed ones wait for a retry).
    public func nextPendingOutboxItem() throws -> OutboxRecord? {
        try writer.read { db in
            try OutboxRecord.fetchOne(db, sql: """
                SELECT outbox.* FROM outbox
                JOIN messages ON messages.clientId = outbox.clientId AND messages.status = 'pending'
                ORDER BY outbox.localOrder
                LIMIT 1
                """)
        }
    }

    /// Upload done: keep the media id on the outbox entry and on the pending bubble. The JPEG
    /// bytes stay until `completeOutbox`, so the bubble still renders if the POST is delayed.
    /// nil forgets it: the server no longer has it (purged unsent after 24 h), the next attempt uploads again.
    public func setOutboxMedia(clientId: String, mediaId: String?, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try db.execute(sql: "UPDATE outbox SET mediaId = ? WHERE clientId = ?", arguments: [mediaId, clientId])
            try db.execute(sql: "UPDATE messages SET mediaId = ? WHERE clientId = ? AND status <> 'sent'",
                           arguments: [mediaId, clientId])
        }
    }

    /// Server acknowledged (201 new or 200 already known): the pending row becomes the server row.
    public func completeOutbox(clientId: String, with message: MessageDTO, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.upsertMessage(db, message)
            _ = try OutboxRecord.deleteOne(db, key: clientId)
        }
        try? FileManager.default.removeItem(at: outboxFileURL(clientId: clientId))
    }

    /// Definitive 4xx: the message shows as failed with a retry button; the outbox entry is kept.
    public func failOutbox(clientId: String, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try db.execute(sql: "UPDATE messages SET status = 'failed' WHERE clientId = ? AND status = 'pending'",
                           arguments: [clientId])
        }
    }

    /// "Réessayer": back to pending, moved to the end of the queue (and of the conversation).
    public func retryOutbox(clientId: String, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            let order = try Self.nextLocalOrder(db)
            try db.execute(sql: "UPDATE messages SET status = 'pending', localOrder = ? WHERE clientId = ? AND status = 'failed'",
                           arguments: [order, clientId])
            try db.execute(sql: "UPDATE outbox SET localOrder = ? WHERE clientId = ?", arguments: [order, clientId])
        }
    }

    /// Abandon a failed send ("Supprimer" on a failed bubble).
    public func discardOutbox(clientId: String, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            _ = try OutboxRecord.deleteOne(db, key: clientId)
            try db.execute(sql: "DELETE FROM messages WHERE clientId = ? AND status <> 'sent'", arguments: [clientId])
        }
        try? FileManager.default.removeItem(at: outboxFileURL(clientId: clientId))
    }

    /// JPEG of a photo (or a video's poster) that is still uploading, for the optimistic bubble.
    public func pendingImageData(clientId: String) throws -> Data? {
        try writer.read { db in
            try Data.fetchOne(db, sql: "SELECT imageData FROM outbox WHERE clientId = ?", arguments: [clientId])
        }
    }
}

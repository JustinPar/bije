import Foundation

/// Sends a share from the extension (spec `2026-10-16-share-to-bije-design.md`), which has no outbox: the messages
/// of `SharePlan`, one at a time and in order, straight through the API. It remembers how many left, so a send
/// that stopped on a failure resumes after them, and nothing leaves twice: the message under way keeps its
/// client id and its uploaded media across attempts, so one the server stored but whose answer was lost
/// is not stored again (the server dedupes on the client id), nor uploaded again.
public actor ShareSender {
    /// A shared photo, video or file, copied into the extension's temporary folder.
    public struct Item: Equatable, Sendable {
        public var url: URL
        public var name: String
        public var mime: String
        /// Bytes of the copy.
        public var size: Int

        public init(url: URL, name: String, mime: String, size: Int) {
            self.url = url
            self.name = name
            self.mime = mime
            self.size = size
        }

        public var kind: ShareKind { ShareKind.of(mime: mime) }
        public var attachment: ShareAttachment { ShareAttachment(name: name, size: size, kind: kind) }
    }

    private let api: APIClient
    private let makeClientId: @Sendable () -> String
    /// Where shared videos are compressed (the sheet's own folder, emptied when it closes).
    private let videoDirectory: URL
    /// Compresses one video into a new folder of the directory given (`prepareVideo(at:in:)`).
    private let videoPreparation: @Sendable (_ video: URL, _ directory: URL) async throws -> StagedVideo
    /// Messages of the plan already sent.
    public private(set) var sent = 0
    /// The message being sent (the one after `sent`): its client id, and its upload once done.
    private var underWay: (clientId: String, upload: (kind: String, mediaId: String)?)?
    /// The video of the message under way, once compressed: a send that stopped does not compress it again.
    private var prepared: (source: URL, video: StagedVideo)?

    public init(api: APIClient, makeClientId: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
                videoDirectory: URL = StagedVideo.defaultDirectory,
                prepareVideo: @escaping @Sendable (_ video: URL, _ directory: URL) async throws -> StagedVideo
                    = { try await ShareSender.prepareVideo(at: $0, in: $1) }) {
        self.api = api
        self.makeClientId = makeClientId
        self.videoDirectory = videoDirectory
        videoPreparation = prepareVideo
    }

    /// The composer's preparation (#356): read (5 minutes at most), compressed with its poster (100 Mo at most),
    /// streaming from and to disk, so the extension's small memory is enough. `VideoMessageError` when refused.
    public static func prepareVideo(at url: URL, in directory: URL) async throws -> StagedVideo {
        #if canImport(AVFoundation)
        let source = try await VideoPreparer.inspect(url)
        return try await VideoPreparer.prepare(source, directory: directory)
        #else
        throw VideoMessageError.unreadable
        #endif
    }

    /// Sends what is left of the plan for `text` and `items`. `progress` gets each upload's fraction, 0...1.
    /// Throws at the first failure (`ShareRefusal` for an item that cannot leave, else the API's error).
    public func send(text: String, items: [Item], to conversationId: String,
                     progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let plan = SharePlan.messages(text: text, attachmentCount: items.count)
        for message in plan.dropFirst(sent) {
            let clientId = underWay?.clientId ?? makeClientId()
            if underWay == nil { underWay = (clientId, nil) }
            let request: SendMessageRequest
            switch message {
            case .text(let body):
                request = SendMessageRequest(clientId: clientId, kind: "text", body: body, mediaId: nil, replyToId: nil,
                                             locale: SendMessageRequest.deviceLocale)
            case .attachment(let index, let caption):
                let uploaded: (kind: String, mediaId: String)
                if let done = underWay?.upload {
                    uploaded = done
                } else {
                    uploaded = try await upload(items[index], progress: progress)
                    underWay = (clientId, uploaded)
                }
                request = SendMessageRequest(clientId: clientId, kind: uploaded.kind, body: caption,
                                             mediaId: uploaded.mediaId, replyToId: nil,
                                             locale: SendMessageRequest.deviceLocale)
            }
            _ = try await api.sendMessage(conversationId: conversationId, request)
            sent += 1
            underWay = nil
        }
    }

    /// A photo goes the photo path: an animated GIF or WebP the server accepts as is, anything else as a JPEG
    /// ≤ 2048 px. An MP4, MOV or M4V video goes the composer's way (`uploadVideo`). A photo that path refuses and a
    /// file leave as they are, 25 Mo at most.
    private func upload(_ item: Item, progress: @escaping @Sendable (Double) -> Void) async throws -> (kind: String, mediaId: String) {
        if item.kind == .video { return ("video", try await uploadVideo(item, progress: progress)) }
        // A file over the limit is refused before it is read (the extension's memory is small).
        if item.kind != .photo, item.size > FileAttachment.maxBytes { throw ShareRefusal(SharePlan.tooLarge(name: item.name)) }
        let data: Data
        do {
            data = try Data(contentsOf: item.url, options: .mappedIfSafe)
        } catch {
            throw ShareRefusal("Impossible de lire « \(item.name) ».")
        }
        if item.kind == .photo, let photo = Self.photo(data) {
            return ("image", try await api.uploadMedia(photo, purpose: .message, progress: progress).id)
        }
        if data.count > FileAttachment.maxBytes { throw ShareRefusal(SharePlan.tooLarge(name: item.name)) }
        if data.isEmpty { throw ShareRefusal(SharePlan.empty(name: item.name)) }
        return ("file", try await api.uploadFile(data, name: item.name, mime: item.mime, progress: progress).id)
    }

    /// Compressed (once, kept across attempts), then sent from its file with its poster, as a `video` message. Its
    /// compressed copy goes once uploaded. A refusal names the video (`SharePlan.videoRefusal`).
    private func uploadVideo(_ item: Item, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        let staged: StagedVideo
        if let prepared, prepared.source == item.url {
            staged = prepared.video
        } else {
            prepared?.video.discard()
            prepared = nil
            do {
                staged = try await videoPreparation(item.url, videoDirectory)
            } catch let error as VideoMessageError {
                throw ShareRefusal(SharePlan.videoRefusal(error, name: item.name))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw ShareRefusal(SharePlan.videoRefusal(.preparationFailed, name: item.name))
            }
            prepared = (source: item.url, video: staged)
        }
        let mediaId = try await api.uploadVideo(staged.url, poster: staged.poster, progress: progress).id
        staged.discard()
        prepared = nil
        return mediaId
    }

    /// The bytes `POST /media` gets for a photo, or nil when the photo path refuses it.
    static func photo(_ data: Data) -> Data? {
        if let animated = AnimatedImageSniffer.sniff(data) {
            return (try? AnimatedImageSniffer.check(data, animated)) == nil ? nil : data
        }
        return try? ImagePreparer.prepare(data).jpeg
    }
}

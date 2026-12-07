import GRDB
import UniformTypeIdentifiers
import XCTest
@testable import BijeKit

/// Video messages in BijeKit (spec 2026-11-12-video-messages-design.md): shared rules, wire shape, local base,
/// outbox.
final class VideoMessageTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("videos-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: scratch)
    }

    /// An in-memory store whose outbox files stay under the scratch folder.
    private func makeStore() throws -> Store {
        let store = try Store(writer: DatabaseQueue(), outboxFiles: scratch.appendingPathComponent("outbox", isDirectory: true))
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        return store
    }

    /// A prepared video as `VideoPreparer` leaves it: an MP4 in its own folder, a poster, its data.
    private func staged(bytes: Data = Data([0, 0, 0, 24]), poster: Data? = Data([0xFF, 0xD8, 0xFF])) throws -> StagedVideo {
        let url = try StagedVideo.makeDestination(in: scratch.appendingPathComponent("staged", isDirectory: true))
        try bytes.write(to: url)
        return StagedVideo(url: url, poster: poster,
                           video: VideoDTO(durationMs: 42_000, width: 720, height: 1280, size: bytes.count, poster: poster != nil))
    }

    private func videoMessage(_ id: String = "v1", body: String = "", durationMs: Int = 42_000, seq: Int64 = 1) -> MessageDTO {
        var message = Make.message(id, in: "g", seq: seq, body: body)
        message.kind = "video"
        message.mediaId = "m-\(id)"
        message.video = VideoDTO(durationMs: durationMs, width: 720, height: 1280, size: 8_421_337, poster: true)
        return message
    }

    // MARK: Shared rules

    /// Shared cases (`contract/cases/videos.json`, read by every client).
    func testSharedCases() throws {
        struct Cases: Decodable {
            struct Duration: Decodable { let ms: Int; let label: String }
            struct Preview: Decodable { let body: String; let duration_ms: Int; let label: String }
            struct Target: Decodable { let width: Int; let height: Int; let target: [Int] }
            struct Accepted: Decodable { let ms: Int; let accepted: Bool }
            let durations: [Duration]
            let previews: [Preview]
            let target_sizes: [Target]
            let accepted_durations: [Accepted]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/videos.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.durations.isEmpty)
        XCTAssertFalse(cases.previews.isEmpty)
        XCTAssertFalse(cases.target_sizes.isEmpty)
        XCTAssertFalse(cases.accepted_durations.isEmpty)
        for item in cases.durations {
            XCTAssertEqual(VideoMessage.duration(ms: item.ms), item.label, "\(item.ms)")
        }
        for item in cases.previews {
            XCTAssertEqual(VideoMessage.preview(body: item.body, durationMs: item.duration_ms), item.label, item.body)
            XCTAssertEqual(Queries.previewText(kind: "video", body: item.body, deleted: false, videoDurationMs: item.duration_ms),
                           item.label, item.body)
        }
        for item in cases.target_sizes {
            let size = VideoMessage.targetSize(width: item.width, height: item.height)
            XCTAssertEqual(size.map { [$0.width, $0.height] }, item.target, "\(item.width)×\(item.height)")
        }
        for item in cases.accepted_durations {
            XCTAssertEqual(VideoMessage.isAccepted(durationMs: item.ms), item.accepted, "\(item.ms)")
        }
    }

    /// `upload_progress` (#355): from the bytes, and from the fraction the upload reports.
    func testUploadProgressMatchesTheSharedCases() throws {
        struct Cases: Decodable {
            struct Progress: Decodable { let sent: Int64; let total: Int64; let percent: Int }
            let upload_progress: [Progress]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/videos.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url)).upload_progress
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            XCTAssertEqual(VideoMessage.uploadPercent(sent: item.sent, total: item.total), item.percent, "\(item.sent)/\(item.total)")
            if item.total > 0 {
                let fraction = min(1, Double(item.sent) / Double(item.total))
                XCTAssertEqual(VideoMessage.uploadPercent(fraction: fraction), item.percent, "\(item.sent)/\(item.total)")
            }
        }
        // The floating point division never costs a percent.
        for sent in stride(from: Int64(0), through: 8_000_000, by: 80_000) {
            XCTAssertEqual(VideoMessage.uploadPercent(fraction: Double(sent) / 8_000_000),
                           VideoMessage.uploadPercent(sent: sent, total: 8_000_000), "\(sent)")
        }
        XCTAssertEqual(VideoMessage.uploadPercent(fraction: .nan), 0)
        XCTAssertEqual(VideoMessage.uploadPercent(fraction: -0.5), 0)
    }

    func testTheRingShowsWhileBytesLeaveTheIndicatorBeforeAndAfter() {
        XCTAssertEqual(VideoMessage.uploadPhase(fraction: nil), .working, "nothing counted yet")
        XCTAssertEqual(VideoMessage.uploadPhase(fraction: 0), .sending(percent: 0))
        XCTAssertEqual(VideoMessage.uploadPhase(fraction: 0.42), .sending(percent: 42))
        XCTAssertEqual(VideoMessage.uploadPhase(fraction: 0.999), .sending(percent: 99))
        XCTAssertEqual(VideoMessage.uploadPhase(fraction: 1), .working, "all sent: the server's answer is awaited")
        XCTAssertEqual(VideoMessage.uploadLabel(percent: 42), "42\u{202F}%")
        XCTAssertEqual(VideoMessage.uploadSpoken(percent: 7), "Envoi de la vidéo, 7\u{202F}%")
    }

    /// The outbox hands each fraction of a video's upload over, then nil once it is sent (a relaunch starts again).
    func testTheOutboxReportsAVideosProgress() async throws {
        let store = try makeStore()
        let clientId = try store.enqueueVideo(conversationId: "g", staged: try staged(), caption: "", replyToId: nil,
                                              authorId: Make.me)
        let api = FakeAPIClient()
        api.videoUploadHandler = { _, _ in UploadResponse(id: "a1", width: 720, height: 1280, size: 4, mime: "video/mp4") }
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind, body: "",
                       mediaId: request.mediaId, clientId: request.clientId, createdAt: Make.t0)
        }
        let reported = VideoProgressLog()
        await Outbox(api: api, store: store, onProgress: { id, fraction in reported.append(id, fraction) }).flush()
        XCTAssertEqual(reported.entries.map { $0.0 }, [clientId, clientId, clientId])
        XCTAssertEqual(reported.entries.map { $0.1 }, [0.5, 1, nil])
    }

    func testOnlyAFilmIsAVideoNotALivePhoto() {
        XCTAssertTrue(VideoMessage.isVideo(contentTypes: [.quickTimeMovie]))
        XCTAssertTrue(VideoMessage.isVideo(contentTypes: [.mpeg4Movie]))
        XCTAssertFalse(VideoMessage.isVideo(contentTypes: [.livePhoto, .quickTimeMovie]), "a Live Photo")
        XCTAssertFalse(VideoMessage.isVideo(contentTypes: [.quickTimeMovie, .heic]), "a Live Photo, its film first")
        XCTAssertFalse(VideoMessage.isVideo(contentTypes: [.jpeg]))
        XCTAssertFalse(VideoMessage.isVideo(contentTypes: []))
    }

    func testTargetSizeRefusesNoSize() {
        XCTAssertNil(VideoMessage.targetSize(width: 0, height: 1080))
        XCTAssertNil(VideoMessage.targetSize(width: 1920, height: -1))
    }

    func testPreviewsAndTexts() {
        XCTAssertEqual(VideoMessage.preview(body: "", durationMs: nil), "🎬 Vidéo")
        XCTAssertEqual(VideoMessage.preview(body: "**Le** match", durationMs: 1000), "🎬 Le match", "shortened like a photo's")
        XCTAssertEqual(Queries.previewText(kind: "video", body: "Jules", deleted: true, videoDurationMs: 42_000), "Message supprimé")
        XCTAssertEqual(ReactionStats.starText(kind: "video", body: ""), "🎬 Vidéo")
        XCTAssertEqual(ReactionStats.starText(kind: "video", body: " Jules "), "🎬 Jules")
        XCTAssertEqual(MessageSearch.pictogram(kind: "video"), "🎬")
        let video = VideoDTO(durationMs: 42_000, width: 720, height: 1280, size: 10, poster: true)
        XCTAssertEqual(VideoMessage.spoken(video, caption: ""), "Vidéo, 0:42")
        XCTAssertEqual(VideoMessage.spoken(video, caption: "Le **premier** pas"), "Vidéo, 0:42. Le premier pas")
        XCTAssertEqual(VideoMessage.spoken(nil, caption: ""), "Vidéo")
        let label = MessageText.accessibilityLabel(authorName: "Léa", isMine: false, date: Make.t0, kind: "video", body: "",
                                                   deleted: false, status: .sent, video: video)
        XCTAssertTrue(label.hasSuffix(" : Vidéo, 0:42"), label)
    }

    /// `saved_texts` (#357): photos, videos, or « médias » for a mix.
    func testSavedTextMatchesTheSharedCases() throws {
        struct Cases: Decodable {
            struct Saved: Decodable { let photos: Int; let videos: Int; let saved: Int; let label: String }
            let saved_texts: [Saved]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/videos.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url)).saved_texts
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            XCTAssertEqual(SharedMedia.savedText(.media, saved: item.saved, total: item.photos + item.videos, videos: item.videos),
                           item.label, "\(item.photos) + \(item.videos), \(item.saved)")
        }
        XCTAssertEqual(SharedMedia.savedText(.media, saved: 2, total: 2), "2 photos enregistrées", "photos by default")
        XCTAssertEqual(SharedMedia.savedText(.files, saved: 2, total: 2, videos: 2), "2 fichiers enregistrés", "files stay files")
    }

    func testBubbleSizeKeepsTheProportionsOr16By9() {
        XCTAssertEqual(VideoMessage.bubbleSize(width: 1280, height: 720), BubbleImageSize.fitted(width: 1280, height: 720))
        XCTAssertEqual(VideoMessage.bubbleSize(width: 720, height: 1280), BubbleImageSize.fitted(width: 720, height: 1280))
        XCTAssertEqual(VideoMessage.bubbleSize(width: 0, height: 0), CGSize(width: 240, height: 135))
    }

    func testLocalAlertShowsTheCaptionOrTheLength() {
        var message = videoMessage()
        func body() -> String? {
            LocalAlert.content(for: message, me: Make.me, myName: "Moi", memberNames: ["Tom"], authorName: "Tom",
                               authorIsHuman: true,
                               conversation: LocalAlert.Conversation(kind: "direct", title: nil, mutedUntil: nil),
                               now: Make.t0.addingTimeInterval(5))?.body
        }
        XCTAssertEqual(body(), "🎬 Vidéo (0:42)")
        message.body = "Le premier pas de Jules"
        XCTAssertEqual(body(), "🎬 Le premier pas de Jules")
    }

    func testRefusalsAndTheirMessages() {
        XCTAssertNoThrow(try VideoMessage.check(durationMs: 305_000))
        XCTAssertThrowsError(try VideoMessage.check(durationMs: 305_001)) { XCTAssertEqual($0 as? VideoMessageError, .tooLong) }
        XCTAssertNoThrow(try VideoMessage.check(size: VideoMessage.maxBytes))
        XCTAssertThrowsError(try VideoMessage.check(size: VideoMessage.maxBytes + 1)) {
            XCTAssertEqual($0 as? VideoMessageError, .tooLarge)
        }
        XCTAssertEqual(UserFacingError.message(for: VideoMessageError.tooLong), "Cette vidéo est trop longue : 5 minutes au plus.")
        XCTAssertEqual(UserFacingError.message(for: VideoMessageError.unreadable), "Impossible de lire cette vidéo.")
        XCTAssertEqual(UserFacingError.message(for: VideoMessageError.tooLarge), "Cette vidéo est trop lourde : 100 Mo au plus.")
        XCTAssertEqual(UserFacingError.message(for: VideoMessageError.preparationFailed), "Impossible de préparer cette vidéo.")
    }

    // MARK: Wire

    func testFixtureDecodes() throws {
        let message = try Fixture.decode(MessageDTO.self, "video_message")
        XCTAssertEqual(message.kind, "video")
        XCTAssertEqual(message.body, "Le premier pas de Jules")
        XCTAssertEqual(message.video, VideoDTO(durationMs: 42_000, width: 720, height: 1280, size: 8_421_337,
                                               mime: "video/mp4", poster: true))
        XCTAssertNil(message.image)
        XCTAssertNil(message.file)
        // Every other message carries `video: null`; an older server omits the key.
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "message").video)
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "file_message").video)
        let json = #"{"id":"m","conversation_id":"g","seq":1,"author_id":"tom","kind":"text","body":"Salut","media_id":null,"reply_to_id":null,"client_id":null,"created_at":"2026-10-14T10:00:00Z","edited_at":null,"deleted_at":null}"#
        XCTAssertNil(try BijeJSON.decoder().decode(MessageDTO.self, from: Data(json.utf8)).video)
    }

    func testMultipartFileSendsThePurposeThenThePosterThenTheVideo() throws {
        let video = scratch.appendingPathComponent("in.mp4")
        try Data("MP4DATA".utf8).write(to: video)
        let body = try MultipartFile.video(video, poster: Data("JPG".utf8), directory: scratch, boundary: "XYZ")
        let text = String(decoding: try Data(contentsOf: body.url), as: UTF8.self)
        XCTAssertEqual(text, """
            --XYZ\r
            Content-Disposition: form-data; name="purpose"\r
            \r
            video\r
            --XYZ\r
            Content-Disposition: form-data; name="poster"; filename="poster.jpg"\r
            Content-Type: image/jpeg\r
            \r
            JPG\r
            --XYZ\r
            Content-Disposition: form-data; name="file"; filename="video.mp4"\r
            Content-Type: video/mp4\r
            \r
            MP4DATA\r
            --XYZ--\r

            """)
        XCTAssertEqual(body.contentType, "multipart/form-data; boundary=XYZ")
        body.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: body.url.path))
        // Without a poster, no `poster` part.
        let bare = try MultipartFile.video(video, poster: nil, directory: scratch, boundary: "XYZ")
        XCTAssertFalse(String(decoding: try Data(contentsOf: bare.url), as: UTF8.self).contains("poster"))
        bare.remove()
    }

    // MARK: Local base

    /// Videos may already be on the server: an updated app must resync them with their length and size.
    func testMigrationAddsColumnsAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v28-translation")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "messages").map(\.name).contains("video"))
            XCTAssertTrue(try db.columns(in: "outbox").map(\.name).contains("video"))
        }
    }

    func testVideoSurvivesTheStoreAndShowsInPreviews() throws {
        let store = try Store.inMemory()
        let video = videoMessage()
        let reply = Make.message("r1", in: "g", seq: 2, body: "Bravo", replyTo: "v1")
        try store.applySnapshot(Make.snapshot(messages: [video, reply]), cursor: 10)
        XCTAssertEqual(try store.reader.read { db in try MessageRecord.fetchOne(db, key: "v1") }?.video, video.video)
        let rows = try store.reader.read { db in try Queries.messagePage(db, conversationId: "g", me: Make.me, limit: 10) }
        XCTAssertEqual(rows.first { $0.message.id == "r1" }?.reply?.text, "🎬 Vidéo (0:42)")
        try store.applySnapshot(Make.snapshot(messages: [videoMessage(body: "Jules", seq: 3)]), cursor: 11)
        let items = try store.reader.read { db in try Queries.conversationList(db, me: Make.me) }
        XCTAssertEqual(items.first?.lastMessage?.text, "🎬 Jules")
    }

    // MARK: Outbox

    func testVideoIsMovedIntoTheOutboxUploadedWithItsPosterThenSent() async throws {
        let store = try makeStore()
        let video = try staged(bytes: Data([1, 2, 3]))
        let clientId = try store.enqueueVideo(conversationId: "g", staged: video, caption: "Jules", replyToId: nil,
                                              authorId: Make.me)
        XCTAssertFalse(FileManager.default.fileExists(atPath: video.url.path), "moved, not copied")
        XCTAssertEqual(try Data(contentsOf: store.outboxFileURL(clientId: clientId)), Data([1, 2, 3]))
        let pendingRow = try await store.reader.read { db in try MessageRecord.fetchOne(db, key: MessageRecord.localId(clientId: clientId)) }
        let pending = try XCTUnwrap(pendingRow)
        XCTAssertEqual(pending.kind, "video")
        XCTAssertEqual(pending.body, "Jules")
        XCTAssertEqual(pending.video, video.video, "the pending bubble shows its length at once")
        let entry = try await store.reader.read { db in try OutboxRecord.fetchOne(db, key: clientId) }
        XCTAssertEqual(entry?.video, video.video)
        XCTAssertEqual(entry?.imageData, video.poster, "the poster waits in the entry")
        let page = try await store.reader.read { db in try Queries.messagePage(db, conversationId: "g", me: Make.me, limit: 10) }
        XCTAssertEqual(page.first?.pendingImage, video.poster, "the pending bubble shows the poster")

        let api = FakeAPIClient()
        api.videoUploadHandler = { data, poster in
            XCTAssertEqual(data, Data([1, 2, 3]))
            XCTAssertEqual(poster, Data([0xFF, 0xD8, 0xFF]))
            return UploadResponse(id: "a1", width: 720, height: 1280, size: 3, mime: "video/mp4", durationMs: 42_000)
        }
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind,
                       body: request.body ?? "", mediaId: request.mediaId, clientId: request.clientId, createdAt: Make.t0,
                       video: VideoDTO(durationMs: 42_000, width: 720, height: 1280, size: 3, poster: true))
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("upload") }, ["upload:video"])
        XCTAssertEqual(api.sentRequests.first?.kind, "video")
        XCTAssertEqual(api.sentRequests.first?.mediaId, "a1")
        XCTAssertEqual(api.sentRequests.first?.body, "Jules")
        let sentRow = try await store.reader.read { db in try MessageRecord.fetchOne(db, key: "s1") }
        XCTAssertEqual(sentRow?.status, .sent)
        XCTAssertEqual(sentRow?.video?.durationMs, 42_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.outboxFileURL(clientId: clientId).path), "sent: its file goes")
    }

    func testAVideoWithoutPosterIsUploadedWithoutOne() async throws {
        let store = try makeStore()
        try store.enqueueVideo(conversationId: "g", staged: try staged(poster: nil), caption: "", replyToId: nil, authorId: Make.me)
        let api = FakeAPIClient()
        api.videoUploadHandler = { _, poster in
            XCTAssertNil(poster)
            return UploadResponse(id: "a1", width: 0, height: 0, size: 4, mime: "video/mp4")
        }
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind, body: "",
                       mediaId: request.mediaId, clientId: request.clientId, createdAt: Make.t0)
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.sentRequests.count, 1)
    }

    func testAMissingVideoFailsTheSend() async throws {
        let store = try makeStore()
        let clientId = try store.enqueueVideo(conversationId: "g", staged: try staged(), caption: "", replyToId: nil,
                                              authorId: Make.me)
        try FileManager.default.removeItem(at: store.outboxFileURL(clientId: clientId))
        let api = FakeAPIClient()
        await Outbox(api: api, store: store).flush()
        XCTAssertTrue(api.calls.isEmpty, "nothing to upload")
        let row = try await store.reader.read { db in try MessageRecord.fetchOne(db, key: MessageRecord.localId(clientId: clientId)) }
        XCTAssertEqual(row?.status, .failed)
    }

    func testTooLargeIsRefusedForGood() async throws {
        let store = try makeStore()
        let clientId = try store.enqueueVideo(conversationId: "g", staged: try staged(), caption: "", replyToId: nil,
                                              authorId: Make.me)
        let api = FakeAPIClient()
        api.videoUploadHandler = { _, _ in throw APIError.http(status: 413, code: "media_too_large", message: "video exceeds 100 MB") }
        await Outbox(api: api, store: store).flush()
        let row = try await store.reader.read { db in try MessageRecord.fetchOne(db, key: MessageRecord.localId(clientId: clientId)) }
        XCTAssertEqual(row?.status, .failed)
        XCTAssertTrue(api.sentRequests.isEmpty)
    }

    func testStagedVideoDiscardTakesItsFolder() throws {
        let video = try staged()
        XCTAssertEqual(video.url.lastPathComponent, "video.mp4")
        video.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: video.url.deletingLastPathComponent().path))
    }
}

/// What the outbox reported, from its task.
private final class VideoProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _entries: [(String, Double?)] = []
    var entries: [(String, Double?)] { lock.withLock { _entries } }
    func append(_ clientId: String, _ fraction: Double?) { lock.withLock { _entries.append((clientId, fraction)) } }
}

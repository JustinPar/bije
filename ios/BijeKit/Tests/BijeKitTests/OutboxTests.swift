import GRDB
import XCTest
@testable import BijeKit

final class OutboxTests: XCTestCase {
    private var store: Store!
    private var api: FakeAPIClient!
    /// A server that honours client_id idempotency like the real one (API contract section 9).
    private var serverMessages: [String: MessageDTO] = [:]
    private var nextSeq: Int64 = 1

    override func setUpWithError() throws {
        store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        api = FakeAPIClient()
        serverMessages = [:]
        nextSeq = 1
        api.sendHandler = { [unowned self] conversationId, request in
            if let existing = serverMessages[request.clientId] { return existing }
            let message = MessageDTO(id: "s\(nextSeq)", conversationId: conversationId, seq: nextSeq, authorId: Make.me,
                                     kind: request.kind, body: request.body ?? "", mediaId: request.mediaId,
                                     replyToId: request.replyToId, clientId: request.clientId, createdAt: Make.t0)
            nextSeq += 1
            serverMessages[request.clientId] = message
            return message
        }
    }

    private func rows(_ store: Store) throws -> [MessageRecord] {
        try store.reader.read { db in try MessageRecord.order(Column("localOrder")).fetchAll(db) }
    }

    private func outboxCount() throws -> Int {
        try store.reader.read { db in try OutboxRecord.fetchCount(db) }
    }

    func testEnqueueShowsPendingRowImmediately() throws {
        let clientId = try store.enqueueText(conversationId: "g", body: "Salut", replyToId: nil, authorId: Make.me)
        let row = try XCTUnwrap(try rows(store).first)
        XCTAssertEqual(row.status, .pending)
        XCTAssertNil(row.seq)
        XCTAssertEqual(row.clientId, clientId)
        XCTAssertEqual(clientId, clientId.lowercased())
        XCTAssertNotNil(UUID(uuidString: clientId))
    }

    func testFlushSendsInOrderAndAcknowledges() async throws {
        let a = try store.enqueueText(conversationId: "g", body: "un", replyToId: nil, authorId: Make.me)
        let b = try store.enqueueText(conversationId: "g", body: "deux", replyToId: nil, authorId: Make.me)
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.sentRequests.map(\.clientId), [a, b])
        XCTAssertEqual(try rows(store).map(\.status), [.sent, .sent])
        XCTAssertEqual(try rows(store).map(\.seq), [1, 2])
        XCTAssertEqual(try outboxCount(), 0)
    }

    /// Only what the server accepted: the conversation is then offered in the share sheet.
    func testEachAcceptedMessageIsReportedWithItsConversation() async throws {
        let bad = try store.enqueueText(conversationId: "g", body: "refusé", replyToId: nil, authorId: Make.me)
        _ = try store.enqueueText(conversationId: "g", body: "ok", replyToId: nil, authorId: Make.me)
        let working = api.sendHandler!
        api.sendHandler = { conversationId, request in
            if request.clientId == bad { throw APIError.http(status: 403, code: "not_member", message: "") }
            return try working(conversationId, request)
        }
        let reported = expectation(description: "one message accepted")
        let outbox = Outbox(api: api, store: store)
        await outbox.setOnSent { conversationId in
            XCTAssertEqual(conversationId, "g")
            reported.fulfill()
        }
        await outbox.flush()
        await fulfillment(of: [reported], timeout: 1)
    }

    func testTransientFailureStopsAndKeepsOrder() async throws {
        let a = try store.enqueueText(conversationId: "g", body: "un", replyToId: nil, authorId: Make.me)
        let b = try store.enqueueText(conversationId: "g", body: "deux", replyToId: nil, authorId: Make.me)
        let working = api.sendHandler
        api.sendHandler = { _, _ in throw APIError.transport(.notConnectedToInternet) }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.sentRequests.map(\.clientId), [a], "stops at the first transient failure")
        XCTAssertEqual(try rows(store).map(\.status), [.pending, .pending])

        api.sendHandler = working
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.sentRequests.map(\.clientId), [a, a, b])
        XCTAssertEqual(try rows(store).map(\.status), [.sent, .sent])
    }

    func testServerErrorIsTransientButClientErrorIsDefinitive() async throws {
        let bad = try store.enqueueText(conversationId: "g", body: "refusé", replyToId: nil, authorId: Make.me)
        let good = try store.enqueueText(conversationId: "g", body: "ok", replyToId: nil, authorId: Make.me)
        let working = api.sendHandler!
        api.sendHandler = { conversationId, request in
            if request.clientId == bad { throw APIError.http(status: 403, code: "not_member", message: "") }
            return try working(conversationId, request)
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(try rows(store).map(\.status), [.failed, .sent])
        XCTAssertEqual(api.sentRequests.map(\.clientId), [bad, good])

        // 503 is not definitive: stays pending.
        let later = try store.enqueueText(conversationId: "g", body: "plus tard", replyToId: nil, authorId: Make.me)
        api.sendHandler = { _, _ in throw APIError.http(status: 503, code: "internal", message: "") }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(try rows(store).last?.status, .pending)
        XCTAssertEqual(try rows(store).last?.clientId, later)
    }

    /// Every send carries the device's language (`locale`), read by `/traduire` in reply without a language.
    func testEverySendCarriesTheDeviceLocale() async throws {
        _ = try store.enqueueText(conversationId: "g", body: "Salut", replyToId: nil, authorId: Make.me)
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.sentRequests.first?.locale, SendMessageRequest.deviceLocale)
        XCTAssertNotNil(api.sentRequests.first?.locale)
    }

    /// The AI down (503 `ai_unavailable`) or too slow (504 `ai_timeout`): a `/traduire` fails for good (« Réessayer »),
    /// the queue moves on; an ordinary text stays pending.
    func testATranslationTheAiCannotMakeFails() async throws {
        let translate = try store.enqueueText(conversationId: "g", body: "/traduire anglais Salut", replyToId: nil,
                                              authorId: Make.me)
        let rewrite = try store.enqueueText(conversationId: "g", body: "/rewrite en Salut", replyToId: nil,
                                            authorId: Make.me)
        let good = try store.enqueueText(conversationId: "g", body: "ok", replyToId: nil, authorId: Make.me)
        let working = api.sendHandler!
        api.sendHandler = { conversationId, request in
            if request.clientId == translate { throw APIError.http(status: 503, code: "ai_unavailable", message: "") }
            if request.clientId == rewrite { throw APIError.http(status: 504, code: "ai_timeout", message: "") }
            return try working(conversationId, request)
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(try rows(store).map(\.status), [.failed, .failed, .sent])
        XCTAssertEqual(api.sentRequests.map(\.clientId), [translate, rewrite, good])

        let plain = try store.enqueueText(conversationId: "g", body: "salut /traduire", replyToId: nil, authorId: Make.me)
        api.sendHandler = { _, _ in throw APIError.http(status: 503, code: "ai_unavailable", message: "") }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(try rows(store).last?.clientId, plain)
        XCTAssertEqual(try rows(store).last?.status, .pending, "not a command: transient")
    }

    /// A 504 without the JSON body (a proxy cutting the wait): for a `/traduire` it is the AI too slow all the same,
    /// failed for good rather than resent (each send calls the AI again); an ordinary text stays pending.
    func testATranslationCutByAProxyFails() async throws {
        let translate = try store.enqueueText(conversationId: "g", body: "/traduire anglais Salut", replyToId: nil,
                                              authorId: Make.me)
        let good = try store.enqueueText(conversationId: "g", body: "ok", replyToId: nil, authorId: Make.me)
        let working = api.sendHandler!
        api.sendHandler = { conversationId, request in
            if request.clientId == translate { throw APIError.http(status: 504, code: "http_504", message: "") }
            return try working(conversationId, request)
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(try rows(store).map(\.status), [.failed, .sent])
        XCTAssertEqual(api.sentRequests.map(\.clientId), [translate, good])

        let plain = try store.enqueueText(conversationId: "g", body: "salut", replyToId: nil, authorId: Make.me)
        api.sendHandler = { _, _ in throw APIError.http(status: 504, code: "http_504", message: "") }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(try rows(store).last?.clientId, plain)
        XCTAssertEqual(try rows(store).last?.status, .pending, "not a command: transient")
    }

    func testRetryResendsWithTheSameClientId() async throws {
        let clientId = try store.enqueueText(conversationId: "g", body: "encore", replyToId: nil, authorId: Make.me)
        let working = api.sendHandler!
        api.sendHandler = { _, _ in throw APIError.http(status: 400, code: "bad_request", message: "") }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(try rows(store).first?.status, .failed)
        api.sendHandler = working
        try store.retryOutbox(clientId: clientId)
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.sentRequests.map(\.clientId), [clientId, clientId])
        XCTAssertEqual(try rows(store).first?.status, .sent)
    }

    /// Review Focus 1: killed after the server stored the message but before the answer arrived.
    func testKilledMidSendThenRelaunchedReplaysWithoutDuplicate() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bije-\(UUID().uuidString)/bije.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var diskStore: Store? = try Store.onDisk(at: url)
        try diskStore!.applySnapshot(Make.snapshot(), cursor: 1)
        let clientId = try diskStore!.enqueueText(conversationId: "g", body: "Tu es où ?", replyToId: nil, authorId: Make.me)

        let working = api.sendHandler!
        api.sendHandler = { conversationId, request in
            _ = try working(conversationId, request)            // the server commits it...
            throw APIError.transport(.networkConnectionLost)    // ...and the app dies before the answer
        }
        await Outbox(api: api, store: diskStore!).flush()
        diskStore = nil                                        // process gone

        let relaunched = try Store.onDisk(at: url)
        XCTAssertEqual(try rows(relaunched).map(\.status), [.pending], "still queued after relaunch")
        api.sendHandler = working
        await Outbox(api: api, store: relaunched).flush()

        XCTAssertEqual(api.sentRequests.map(\.clientId), [clientId, clientId], "replayed with the same client_id")
        XCTAssertEqual(serverMessages.count, 1, "the server kept one message")
        let local = try rows(relaunched)
        XCTAssertEqual(local.count, 1, "no local duplicate")
        XCTAssertEqual(local.first?.id, "s1")
        XCTAssertEqual(local.first?.status, .sent)
    }

    func testPhotoIsUploadedThenSentAndProgressReported() async throws {
        let clientId = try store.enqueueImage(conversationId: "g", jpeg: Data([0xFF, 0xD8, 0xFF]), caption: "Regarde",
                                              replyToId: nil, authorId: Make.me)
        XCTAssertEqual(try store.pendingImageData(clientId: clientId), Data([0xFF, 0xD8, 0xFF]))
        api.uploadHandler = { data, purpose in
            XCTAssertEqual(purpose, .message)
            XCTAssertEqual(data, Data([0xFF, 0xD8, 0xFF]))
            return UploadResponse(id: "media1", width: 10, height: 10, size: 3)
        }
        let progress = ProgressLog()
        await Outbox(api: api, store: store, onProgress: { progress.append($0, $1) }).flush()
        XCTAssertEqual(api.sentRequests.first?.mediaId, "media1")
        XCTAssertEqual(api.sentRequests.first?.kind, "image")
        XCTAssertEqual(api.sentRequests.first?.body, "Regarde")
        XCTAssertEqual(progress.values, [0.5, 1, nil])
        XCTAssertNil(try store.pendingImageData(clientId: clientId))
    }

    /// An own animated GIF (#13) is queued as is, with its `image`, and uploaded as a photo (`purpose=message`).
    func testAnimatedImageIsQueuedAsIs() async throws {
        let gif = try XCTUnwrap(Data(base64Encoded: "R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7"))
        let image = ImageDTO(mime: "image/gif", width: 4, height: 4, animated: true)
        let clientId = try store.enqueueImage(conversationId: "g", jpeg: gif, caption: "", replyToId: "m0",
                                              authorId: Make.me, image: image)
        XCTAssertEqual(try rows(store).last?.image, image, "the pending bubble knows it moves")
        api.uploadHandler = { data, purpose in
            XCTAssertEqual(purpose, .message)
            XCTAssertEqual(data, gif)
            return UploadResponse(id: "media1", width: 4, height: 4, size: data.count, mime: "image/gif")
        }
        await Outbox(api: api, store: store, onProgress: { _, _ in }).flush()
        XCTAssertEqual(api.sentRequests.first?.mediaId, "media1")
        XCTAssertEqual(api.sentRequests.first?.replyToId, "m0")
        XCTAssertNil(try store.pendingImageData(clientId: clientId))
    }

    func testUploadedPhotoIsNotReuploadedAfterSendFailure() async throws {
        try store.enqueueImage(conversationId: "g", jpeg: Data([1]), caption: "", replyToId: nil, authorId: Make.me)
        api.uploadHandler = { _, _ in UploadResponse(id: "media1", width: 1, height: 1, size: 1) }
        let working = api.sendHandler
        api.sendHandler = { _, _ in throw APIError.transport(.timedOut) }
        await Outbox(api: api, store: store).flush()
        api.sendHandler = working
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("upload") }.count, 1)
        XCTAssertEqual(try rows(store).first?.status, .sent)
    }

    /// The server purges a media left unsent for 24 h: a photo retried later is refused (400, « media must be
    /// one you uploaded »). It is uploaded again, once, then sent; refused again, the message fails.
    func testAPurgedUploadIsUploadedAgainOnceThenSent() async throws {
        let clientId = try store.enqueueImage(conversationId: "g", jpeg: Data([1]), caption: "", replyToId: nil,
                                              authorId: Make.me)
        var uploadCount = 0
        api.uploadHandler = { _, _ in
            uploadCount += 1
            return UploadResponse(id: "media\(uploadCount)", width: 1, height: 1, size: 1)
        }
        let uploads = { self.api.calls.filter { $0.hasPrefix("upload") }.count }
        let working = api.sendHandler!
        api.sendHandler = { _, _ in throw APIError.transport(.timedOut) }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(uploads(), 1)

        // A day later: media1 is gone.
        let gone = APIError.http(status: 400, code: "bad_request", message: "media must be one you uploaded")
        api.sendHandler = { conversationId, request in
            if request.mediaId == "media1" { throw gone }
            return try working(conversationId, request)
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(uploads(), 2, "uploaded again")
        XCTAssertEqual(api.sentRequests.map(\.mediaId), ["media1", "media1", "media2"])
        XCTAssertEqual(Set(api.sentRequests.map(\.clientId)), [clientId], "the same message")
        XCTAssertEqual(try rows(store).first?.status, .sent)

        // Refused again right after a fresh upload: no loop, the message fails.
        try store.enqueueImage(conversationId: "g", jpeg: Data([2]), caption: "", replyToId: nil, authorId: Make.me)
        api.sendHandler = { _, _ in throw gone }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(uploads(), 3)
        XCTAssertEqual(try rows(store).last?.status, .failed)
    }

    func testUnmarkableFailureStopsInsteadOfLooping() async throws {
        try store.enqueueText(conversationId: "g", body: "refusé", replyToId: nil, authorId: Make.me)
        try await store.writer.write { db in
            try db.execute(sql: """
                CREATE TRIGGER block_failed BEFORE UPDATE ON messages WHEN NEW.status = 'failed'
                BEGIN SELECT RAISE(ABORT, 'boom'); END
                """)
        }
        api.sendHandler = { _, _ in throw APIError.http(status: 403, code: "not_member", message: "") }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.sentRequests.count, 1, "one send, no hot loop")
        XCTAssertEqual(try rows(store).first?.status, .pending)
    }

    func testTransientStopClearsPhotoProgress() async throws {
        try store.enqueueImage(conversationId: "g", jpeg: Data([1]), caption: "", replyToId: nil, authorId: Make.me)
        api.uploadHandler = { _, _ in UploadResponse(id: "media1", width: 1, height: 1, size: 1) }
        api.sendHandler = { _, _ in throw APIError.transport(.timedOut) }
        let progress = ProgressLog()
        await Outbox(api: api, store: store, onProgress: { progress.append($0, $1) }).flush()
        XCTAssertNil(try XCTUnwrap(progress.values.last))
        XCTAssertEqual(progress.values.count, 3)
    }

    func testTooLargePhotoFailsDefinitively() async throws {
        try store.enqueueImage(conversationId: "g", jpeg: Data([1]), caption: "", replyToId: nil, authorId: Make.me)
        api.uploadHandler = { _, _ in throw APIError.http(status: 413, code: "media_too_large", message: "") }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(try rows(store).first?.status, .failed)
    }
}

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Double?] = []
    var values: [Double?] { lock.withLock { _values } }
    func append(_ clientId: String, _ value: Double?) { lock.withLock { _values.append(value) } }
}

/// Records `begin`/`end` of background activities, interleaved with whatever the test appends.
final class ActivityLog: BackgroundActivity, @unchecked Sendable {
    private let lock = NSLock()
    private var _entries: [String] = []
    var entries: [String] { lock.withLock { _entries } }
    func append(_ entry: String) { lock.withLock { _entries.append(entry) } }

    func begin(_ name: String) async -> @Sendable () async -> Void {
        append("begin")
        return { [self] in append("end") }
    }
}

final class OutboxBackgroundActivityTests: XCTestCase {
    func testEachDrainRunsInsideOneBackgroundActivity() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        let api = FakeAPIClient()
        let log = ActivityLog()
        api.sendHandler = { conversationId, request in
            log.append("send:\(request.body ?? "")")
            return Make.message("s-\(request.clientId)", in: conversationId, seq: 1, author: Make.me, clientId: request.clientId)
        }
        _ = try store.enqueueText(conversationId: "g", body: "un", replyToId: nil, authorId: Make.me)
        _ = try store.enqueueText(conversationId: "g", body: "deux", replyToId: nil, authorId: Make.me)
        await Outbox(api: api, store: store, backgroundActivity: log).flush()
        XCTAssertEqual(log.entries, ["begin", "send:un", "send:deux", "end"])
    }

    /// A flush asked while a drain runs returns at once; the running drain's activity covers its send.
    func testAFlushDuringADrainIsCoveredByTheRunningActivity() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        let api = FakeAPIClient()
        let log = ActivityLog()
        api.sendHandler = { conversationId, request in
            Thread.sleep(forTimeInterval: 0.1)
            log.append("send:\(request.body ?? "")")
            return Make.message("s-\(request.clientId)", in: conversationId, seq: 1, author: Make.me, clientId: request.clientId)
        }
        _ = try store.enqueueText(conversationId: "g", body: "un", replyToId: nil, authorId: Make.me)
        let outbox = Outbox(api: api, store: store, backgroundActivity: log)
        let first = Task { await outbox.flush() }
        while !api.calls.contains(where: { $0.hasPrefix("send:") }) { await Task.yield() }
        _ = try store.enqueueText(conversationId: "g", body: "deux", replyToId: nil, authorId: Make.me)
        await outbox.flush()
        await first.value
        XCTAssertEqual(log.entries, ["begin", "send:un", "send:deux", "end"])
    }
}

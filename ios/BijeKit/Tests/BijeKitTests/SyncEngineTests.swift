import GRDB
import XCTest
@testable import BijeKit

private final class LateCaller: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Error>?

    func startOnce(_ body: @escaping @Sendable () async throws -> Void) {
        lock.withLock { if task == nil { task = Task { try await body() } } }
    }

    func value() async throws { try await lock.withLock { task }?.value }
}

final class SyncEngineTests: XCTestCase {
    private var store: Store!
    private var api: FakeAPIClient!
    private var engine: SyncEngine!

    override func setUpWithError() throws {
        store = try Store.inMemory()
        api = FakeAPIClient()
        engine = SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store))
    }

    private func messageIds() throws -> [String] {
        try store.reader.read { db in try String.fetchAll(db, sql: "SELECT id FROM messages ORDER BY seq") }
    }

    func testFirstSyncUsesSinceZeroAndStoresTheSnapshotCursor() async throws {
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)]),
                                                 cursor: 40))]
        try await engine.sync()
        XCTAssertEqual(api.syncSinces, [0])
        XCTAssertEqual(try store.cursor(), 40)
        XCTAssertEqual(try messageIds(), ["m1"])
    }

    func testHasMoreKeepsPullingAndPersistsEachBatchCursor() async throws {
        try store.applySnapshot(Make.snapshot(), cursor: 10)
        api.syncResults = [
            .success(SyncResponse(events: [Make.event(11, .messageNew(Make.message("m1", in: "g", seq: 1)), conversation: "g")],
                                  cursor: 510, hasMore: true)),
            .success(SyncResponse(events: [Make.event(511, .messageNew(Make.message("m2", in: "g", seq: 2)), conversation: "g")],
                                  cursor: 1010, hasMore: true)),
            .success(SyncResponse(events: [], cursor: 1015, hasMore: false)),
        ]
        try await engine.sync()
        XCTAssertEqual(api.syncSinces, [10, 510, 1010])
        XCTAssertEqual(try store.cursor(), 1015)
        XCTAssertEqual(try messageIds(), ["m1", "m2"])
    }

    func testInterruptedHasMoreResumesFromLastAppliedBatch() async throws {
        try store.applySnapshot(Make.snapshot(), cursor: 10)
        api.syncResults = [
            .success(SyncResponse(events: [Make.event(11, .messageNew(Make.message("m1", in: "g", seq: 1)), conversation: "g")],
                                  cursor: 510, hasMore: true)),
            .failure(APIError.transport(.networkConnectionLost)),
        ]
        do {
            try await engine.sync()
            XCTFail("expected the transport error")
        } catch {}
        XCTAssertEqual(try store.cursor(), 510, "the first batch is committed")
        api.syncResults = [.success(SyncResponse(cursor: 520))]
        try await engine.sync()
        XCTAssertEqual(api.syncSinces.last, 510)
    }

    func testSyncResetPurgesAndRestartsFromZero() async throws {
        try store.applySnapshot(Make.snapshot(messages: [Make.message("stale", in: "g", seq: 1)]), cursor: 10)
        let clientId = try store.enqueueText(conversationId: "g", body: "en attente", replyToId: nil, authorId: Make.me)
        api.sendHandler = { _, request in Make.message("sent", in: "g", seq: 2, author: Make.me, clientId: request.clientId) }
        api.syncResults = [
            .failure(APIError.http(status: 409, code: "sync_reset", message: "")),
            .success(SyncResponse(snapshot: Make.snapshot(messages: [Make.message("fresh", in: "g", seq: 1)]), cursor: 900)),
        ]
        try await engine.sync()
        XCTAssertEqual(api.syncSinces, [10, 0])
        XCTAssertEqual(try store.cursor(), 900)
        XCTAssertEqual(try messageIds(), ["fresh", "sent"], "stale history purged, the pending send survived and went out")
        XCTAssertEqual(api.sentRequests.map(\.clientId), [clientId])
    }

    func testUnknownConversationTriggersFullResyncWithoutPurge() async throws {
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)]), cursor: 10)
        var withNew = Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)])
        withNew.conversations.append(Make.conversation("new", lastSeq: 1))
        withNew.members.append(Make.member("new", Make.me))
        withNew.messages.append(Make.message("n1", in: "new", seq: 1))
        api.syncResults = [
            .success(SyncResponse(events: [Make.event(11, .messageNew(Make.message("n1", in: "new", seq: 1)), conversation: "new")],
                                  cursor: 11)),
            .success(SyncResponse(snapshot: withNew, cursor: 11)),
        ]
        try await engine.sync()
        XCTAssertEqual(api.syncSinces, [10, 0])
        XCTAssertEqual(try messageIds().sorted(), ["m1", "n1"])
    }

    func testEndlessResetsStopWithAnError() async throws {
        try store.applySnapshot(Make.snapshot(), cursor: 10)
        api.syncResults = Array(repeating: .failure(APIError.http(status: 409, code: "sync_reset", message: "")), count: 5)
        do {
            try await engine.sync()
            XCTFail("expected resyncLoop")
        } catch {
            XCTAssertEqual(error as? SyncError, .resyncLoop)
        }
    }

    func testConcurrentSyncCallsCoalesce() async throws {
        try store.applySnapshot(Make.snapshot(), cursor: 10)
        async let a: Void = engine.sync()
        async let b: Void = engine.sync()
        async let c: Void = engine.sync()
        _ = try await (a, b, c)
        XCTAssertLessThanOrEqual(api.syncSinces.count, 2, "one pass plus at most one rerun")
    }

    func testDriftedPayloadSurfacesAsAnErrorWithoutRetryLoop() async throws {
        try store.applySnapshot(Make.snapshot(), cursor: 10)
        api.syncResults = [.failure(APIError.decoding("message.new: missing key"))]
        do {
            try await engine.sync()
            XCTFail("expected the decoding error")
        } catch {
            XCTAssertEqual(error as? APIError, .decoding("message.new: missing key"))
        }
        XCTAssertEqual(api.syncSinces, [10], "no automatic retry")
        XCTAssertEqual(try store.cursor(), 10)
        api.syncResults = [.success(SyncResponse(cursor: 12))]
        try await engine.sync()
        XCTAssertEqual(api.syncSinces, [10, 10], "the next trigger starts a fresh pass")
    }

    func testRequestArrivingAtTheEndOfAPassStillRuns() async throws {
        try store.applySnapshot(Make.snapshot(), cursor: 10)
        let late = LateCaller()
        await engine.setOnPassEnd { [engine] in
            late.startOnce { try await engine!.sync() }
        }
        try await engine.sync()
        try await late.value()
        XCTAssertEqual(api.syncSinces.count, 2, "the request made at the end of the pass got its own pass")
    }

    func testHasMoreWithoutCursorProgressThrowsInsteadOfLooping() async throws {
        try store.applySnapshot(Make.snapshot(), cursor: 10)
        api.syncResults = Array(repeating: .success(SyncResponse(cursor: 10, hasMore: true)), count: 20)
        do {
            try await engine.sync()
            XCTFail("expected cursorDidNotAdvance")
        } catch {
            XCTAssertEqual(error as? SyncError, .cursorDidNotAdvance)
        }
        XCTAssertEqual(api.syncSinces, [10])
    }

    func testSyncAfterCompletionStartsANewPass() async throws {
        try await engine.sync()
        try await engine.sync()
        XCTAssertEqual(api.syncSinces.count, 2, "`running` was cleared when the first pass ended")
    }

    func testWipeDuringAPassKeepsTheRestOfThePassOffDisk() async throws {
        try store.applySnapshot(Make.snapshot(), cursor: 10)
        api.syncResults = [
            .success(SyncResponse(events: [Make.event(11, .messageNew(Make.message("m1", in: "g", seq: 1)), conversation: "g")],
                                  cursor: 510, hasMore: true)),
            .success(SyncResponse(events: [Make.event(511, .messageNew(Make.message("old", in: "g", seq: 2)), conversation: "g")],
                                  cursor: 1010, hasMore: false)),
        ]
        let store = store!
        api.syncInFlight = { since in if since == 510 { try? store.wipeAll() } }   // logout while the 2nd page is in flight
        do {
            try await engine.sync()
            XCTFail("expected StoreError.wiped")
        } catch let error as StoreError {
            XCTAssertEqual(error, .wiped)
        }
        XCTAssertEqual(api.syncSinces, [10, 510])
        XCTAssertEqual(try messageIds(), [], "nothing from the old pass lands after the wipe")
        XCTAssertEqual(try store.cursor(), 0)
        let conversations = try await store.reader.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM conversations") }
        XCTAssertEqual(conversations, 0)
    }

    func testWipeDuringASnapshotRequestKeepsTheSnapshotOffDisk() async throws {
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(messages: [Make.message("old", in: "g", seq: 1)]),
                                                 cursor: 40))]
        let store = store!
        api.syncInFlight = { _ in try? store.wipeAll() }
        do {
            try await engine.sync()
            XCTFail("expected StoreError.wiped")
        } catch let error as StoreError {
            XCTAssertEqual(error, .wiped)
        }
        XCTAssertEqual(try messageIds(), [])
        XCTAssertEqual(try store.cursor(), 0)

        // The next session's engine captures the new generation and writes normally.
        api.syncInFlight = nil
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(messages: [Make.message("new", in: "g", seq: 1)]),
                                                 cursor: 50))]
        let next = SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store))
        try await next.sync()
        XCTAssertEqual(try messageIds(), ["new"])
    }
}

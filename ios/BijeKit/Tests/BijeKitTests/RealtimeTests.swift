import XCTest
@testable import BijeKit

final class ReadThrottleTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1000)

    func testAtMostOneCallPerSecondCarryingTheHighestSeq() {
        var throttle = ReadThrottle(interval: 1)
        XCTAssertEqual(throttle.offer(conversationId: "g", seq: 5, now: t), .send(5))
        XCTAssertEqual(throttle.offer(conversationId: "g", seq: 6, now: t.addingTimeInterval(0.2)),
                       .wait(until: t.addingTimeInterval(1)))
        XCTAssertEqual(throttle.offer(conversationId: "g", seq: 9, now: t.addingTimeInterval(0.5)), .none)
        XCTAssertEqual(throttle.offer(conversationId: "g", seq: 7, now: t.addingTimeInterval(0.6)), .none)
        XCTAssertEqual(throttle.due(conversationId: "g", now: t.addingTimeInterval(1)), 9)
        XCTAssertNil(throttle.due(conversationId: "g", now: t.addingTimeInterval(1.1)))
        XCTAssertEqual(throttle.offer(conversationId: "g", seq: 9, now: t.addingTimeInterval(3)), .none, "already sent")
        XCTAssertEqual(throttle.offer(conversationId: "g", seq: 10, now: t.addingTimeInterval(3)), .send(10))
    }

    func testConversationsAreIndependent() {
        var throttle = ReadThrottle(interval: 1)
        XCTAssertEqual(throttle.offer(conversationId: "a", seq: 1, now: t), .send(1))
        XCTAssertEqual(throttle.offer(conversationId: "b", seq: 1, now: t), .send(1))
    }

    func testFailureAllowsResend() {
        var throttle = ReadThrottle(interval: 1)
        XCTAssertEqual(throttle.offer(conversationId: "g", seq: 5, now: t), .send(5))
        throttle.sendFailed(conversationId: "g", seq: 5)
        XCTAssertEqual(throttle.offer(conversationId: "g", seq: 5, now: t.addingTimeInterval(2)), .send(5))
    }
}

final class ReadMarkerTests: XCTestCase {
    func testBurstOfVisibleMessagesGivesTwoCallsAndUpdatesTheStore() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(lastSeq: 20, myLastRead: 1), cursor: 1)
        let api = FakeAPIClient()
        let marker = ReadMarker(api: api, store: store, me: Make.me, interval: 0.3)
        for seq in Int64(2)...10 { await marker.markSeen(conversationId: "g", seq: seq) }
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(api.reads.map(\.1), [2, 10])
        XCTAssertEqual(try store.lastReadSeq(conversationId: "g", userId: Make.me), 10)
        await marker.markSeen(conversationId: "g", seq: 4)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(api.reads.count, 2, "never re-sends a lower position")
    }

    /// Opened while marked « non lu »: the read goes out with nothing new to read, and clears the mark.
    func testUnmarkSendsEvenWithNothingNewAndClearsTheMark() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(lastSeq: 5, myLastRead: 5), cursor: 1)
        try store.setMarkedUnread(conversationId: "g", userId: Make.me)
        let api = FakeAPIClient()
        let marker = ReadMarker(api: api, store: store, me: Make.me, interval: 0.3)
        await marker.markSeen(conversationId: "g", seq: 5)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(api.reads.isEmpty, "nothing new and no mark to clear: no call")
        await marker.markSeen(conversationId: "g", seq: 5, unmark: true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(api.reads.map(\.1), [5])
        let marked = try await store.reader.read { db in
            try Bool.fetchOne(db, sql: "SELECT markedUnread FROM members WHERE conversationId = 'g' AND userId = ?", arguments: [Make.me])
        }
        XCTAssertEqual(marked, false)
    }
}

final class OfflineStateTests: XCTestCase {
    func testBannerAfterFiveSecondsWithoutSuccess() {
        let t = Date(timeIntervalSince1970: 0)
        var state = OfflineState()
        XCTAssertFalse(state.isOffline(at: t.addingTimeInterval(100)), "no failure yet")
        state.record(success: false, at: t)
        state.record(success: false, at: t.addingTimeInterval(3))
        XCTAssertFalse(state.isOffline(at: t.addingTimeInterval(4.9)))
        XCTAssertTrue(state.isOffline(at: t.addingTimeInterval(5)))
        state.record(success: true, at: t.addingTimeInterval(6))
        XCTAssertFalse(state.isOffline(at: t.addingTimeInterval(20)))
    }

    @MainActor
    func testMonitorPublishesTransitions() {
        let t = Date(timeIntervalSince1970: 0)
        let monitor = ConnectivityMonitor()
        monitor.report(success: false, at: t)
        XCTAssertFalse(monitor.isOffline)
        monitor.tick(now: t.addingTimeInterval(5))
        XCTAssertTrue(monitor.isOffline)
        monitor.report(success: true, at: t.addingTimeInterval(6))
        XCTAssertFalse(monitor.isOffline)
    }
}

@MainActor
final class RealtimeStateTests: XCTestCase {
    func testTypingExpiresAfterFiveSecondsAndIgnoresMe() {
        let t = Date(timeIntervalSince1970: 0)
        let state = RealtimeState(me: Make.me)
        state.handle(.typing(conversationId: "g", userId: "tom"), now: t)
        state.handle(.typing(conversationId: "g", userId: Make.me), now: t)
        XCTAssertEqual(state.typingUsers(in: "g", now: t.addingTimeInterval(4)), ["tom"])
        XCTAssertEqual(state.typingUsers(in: "g", now: t.addingTimeInterval(5)), [])
        state.expire(now: t.addingTimeInterval(6))
        XCTAssertTrue(state.typing.isEmpty)
    }

    func testPresenceTransitionsAndResetOnDisconnect() {
        let state = RealtimeState(me: Make.me)
        state.handle(.presence(userId: "tom", online: true))
        XCTAssertEqual(state.online, ["tom"])
        state.handle(.presence(userId: "tom", online: false))
        XCTAssertEqual(state.online, [])
        state.handle(.presence(userId: "tom", online: true))
        state.handle(.disconnected)
        XCTAssertEqual(state.online, [])
    }

    func testTypingThrottle() {
        let t = Date(timeIntervalSince1970: 0)
        var throttle = TypingThrottle(interval: 3)
        XCTAssertTrue(throttle.shouldSend(conversationId: "g", now: t))
        XCTAssertFalse(throttle.shouldSend(conversationId: "g", now: t.addingTimeInterval(2)))
        XCTAssertTrue(throttle.shouldSend(conversationId: "g", now: t.addingTimeInterval(3)))
    }
}

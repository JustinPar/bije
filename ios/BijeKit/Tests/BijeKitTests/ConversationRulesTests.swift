import XCTest
@testable import BijeKit

final class SummaryGateTests: XCTestCase {
    func testNothingIsMarkedBeforeTheUnreadCountAtOpenIsKnown() {
        let gate = SummaryGate()
        XCTAssertFalse(gate.allowsMarkingSeen)
        XCTAssertNil(gate.pillUnreadCount)
    }

    func testFewUnreadMarksAtOnceAndShowsNoPill() {
        var gate = SummaryGate()
        gate.observed(unreadCount: 9)
        XCTAssertTrue(gate.allowsMarkingSeen)
        XCTAssertNil(gate.pillUnreadCount)
    }

    func testTenUnreadHoldsTheReadPositionAndFreezesTheCount() {
        var gate = SummaryGate()
        gate.observed(unreadCount: 14)
        XCTAssertFalse(gate.allowsMarkingSeen)
        XCTAssertEqual(gate.pillUnreadCount, 14)
        // Later values of the live count (new messages, or a read from another device) change nothing.
        gate.observed(unreadCount: 0)
        gate.observed(unreadCount: 20)
        XCTAssertFalse(gate.allowsMarkingSeen)
        XCTAssertEqual(gate.pillUnreadCount, 14)
        XCTAssertEqual(SummaryGate.threshold, 10)
    }

    func testOpeningTheSummaryKeepsHoldingUntilTheSheetCloses() {
        var gate = SummaryGate()
        gate.observed(unreadCount: 10)
        XCTAssertEqual(gate.pillUnreadCount, 10)
        gate.handle(.summaryClosed)
        XCTAssertTrue(gate.allowsMarkingSeen)
        XCTAssertNil(gate.pillUnreadCount)
    }

    func testSendingOrDismissingThePillReleasesTheHold() {
        for event in [SummaryGate.Event.messageSent, .pillDismissed, .summaryClosed, .screenLeft] {
            var gate = SummaryGate()
            gate.observed(unreadCount: 30)
            gate.handle(event)
            XCTAssertTrue(gate.allowsMarkingSeen, "\(event)")
            XCTAssertNil(gate.pillUnreadCount, "\(event)")
            // Released for good: the pill never comes back on this screen.
            gate.observed(unreadCount: 30)
            XCTAssertTrue(gate.allowsMarkingSeen, "\(event)")
            XCTAssertNil(gate.pillUnreadCount, "\(event)")
        }
    }

    /// A push opens the screen on a stale cache (2 unread); the sync then brings 15.
    func testABacklogArrivingAfterAFewUnreadOpenStillOffersThePill() {
        var gate = SummaryGate()
        gate.observed(unreadCount: 3)
        XCTAssertTrue(gate.allowsMarkingSeen)
        gate.observed(unreadCount: 15)
        XCTAssertFalse(gate.allowsMarkingSeen)
        XCTAssertEqual(gate.pillUnreadCount, 15)
        gate.observed(unreadCount: 16)
        XCTAssertEqual(gate.pillUnreadCount, 15)
        gate.handle(.pillDismissed)
        XCTAssertTrue(gate.allowsMarkingSeen)
        gate.observed(unreadCount: 40)
        XCTAssertTrue(gate.allowsMarkingSeen)
        XCTAssertNil(gate.pillUnreadCount)
    }

    func testAUserReleaseIsFinalEvenAfterAFewUnreadOpen() {
        var gate = SummaryGate()
        gate.observed(unreadCount: 0)
        gate.handle(.messageSent)
        gate.observed(unreadCount: 20)
        XCTAssertTrue(gate.allowsMarkingSeen)
        XCTAssertNil(gate.pillUnreadCount)
    }

    /// F3: a busy group read without touching the pill is marked read when the user goes back.
    func testLeavingTheScreenReleasesAndMarksTheNewestMessageShown() {
        var gate = SummaryGate()
        gate.observed(unreadCount: 15)
        gate.newestShown(seq: 40)
        gate.newestShown(seq: 38)
        XCTAssertNil(gate.seqToMarkOnLeave, "held while the screen is open")
        XCTAssertEqual(gate.pillUnreadCount, 15)
        gate.handle(.screenLeft)
        XCTAssertTrue(gate.allowsMarkingSeen)
        XCTAssertNil(gate.pillUnreadCount)
        XCTAssertEqual(gate.seqToMarkOnLeave, 40)
    }

    func testLeavingBeforeTheNewestMessageCameOnScreenMarksNothing() {
        var gate = SummaryGate()
        gate.observed(unreadCount: 15)
        gate.handle(.screenLeft)
        XCTAssertTrue(gate.allowsMarkingSeen)
        XCTAssertNil(gate.seqToMarkOnLeave)
    }

    func testAnEventBeforeTheCountIsKnownStillReleases() {
        var gate = SummaryGate()
        gate.handle(.messageSent)
        gate.observed(unreadCount: 12)
        XCTAssertTrue(gate.allowsMarkingSeen)
        XCTAssertNil(gate.pillUnreadCount)
    }
}

final class ReplyRuleTests: XCTestCase {
    func testSystemLinesAcceptNoReply() {
        XCTAssertFalse(Make.row(4, kind: "system").acceptsReplies)
        XCTAssertTrue(Make.row(4).acceptsReplies)
    }

    private func row(seq: Int64?, status: DeliveryStatus, deleted: Bool = false) -> MessageRow {
        let dto = MessageDTO(id: "m1", conversationId: "c", seq: seq ?? 0, authorId: "lea", kind: "text", body: "Salut",
                             mediaId: nil, replyToId: nil, clientId: nil, createdAt: Date(),
                             deletedAt: deleted ? Date() : nil)
        var message = MessageRecord(dto)
        message.seq = seq
        message.status = status
        return MessageRow(message: message, author: nil, isMine: false, reply: nil, reactions: [], receipt: nil,
                          pendingImage: nil)
    }

    func testOnlyAcknowledgedMessagesAcceptReplies() {
        XCTAssertTrue(row(seq: 3, status: .sent).acceptsReplies)
        XCTAssertFalse(row(seq: 3, status: .sent, deleted: true).acceptsReplies)
        XCTAssertFalse(row(seq: nil, status: .sent).acceptsReplies)
    }

    func testPendingAndFailedSendsAcceptNoReply() {
        let pending = MessageRecord(pendingClientId: "abc", conversationId: "c", authorId: "me", kind: "text", body: "x",
                                    replyToId: nil, createdAt: Date(), localOrder: 1)
        var failed = pending
        failed.status = .failed
        for message in [pending, failed] {
            let row = MessageRow(message: message, author: nil, isMine: true, reply: nil, reactions: [], receipt: nil,
                                 pendingImage: nil)
            XCTAssertFalse(row.acceptsReplies)
        }
        // Even with a seq, a "local:" id is never a server message.
        var local = pending
        local.seq = 5
        local.status = .sent
        XCTAssertFalse(MessageRow(message: local, author: nil, isMine: true, reply: nil, reactions: [], receipt: nil,
                                  pendingImage: nil).acceptsReplies)
    }
}

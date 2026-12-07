import XCTest
@testable import BijeKit

/// Where the conversation screen opens: on the « n messages non lus » bar when others wrote since
/// my read position, on the newest message otherwise.
final class UnreadLandingTests: XCTestCase {
    private let divider = UnreadDivider.Placement(rowId: "m17", count: 2)

    func testWaitsUntilTheReadPositionAndCountAreKnown() {
        XCTAssertEqual(UnreadLanding.decide(divider: divider, lastReadSeq: nil, unreadAtOpen: 2, pageCoversReadPosition: true), .wait)
        XCTAssertEqual(UnreadLanding.decide(divider: divider, lastReadSeq: 16, unreadAtOpen: nil, pageCoversReadPosition: true), .wait)
    }

    func testNothingUnreadStaysOnTheNewest() {
        XCTAssertEqual(UnreadLanding.decide(divider: nil, lastReadSeq: 18, unreadAtOpen: 0, pageCoversReadPosition: true), .stayAtNewest)
    }

    func testUnreadFromOthersLandsOnTheBar() {
        XCTAssertEqual(UnreadLanding.decide(divider: divider, lastReadSeq: 16, unreadAtOpen: 2, pageCoversReadPosition: true),
                       .land(rowId: "m17"))
    }

    func testWaitsForOlderPagesWhileTheBarIsNotLoaded() {
        XCTAssertEqual(UnreadLanding.decide(divider: nil, lastReadSeq: 16, unreadAtOpen: 80, pageCoversReadPosition: false), .wait)
    }

    func testOnlyMyOwnMessagesSinceTheReadPositionStaysOnTheNewest() {
        // Sent from another device: unread on the server's count, but no bar (only others' messages count).
        XCTAssertEqual(UnreadLanding.decide(divider: nil, lastReadSeq: 16, unreadAtOpen: 2, pageCoversReadPosition: true), .stayAtNewest)
    }

    func testAHugeBacklogStaysOnTheNewest() {
        XCTAssertEqual(UnreadLanding.decide(divider: nil, lastReadSeq: 0, unreadAtOpen: UnreadLanding.maxUnread + 1,
                                            pageCoversReadPosition: false), .stayAtNewest)
    }

    func testPageLimitCoversTheReadPosition() {
        XCTAssertEqual(UnreadLanding.pageLimit(lastSeqAtOpen: 18, lastReadSeq: 16, pageSize: 50, current: 50), 50)
        XCTAssertEqual(UnreadLanding.pageLimit(lastSeqAtOpen: 130, lastReadSeq: 10, pageSize: 50, current: 50), 150)
        XCTAssertEqual(UnreadLanding.pageLimit(lastSeqAtOpen: 130, lastReadSeq: 10, pageSize: 50, current: 200), 200,
                       "never shrinks a page the user already scrolled")
    }
}

import XCTest
@testable import BijeKit

final class JumpToLatestTests: XCTestCase {
    func testHiddenWhileTheNewestMessageIsOnScreen() {
        let jump = JumpToLatest()
        XCTAssertFalse(jump.isVisible)
        XCTAssertEqual(jump.newMessageCount(in: [Make.row(3)]), 0)
    }

    func testCountsMessagesOfOthersArrivedSinceTheNewestLeftTheScreen() {
        var jump = JumpToLatest()
        jump.newestLeftScreen(latestSeq: 5)
        XCTAssertTrue(jump.isVisible)
        // Newest first: two from Tom, one of mine, one system line, then what was already there.
        let rows = [Make.row(9), Make.row(8), Make.row(7, mine: true), Make.row(6, kind: "system"),
                    Make.row(5), Make.row(4), Make.row(nil, mine: true)]
        XCTAssertEqual(jump.newMessageCount(in: rows), 2)
    }

    func testLeavingAgainKeepsTheFirstBaseline() {
        var jump = JumpToLatest()
        jump.newestLeftScreen(latestSeq: 5)
        jump.newestLeftScreen(latestSeq: 8)
        XCTAssertEqual(jump.newMessageCount(in: [Make.row(8), Make.row(7), Make.row(6)]), 3)
    }

    func testComingBackHidesAndResets() {
        var jump = JumpToLatest()
        jump.newestLeftScreen(latestSeq: 5)
        jump.newestCameOnScreen()
        XCTAssertFalse(jump.isVisible)
        XCTAssertEqual(jump.newMessageCount(in: [Make.row(6)]), 0)
    }

    func testNoAcknowledgedMessageYetCountsFromZero() {
        var jump = JumpToLatest()
        jump.newestLeftScreen(latestSeq: nil)
        XCTAssertEqual(jump.newMessageCount(in: [Make.row(1)]), 1)
    }
}

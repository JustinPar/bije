import XCTest
@testable import BijeKit

final class BottomFollowTests: XCTestCase {
    func testAListThatGrowsWhileAtTheBottomStaysThere() {
        // A photo loads (its row grows), or a message arrives, while the newest is on screen.
        XCTAssertTrue(BottomFollow.followsGrowth(oldContentHeight: 1000, newContentHeight: 1400, oldDistanceFromBottom: 0))
        XCTAssertTrue(BottomFollow.followsGrowth(oldContentHeight: 1000, newContentHeight: 1010, oldDistanceFromBottom: 30))
    }

    func testReadingHistoryIsNeverPulledDown() {
        XCTAssertFalse(BottomFollow.followsGrowth(oldContentHeight: 1000, newContentHeight: 1400, oldDistanceFromBottom: 600))
    }

    func testNoGrowthNoMove() {
        XCTAssertFalse(BottomFollow.followsGrowth(oldContentHeight: 1000, newContentHeight: 1000, oldDistanceFromBottom: 0))
        XCTAssertFalse(BottomFollow.followsGrowth(oldContentHeight: 1000, newContentHeight: 900, oldDistanceFromBottom: 0))
    }
}

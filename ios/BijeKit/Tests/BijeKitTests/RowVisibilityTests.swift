import CoreGraphics
import XCTest
@testable import BijeKit

/// Whether a message row is really on screen: from its frame and the list's, not from the lazy
/// list building it (it builds a few rows past the edges).
final class RowVisibilityTests: XCTestCase {
    private let list = CGRect(x: 0, y: 100, width: 400, height: 600)   // 100...700

    func testARowInsideTheListIsShown() {
        XCTAssertTrue(RowVisibility.isShown(CGRect(x: 0, y: 300, width: 400, height: 80), in: list))
    }

    func testARowBuiltJustBelowTheListIsNotShown() {
        XCTAssertFalse(RowVisibility.isShown(CGRect(x: 0, y: 710, width: 400, height: 80), in: list))
        XCTAssertFalse(RowVisibility.isShown(CGRect(x: 0, y: 20, width: 400, height: 80), in: list))
    }

    func testABarelyPeekingRowIsNotShown() {
        // 10 points of an 80 point row at the bottom edge.
        XCTAssertFalse(RowVisibility.isShown(CGRect(x: 0, y: 690, width: 400, height: 80), in: list))
    }

    func testHalfOfARowIsShown() {
        XCTAssertTrue(RowVisibility.isShown(CGRect(x: 0, y: 660, width: 400, height: 80), in: list))
    }

    func testATallRowNeedsOnlyAScreenfulOfItToBeShown() {
        // A long message taller than the list, covering it.
        XCTAssertTrue(RowVisibility.isShown(CGRect(x: 0, y: -200, width: 400, height: 1200), in: list))
        // Its last 60 points at the top edge.
        XCTAssertTrue(RowVisibility.isShown(CGRect(x: 0, y: -1040, width: 400, height: 1200), in: list))
    }

    func testNothingIsShownBeforeTheListIsLaidOut() {
        XCTAssertFalse(RowVisibility.isShown(CGRect(x: 0, y: 300, width: 400, height: 80), in: .zero))
        XCTAssertFalse(RowVisibility.isShown(.zero, in: list))
    }
}

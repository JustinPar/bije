import XCTest
@testable import BijeKit

final class ComposerReturnKeyTests: XCTestCase {
    func testReturnSendsAndShiftOrOptionReturnBreaksTheLine() {
        XCTAssertEqual(ComposerReturnKey.outcome(shift: false, option: false), .send)
        XCTAssertEqual(ComposerReturnKey.outcome(shift: true, option: false), .newline)
        XCTAssertEqual(ComposerReturnKey.outcome(shift: false, option: true), .newline)
        XCTAssertEqual(ComposerReturnKey.outcome(shift: true, option: true), .newline)
    }
}

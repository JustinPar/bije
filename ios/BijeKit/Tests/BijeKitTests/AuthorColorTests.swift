import XCTest
@testable import BijeKit

final class AuthorColorTests: XCTestCase {
    /// FNV-1a (32 bit) of the UTF-8 id, modulo 8. Pinned: a refactor must not reshuffle everyone's colour.
    func testIndexIsStableAndPinned() {
        XCTAssertEqual(AuthorColor.index(for: "00000000-0000-4000-8000-000000000001"), 2)
        XCTAssertEqual(AuthorColor.index(for: "tom"), 3)
        XCTAssertEqual(AuthorColor.index(for: "lea"), 1)
        XCTAssertEqual(AuthorColor.index(for: "me"), 7)
        XCTAssertEqual(AuthorColor.index(for: "TOM"), AuthorColor.index(for: "tom"), "ids compare case-insensitively")
    }

    func testIdsSpreadOverTheWholePalette() {
        let ids = (0..<50).map { String(format: "%08lx-0000-4000-8000-%012lx", $0, $0 * 7919) }
        XCTAssertEqual(Set(ids.map(AuthorColor.index(for:))).count, AuthorColor.palette.count)
    }

    /// Names are drawn on the screen background: white in light mode, black in dark mode.
    func testEveryColourIsAATextOnTheScreenBackground() {
        for (index, pair) in AuthorColor.palette.enumerated() {
            XCTAssertGreaterThanOrEqual(Contrast.ratio(pair.light, .white), Contrast.aaText, "light \(index)")
            XCTAssertGreaterThanOrEqual(Contrast.ratio(pair.dark, .black), Contrast.aaText, "dark \(index)")
        }
    }
}

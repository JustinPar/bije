import XCTest
@testable import BijeKit

/// Own GIFs and WebPs (#13): animated ones are sent as is, still ones become a JPEG.
final class AnimatedImageSnifferTests: XCTestCase {
    private struct Cases: Decodable {
        struct Case: Decodable {
            struct Info: Decodable { let mime: String; let width: Int; let height: Int }
            let name: String
            let base64: String
            let animated: Info?
        }
        let cases: [Case]
    }

    /// Shared cases (`contract/cases/animated_images.json`, read by every client).
    func testSharedCases() throws {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/animated_images.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url)).cases
        XCTAssertEqual(cases.count, 9)
        for item in cases {
            let data = try XCTUnwrap(Data(base64Encoded: item.base64), item.name)
            let expected = item.animated.map { AnimatedImageInfo(mime: $0.mime, width: $0.width, height: $0.height) }
            XCTAssertEqual(AnimatedImageSniffer.sniff(data), expected, item.name)
        }
    }

    func testLimitsAreCheckedBeforeSending() throws {
        let info = AnimatedImageInfo(mime: "image/gif", width: 1024, height: 300)
        XCTAssertNoThrow(try AnimatedImageSniffer.check(Data(count: 15_000_000), info))
        XCTAssertThrowsError(try AnimatedImageSniffer.check(Data(count: 15_000_001), info)) {
            XCTAssertEqual($0 as? AnimatedImageError, .tooLarge)
        }
        XCTAssertThrowsError(try AnimatedImageSniffer.check(Data(count: 10), AnimatedImageInfo(mime: "image/webp", width: 300, height: 1025))) {
            XCTAssertEqual($0 as? AnimatedImageError, .tooWide)
        }
        XCTAssertEqual(UserFacingError.message(for: AnimatedImageError.tooLarge), GifText.tooLarge)
        XCTAssertEqual(UserFacingError.message(for: AnimatedImageError.tooWide), GifText.tooWide)
    }
}

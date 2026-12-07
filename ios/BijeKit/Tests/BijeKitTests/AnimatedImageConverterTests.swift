import XCTest
@testable import BijeKit

final class AnimatedImageConverterTests: XCTestCase {
    private let webp = Data(base64Encoded: "UklGRsQAAABXRUJQVlA4WAoAAAACAAAAAwAAAwAAQU5JTQYAAAAAAAAAAABBTk1GSgAAAAAAAAAAAAMAAAMAAGQAAAJWUDggMgAAADABAJ0BKgQABAABQCYloAADcAD+8ut///mwP/bz/wR6Af//0uD//pcH//S4P/SkAAAAQU5NRkYAAAAAAAAAAAADAAADAABkAAAAVlA4IC4AAAA0AQCdASoEAAQAAAAmJaAAA3AA/vtV4///S4P/+lwf/9Lg/9Lg//rV5Vesq6AA")!

    func testAnAnimatedWebPBecomesAnAnimatedGifWithTheSameFrames() throws {
        let gif = try XCTUnwrap(AnimatedImageConverter.gif(fromAnimatedWebP: webp))
        XCTAssertEqual(AnimatedImageSniffer.sniff(gif)?.mime, "image/gif")
        let frames = try XCTUnwrap(AnimatedFrames(data: gif))
        XCTAssertEqual(frames.count, try XCTUnwrap(AnimatedFrames(data: webp)).count)
        XCTAssertEqual(frames.pixelWidth, 4)
        XCTAssertEqual(frames.delays, [0.1, 0.1])
    }

    func testNotAnAnimationGivesNil() {
        XCTAssertNil(AnimatedImageConverter.gif(fromAnimatedWebP: Data("non".utf8)))
    }
}

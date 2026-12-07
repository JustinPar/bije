import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BijeKit

/// Frames of an animated GIF or WebP read by ImageIO (#13): delays, the frame of a moment, one decoded image.
final class AnimatedFramesTests: XCTestCase {
    private let gif = Data(base64Encoded: "R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7")!
    private let webp = Data(base64Encoded: "UklGRsQAAABXRUJQVlA4WAoAAAACAAAAAwAAAwAAQU5JTQYAAAAAAAAAAABBTk1GSgAAAAAAAAAAAAMAAAMAAGQAAAJWUDggMgAAADABAJ0BKgQABAABQCYloAADcAD+8ut///mwP/bz/wR6Af//0uD//pcH//S4P/SkAAAAQU5NRkYAAAAAAAAAAAADAAADAABkAAAAVlA4IC4AAAA0AQCdASoEAAQAAAAmJaAAA3AA/vtV4///S4P/+lwf/9Lg/9Lg//rV5Vesq6AA")!

    func testAGifHasItsFramesAndDelays() throws {
        let frames = try XCTUnwrap(AnimatedFrames(data: gif))
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames.delays, [0.1, 0.1])
        XCTAssertEqual(frames.duration, 0.2, accuracy: 0.0001)
        XCTAssertEqual(frames.pixelWidth, 4)
        XCTAssertEqual(frames.index(at: 0.05), 0)
        XCTAssertEqual(frames.index(at: 0.15), 1)
        XCTAssertEqual(frames.index(at: 0.25), 0, "it loops")
        XCTAssertEqual(frames.image(at: 1)?.width, 4)
    }

    func testAWebPToo() throws {
        let frames = try XCTUnwrap(AnimatedFrames(data: webp, maxPixelSize: 2))
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames.image(at: 0)?.width, 2, "decoded at the size it is drawn")
    }

    func testDelaysLikeTheBrowsers() {
        XCTAssertEqual(AnimatedFrames.normalizedDelay(nil), 0.1)
        XCTAssertEqual(AnimatedFrames.normalizedDelay(0), 0.1)
        XCTAssertEqual(AnimatedFrames.normalizedDelay(0.01), 0.1)
        XCTAssertEqual(AnimatedFrames.normalizedDelay(0.02), 0.02)
        XCTAssertNil(AnimatedFrames(data: Data("pas une image".utf8)))
    }

    func testAnAbsurdDeclaredSizeIsRefused() {
        // GIF89a, logical screen 65535 x 65535, then a 1x1 frame header.
        var bytes: [UInt8] = Array("GIF89a".utf8) + [0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00]
        bytes += [0x2C, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x02, 0x01, 0x00, 0x00, 0x3B]
        XCTAssertNil(AnimatedFrames(data: Data(bytes)))
    }

    /// A valid one-frame GIF of the given size, written by ImageIO.
    private func gif(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let out = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.gif.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return out as Data
    }

    func testTheSideLimitIsExactlyWhereItIsDeclared() throws {
        XCTAssertNotNil(AnimatedFrames(data: try gif(width: 4096, height: 1)))
        XCTAssertNil(AnimatedFrames(data: try gif(width: 4097, height: 1)))
    }
}

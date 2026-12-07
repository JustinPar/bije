import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BijeKit

final class ImagePreparerTests: XCTestCase {
    /// A `width`×`height` image in `colorSpace`, encoded as `type`, with a GPS dictionary.
    private func makeImage(width: Int, height: Int, type: UTType, colorSpace: CFString = CGColorSpace.displayP3,
                           alpha: Bool = false) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: colorSpace))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: space,
                                              bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue))
        context.setFillColor(CGColor(red: 1, green: 0.2, blue: 0.1, alpha: alpha ? 0 : 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 48.85, kCGImagePropertyGPSLongitude: 2.35]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func properties(_ data: Data) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    /// Review Focus 5: a 12 MP HEIC in Display P3, as an iPhone produces.
    func testLargeHEICBecomesSRGBJPEGAtMost2048() throws {
        let heicTypes = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        try XCTSkipUnless(heicTypes.contains(UTType.heic.identifier), "no HEIC encoder on this Mac")
        let heic = try makeImage(width: 4032, height: 3024, type: .heic)
        let prepared = try ImagePreparer.prepare(heic)
        XCTAssertEqual(Array(prepared.jpeg.prefix(3)), [0xFF, 0xD8, 0xFF], "JPEG signature")
        XCTAssertEqual(prepared.width, 2048)
        XCTAssertEqual(prepared.height, 1536)
        let props = try properties(prepared.jpeg)
        XCTAssertNil(props[kCGImagePropertyGPSDictionary], "no GPS left")
        let source = try XCTUnwrap(CGImageSourceCreateWithData(prepared.jpeg as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB)
        XCTAssertLessThan(prepared.jpeg.count, 20 * 1024 * 1024)
    }

    func testSmallImageIsNotUpscaled() throws {
        let png = try makeImage(width: 800, height: 600, type: .png, colorSpace: CGColorSpace.sRGB)
        let prepared = try ImagePreparer.prepare(png)
        XCTAssertEqual([prepared.width, prepared.height], [800, 600])
    }

    func testTransparentPNGBecomesOpaqueWhite() throws {
        let png = try makeImage(width: 10, height: 10, type: .png, colorSpace: CGColorSpace.sRGB, alpha: true)
        let prepared = try ImagePreparer.prepare(png)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(prepared.jpeg as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = context.data!.bindMemory(to: UInt8.self, capacity: 4)
        XCTAssertGreaterThan(pixel[0], 245)
        XCTAssertGreaterThan(pixel[1], 245)
        XCTAssertGreaterThan(pixel[2], 245)
    }

    func testExifOrientationIsAppliedToPixels() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()),
                                   [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let prepared = try ImagePreparer.prepare(data as Data)
        XCTAssertEqual([prepared.width, prepared.height], [200, 400])
    }

    func testGarbageIsRejected() {
        XCTAssertThrowsError(try ImagePreparer.prepare(Data("not an image".utf8))) { error in
            XCTAssertEqual(error as? ImagePreparationError, .unreadable)
        }
    }
}

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct PreparedImage: Equatable, Sendable {
    public var jpeg: Data
    public var width: Int
    public var height: Int
}

public enum ImagePreparationError: Error, Equatable {
    case unreadable
    case encodingFailed
}

/// Turns any photo the picker hands us (HEIC, Display P3, 48 MP, PNG with alpha...) into what
/// `POST /media` accepts and stores well: JPEG, sRGB, EXIF orientation applied, longest side
/// at most 2048 px, no metadata (GPS included).
public enum ImagePreparer {
    public static let maxPixelSize = 2048
    public static let quality: CGFloat = 0.85

    public static func prepare(_ data: Data, maxPixelSize: Int = maxPixelSize) throws -> PreparedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { throw ImagePreparationError.unreadable }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ImagePreparationError.unreadable
        }
        let srgb = try redrawInSRGB(decoded)
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ImagePreparationError.encodingFailed
        }
        CGImageDestinationAddImage(destination, srgb,
                                   [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImagePreparationError.encodingFailed }
        return PreparedImage(jpeg: output as Data, width: srgb.width, height: srgb.height)
    }

    /// A square JPEG of `side` px at most, cut from the middle of the photo: a server's logo (« Mon serveur ») or the
    /// badge image I choose for a server on this device.
    public static func prepareSquare(_ data: Data, side: Int = 512) throws -> PreparedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { throw ImagePreparationError.unreadable }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side * 4,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ImagePreparationError.unreadable
        }
        let edge = min(decoded.width, decoded.height)
        let crop = CGRect(x: (decoded.width - edge) / 2, y: (decoded.height - edge) / 2, width: edge, height: edge)
        guard edge > 0, let square = decoded.cropping(to: crop) else { throw ImagePreparationError.unreadable }
        let size = min(side, edge)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ImagePreparationError.encodingFailed
        }
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.interpolationQuality = .high
        context.draw(square, in: rect)
        guard let result = context.makeImage() else { throw ImagePreparationError.encodingFailed }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ImagePreparationError.encodingFailed
        }
        CGImageDestinationAddImage(destination, result,
                                   [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImagePreparationError.encodingFailed }
        return PreparedImage(jpeg: output as Data, width: size, height: size)
    }

    /// Opaque 8-bit sRGB copy. Transparent areas become white (JPEG has no alpha; the server
    /// would otherwise turn them black).
    private static func redrawInSRGB(_ image: CGImage) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ImagePreparationError.encodingFailed
        }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        guard let result = context.makeImage() else { throw ImagePreparationError.encodingFailed }
        return result
    }
}

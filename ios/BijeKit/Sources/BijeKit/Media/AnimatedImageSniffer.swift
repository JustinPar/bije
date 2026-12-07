import Foundation

/// An animated GIF or WebP as read from its bytes: type and size in pixels.
public struct AnimatedImageInfo: Equatable, Sendable {
    public var mime: String
    public var width: Int
    public var height: Int

    public init(mime: String, width: Int, height: Int) {
        self.mime = mime
        self.width = width
        self.height = height
    }
}

public enum AnimatedImageError: Error, Equatable, Sendable {
    /// Over 15 Mo: the server would answer 413.
    case tooLarge
    /// A side over 1 024 px: the server would answer 400 `media_invalid`.
    case tooWide
}

/// Tells an animated GIF or WebP (at least 2 complete frames) from anything else, without decoding it
/// (#13). The same walk as the web and Android, pinned by `contract/cases/animated_images.json`.
public enum AnimatedImageSniffer {
    public static let maxBytes = 15_000_000
    public static let maxSide = 1024

    public static func sniff(_ data: Data) -> AnimatedImageInfo? {
        let bytes = [UInt8](data)
        return gif(bytes) ?? webp(bytes)
    }

    public static func check(_ data: Data, _ info: AnimatedImageInfo) throws {
        if data.count > maxBytes { throw AnimatedImageError.tooLarge }
        if max(info.width, info.height) > maxSide { throw AnimatedImageError.tooWide }
    }

    private static func gif(_ b: [UInt8]) -> AnimatedImageInfo? {
        guard b.count >= 13, Array(b[0..<6]) == Array("GIF87a".utf8) || Array(b[0..<6]) == Array("GIF89a".utf8) else {
            return nil
        }
        let width = Int(b[6]) | Int(b[7]) << 8
        let height = Int(b[8]) | Int(b[9]) << 8
        var p = 13
        if b[10] & 0x80 != 0 { p += 3 << (Int(b[10] & 7) + 1) }
        var frames = 0
        /// Skips data sub-blocks from `p`; false when the file ends first.
        func skipSubBlocks() -> Bool {
            while p < b.count {
                let n = Int(b[p])
                p += 1
                if n == 0 { return true }
                p += n
            }
            return false
        }
        while p < b.count {
            switch b[p] {
            case 0x3B:
                return nil
            case 0x21:
                p += 2
                if !skipSubBlocks() { return nil }
            case 0x2C:
                guard p + 10 <= b.count else { return nil }
                let packed = b[p + 9]
                p += 10
                if packed & 0x80 != 0 { p += 3 << (Int(packed & 7) + 1) }
                p += 1
                if !skipSubBlocks() { return nil }
                frames += 1
                if frames >= 2 { return AnimatedImageInfo(mime: "image/gif", width: width, height: height) }
            default:
                return nil
            }
        }
        return nil
    }

    private static func webp(_ b: [UInt8]) -> AnimatedImageInfo? {
        guard b.count >= 12, Array(b[0..<4]) == Array("RIFF".utf8), Array(b[8..<12]) == Array("WEBP".utf8) else {
            return nil
        }
        var p = 12
        var size: (Int, Int)?
        var frames = 0
        func u32(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
        func u24(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 }
        while p + 8 <= b.count {
            let fourcc = String(decoding: b[p..<p + 4], as: UTF8.self)
            let length = u32(p + 4)
            let start = p + 8
            guard length >= 0, start + length <= b.count else { break }
            if fourcc == "VP8X", length >= 10 { size = (1 + u24(start + 4), 1 + u24(start + 7)) }
            if fourcc == "ANMF" { frames += 1 }
            p = start + length + (length & 1)
        }
        guard let size, frames >= 2 else { return nil }
        return AnimatedImageInfo(mime: "image/webp", width: size.0, height: size.1)
    }
}

import CoreGraphics
import Foundation
import ImageIO

/// An animated GIF or WebP played by the app (#13), read by ImageIO. One frame is decoded at a time, when the
/// frame to show changes, at the size it is drawn (`maxPixelSize`): a 500-frame GIF never sits in memory.
public final class AnimatedFrames: @unchecked Sendable {
    public let count: Int
    public let delays: [TimeInterval]
    public let duration: TimeInterval
    public let pixelWidth: Int
    public let pixelHeight: Int

    private let source: CGImageSource
    private let maxPixelSize: Int
    /// Largest side accepted from a declared size.
    public static let maxSide = 4096
    public static let defaultMaxPixelSize = 1024
    private let lock = NSLock()
    private var cached: (index: Int, image: CGImage)?

    public init?(data: Data, maxPixelSize: Int? = nil) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0, let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = first[kCGImagePropertyPixelWidth] as? Int, let height = first[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        guard width > 0, height > 0, width <= Self.maxSide, height <= Self.maxSide else { return nil }
        self.source = source
        self.count = count
        self.maxPixelSize = maxPixelSize ?? Self.defaultMaxPixelSize
        pixelWidth = width
        pixelHeight = height
        delays = (0..<count).map { Self.delay(source, at: $0) }
        duration = delays.reduce(0, +)
    }

    /// Like the browsers: no delay, or one under 11 ms, plays at 100 ms.
    public static func normalizedDelay(_ seconds: Double?) -> TimeInterval {
        guard let seconds, seconds >= 0.011 else { return 0.1 }
        return seconds
    }

    /// The frame shown `elapsed` seconds after the start, looping.
    public func index(at elapsed: TimeInterval) -> Int {
        guard count > 1, duration > 0 else { return 0 }
        var time = elapsed.truncatingRemainder(dividingBy: duration)
        if time < 0 { time += duration }
        for (index, delay) in delays.enumerated() {
            if time < delay { return index }
            time -= delay
        }
        return count - 1
    }

    /// The composed frame `index`, decoded once while it shows.
    public func image(at index: Int) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        if let cached, cached.index == index { return cached.image }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        if let image { cached = (index, image) }
        return image
    }

    private static func delay(_ source: CGImageSource, at index: Int) -> TimeInterval {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let webp = properties?[kCGImagePropertyWebPDictionary] as? [CFString: Any]
        let raw = (gif?[kCGImagePropertyGIFUnclampedDelayTime] ?? gif?[kCGImagePropertyGIFDelayTime]
            ?? webp?[kCGImagePropertyWebPUnclampedDelayTime] ?? webp?[kCGImagePropertyWebPDelayTime]) as? Double
        return normalizedDelay(raw)
    }
}

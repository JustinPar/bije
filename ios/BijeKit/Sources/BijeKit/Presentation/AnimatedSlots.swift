import CoreGraphics
import Foundation

/// Which animated bubbles play (#13): at most `limit`, among those on screen, the newest first. The others
/// show their first frame (the JPEG thumbnail) until a place frees up.
public struct AnimatedSlots: Equatable, Sendable {
    public static let limit = 3
    private var visible: [String: Int64] = [:]

    public init() {}

    /// Newer is larger: the server's `seq`, and above every `seq` a send under way, in its local order.
    public static func order(seq: Int64?, localOrder: Int64) -> Int64 {
        seq ?? (Int64.max / 2 + localOrder)
    }

    public mutating func show(_ id: String, order: Int64) { visible[id] = order }

    public mutating func hide(_ id: String) { visible[id] = nil }

    public var playing: Set<String> {
        Set(visible.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(Self.limit).map(\.key))
    }
}

/// The bubble of an image whose size the server gave (#13): fitted in 240 × 320, never narrower than 120.
public enum BubbleImageSize {
    public static func fitted(width: Int, height: Int, maxWidth: Double = 240, maxHeight: Double = 320,
                              minWidth: Double = 120) -> CGSize? {
        guard width > 0, height > 0 else { return nil }
        let w = Double(width), h = Double(height)
        let scale = min(1, maxWidth / w, maxHeight / h)
        var size = CGSize(width: w * scale, height: h * scale)
        if size.width < minWidth {
            size = CGSize(width: minWidth, height: min(maxHeight, size.height * minWidth / size.width))
        }
        return size
    }
}

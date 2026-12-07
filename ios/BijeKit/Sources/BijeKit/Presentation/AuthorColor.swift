import Foundation

/// Colour of an author's name in group conversations: stable per user (derived from the id, the same
/// on every device), one of 8 pairs readable as text on the screen background (light: on white,
/// dark: on black, WCAG AA, checked by AuthorColorTests).
public enum AuthorColor {
    public struct Pair: Equatable, Sendable {
        public let light: RGB
        public let dark: RGB
    }

    public static let palette: [Pair] = [
        pair("#C62828", "#FF8A80"),   // red
        pair("#B45309", "#FFB74D"),   // orange
        pair("#2E7D32", "#81C784"),   // green
        pair("#00796B", "#4DB6AC"),   // teal
        pair("#1565C0", "#64B5F6"),   // blue
        pair("#4527A0", "#9FA8DA"),   // indigo
        pair("#8E24AA", "#CE93D8"),   // purple
        pair("#AD1457", "#F48FB1"),   // pink
    ]

    /// FNV-1a 32-bit hash of the lowercased id, modulo the palette size. Not `hashValue`, which
    /// changes at every launch.
    public static func index(for userId: String) -> Int {
        var hash: UInt32 = 2_166_136_261
        for byte in userId.lowercased().utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return Int(hash % UInt32(palette.count))
    }

    public static func pair(for userId: String) -> Pair { palette[index(for: userId)] }

    private static func pair(_ light: String, _ dark: String) -> Pair {
        guard let light = RGB(hex: light), let dark = RGB(hex: dark) else { preconditionFailure("bad palette hex") }
        return Pair(light: light, dark: dark)
    }
}

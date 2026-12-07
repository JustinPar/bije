import Foundation

/// RFC 3339 timestamps as the server writes them: always UTC `Z`, fractional seconds of any
/// length or absent (`2026-09-30T14:03:22.123456Z`, `2026-09-30T14:03:22Z`).
public enum Timestamp {
    nonisolated(unsafe) private static let whole: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    public static func parse(_ text: String) -> Date? {
        guard let dot = text.firstIndex(of: ".") else { return whole.date(from: text) }
        var end = text.index(after: dot)
        while end < text.endIndex, let ascii = text[end].asciiValue, (48...57).contains(ascii) {
            end = text.index(after: end)
        }
        let fraction = Double("0" + text[dot..<end]) ?? 0
        guard let seconds = whole.date(from: String(text[..<dot]) + text[end...]) else { return nil }
        return seconds.addingTimeInterval(fraction)
    }

    public static func format(_ date: Date) -> String {
        whole.string(from: date)
    }
}

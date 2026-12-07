import Foundation

/// What the emoji picker accepts as a reaction: one emoji character (grapheme), at most
/// `maxScalars` Unicode scalars (the server limit).
public enum EmojiInput {
    public static let maxScalars = 16

    /// The last emoji typed in `text`, nil when it holds none.
    public static func lastEmoji(in text: String) -> String? {
        text.reversed().first { isEmoji($0) && $0.unicodeScalars.count <= maxScalars }.map(String.init)
    }

    /// Drawn as an emoji: an emoji-presentation scalar (🙂, flags), or an emoji scalar made graphic by
    /// what follows it (❤️ with VS16, keycaps, ZWJ sequences). Plain digits, `#` and `©` are not.
    public static func isEmoji(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first else { return false }
        if first.properties.isEmojiPresentation { return true }
        return first.properties.isEmoji && character.unicodeScalars.count > 1
    }
}

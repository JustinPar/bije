import Foundation

/// Invite input on the onboarding screen: a full link `https://host/invite/<code>` (as printed by
/// `server invite`), such a link inside a pasted sentence (possibly followed by punctuation), or the
/// bare code. The code is 16 lowercase hex characters.
public enum InviteCode {
    /// Takes the longest run of ASCII hex characters right after the last `/invite/` (or at the start
    /// of the trimmed input when there is no `/invite/`) and requires exactly 16 of them.
    public static func parse(_ input: String) -> String? {
        var text = Substring(input.trimmingCharacters(in: .whitespacesAndNewlines))
        if let range = text.range(of: "/invite/", options: [.backwards, .caseInsensitive]) {
            text = text[range.upperBound...]
        }
        let run = text.prefix(while: { $0.isASCII && $0.isHexDigit })
        guard run.count == 16 else { return nil }
        return run.lowercased()
    }

    /// The server of a full invite link (#5): what precedes the last `/invite/`, from the start of the link (after the
    /// last space or opening bracket or quote, for a link inside a pasted sentence), normalized like the « Adresse du
    /// serveur » field (`AppConfig.normalizedServerURL`: `https://` when no scheme, no trailing slash). Nil for a bare
    /// code, an unusable address, or when the input holds no valid code.
    public static func serverURL(_ input: String) -> URL? {
        guard parse(input) != nil else { return nil }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = text.range(of: "/invite/", options: [.backwards, .caseInsensitive]) else { return nil }
        let prefix = text[..<range.lowerBound]
        let start = prefix.lastIndex(where: { $0.isWhitespace || "(«<\"'“‘[".contains($0) })
            .map { prefix.index(after: $0) } ?? prefix.startIndex
        return AppConfig.normalizedServerURL(String(prefix[start...]))
    }
}

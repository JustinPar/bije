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
}

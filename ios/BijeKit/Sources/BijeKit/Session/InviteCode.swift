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

    /// The server of a full invite link (#5): what precedes the last `/invite/`. Within it, the link starts at the last
    /// `http://` or `https://` (so « Rejoins-moi:https://x/invite/… » works); without a scheme, the server is the last
    /// word, after a space or punctuation (`host` or `host:port`). Then `AppConfig.normalizedServerURL`, so a crafted
    /// link (credentials, a path before `/invite/`) gives no server. Nil for a bare code, an unusable address, or when
    /// the input holds no valid code.
    public static func serverURL(_ input: String) -> URL? {
        guard parse(input) != nil else { return nil }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = text.range(of: "/invite/", options: [.backwards, .caseInsensitive]) else { return nil }
        let prefix = text[..<range.lowerBound]
        let schemes = ["https://", "http://"].compactMap {
            prefix.range(of: $0, options: [.backwards, .caseInsensitive])?.lowerBound
        }
        if let start = schemes.max() {
            return AppConfig.normalizedServerURL(String(prefix[start...]))
        }
        // Another scheme (`ftp://…`): no server, rather than the host read as an https address.
        if prefix.contains("://") { return nil }
        return AppConfig.normalizedServerURL(lastWord(of: prefix))
    }

    /// The trailing `host` or `host:port` of `text` (one trailing `/` ignored): letters, digits, `.`, `-`, `_`, and a
    /// `:` only before a port.
    private static func lastWord(of text: Substring) -> String {
        let text = text.hasSuffix("/") ? text.dropLast() : text
        let isHostCharacter: (Character) -> Bool = { $0.isLetter || $0.isNumber || ".-_".contains($0) }
        let tail = String(text.reversed().prefix(while: { isHostCharacter($0) || $0 == ":" }).reversed())
        let pieces = tail.split(separator: ":", omittingEmptySubsequences: false)
        guard let last = pieces.last else { return "" }
        if pieces.count >= 2, !last.isEmpty, last.allSatisfy(\.isASCII), last.allSatisfy(\.isNumber) {
            return "\(pieces[pieces.count - 2]):\(last)"
        }
        return String(last)
    }
}

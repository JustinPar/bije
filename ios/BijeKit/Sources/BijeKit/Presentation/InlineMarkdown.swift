import Foundation

/// Inline styles in message bodies: `**gras**`, `__italique__`, `*italique*`, `_italique_`, `~~barré~~`,
/// `` `code` ``, `[texte](https://…)`, bare `http(s)://…` links and links without a scheme (`www.exemple.fr`,
/// `exemple.fr/page`, opened as `https://`, spec 2026-10-13 section 2). No backslash escapes, so ordinary
/// text never loses a character: a construct that does not open AND close stays as typed.
/// A delimiter span opens on a delimiter not preceded by a letter or digit and followed by a non-space,
/// and closes on the same delimiter preceded by a non-space and not followed by a letter or digit
/// (so `snake_case`, `2 * 3 * 4` and `a=*b*c` stay as typed). Spans nest; no span crosses a line break.
/// Code spans take their contents literally; links accept only `http` and `https` URLs.
public enum InlineMarkdown {
    public struct Span: Equatable, Sendable {
        public var text: String
        public var bold: Bool
        public var italic: Bool
        public var strikethrough: Bool
        public var code: Bool
        /// Set for `[texte](url)`, for bare URLs and for links without a scheme.
        public var link: URL?

        public init(_ text: String, bold: Bool = false, italic: Bool = false, strikethrough: Bool = false,
                    code: Bool = false, link: URL? = nil) {
            self.text = text
            self.bold = bold
            self.italic = italic
            self.strikethrough = strikethrough
            self.code = code
            self.link = link
        }
    }

    public static func spans(_ source: String) -> [Span] { parse(source).spans }

    /// The text without the markers (list previews, reply quotes, VoiceOver).
    public static func plainText(_ source: String) -> String {
        spans(source).map(\.text).joined()
    }

    /// Spans plus whether the writer used any construct (a bare link, with or without a scheme, does not count).
    static func parse(_ source: String) -> (spans: [Span], formatted: Bool) {
        var scanner = Scanner(chars: Array(source))
        scanner.parse(0..<scanner.chars.count, Style())
        return (scanner.out, scanner.formatted)
    }

    /// For `Text(_:)`: presentation intents (bold, italic, strikethrough, code) and links.
    public static func attributed(_ source: String) -> AttributedString {
        var result = AttributedString()
        for span in spans(source) {
            var part = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.bold { intent.insert(.stronglyEmphasized) }
            if span.italic { intent.insert(.emphasized) }
            if span.strikethrough { intent.insert(.strikethrough) }
            if span.code { intent.insert(.code) }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            if let link = span.link { part.link = link }
            result += part
        }
        return result
    }

    /// `http://` or `https://` followed by a host, and parseable.
    static func isWebURL(_ string: String) -> URL? {
        let lower = string.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://"),
              let url = URL(string: string), let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private struct Style {
        var bold = false
        var italic = false
        var strikethrough = false
        var link: URL?
    }

    private enum Delimiter { case bold, italic, strikethrough }

    /// Works on one `[Character]` of the whole body, by index ranges: no allocation per character.
    private struct Scanner {
        let chars: [Character]
        var out: [Span] = []
        var formatted = false

        init(chars: [Character]) { self.chars = chars }

        private static func span(_ text: String, _ style: Style, code: Bool = false) -> Span {
            Span(text, bold: style.bold, italic: style.italic, strikethrough: style.strikethrough, code: code,
                 link: style.link)
        }

        private static func flush(_ buffer: inout String, _ style: Style, into out: inout [Span]) {
            if !buffer.isEmpty { out.append(span(buffer, style)); buffer = "" }
        }

        mutating func parse(_ range: Range<Int>, _ style: Style) {
            var buffer = ""
            var index = range.lowerBound
            let end = range.upperBound
            while index < end {
                let char = chars[index]
                if char == "`" {
                    if let close = codeClose(index, end) {
                        Self.flush(&buffer, style, into: &out)
                        out.append(Self.span(String(chars[(index + 1)..<close]), style, code: true))
                        formatted = true
                        index = close + 1
                        continue
                    }
                    if index + 1 < end, chars[index + 1] == "`" {      // `` is never an empty code span
                        buffer.append("``")
                        index += 2
                        continue
                    }
                }
                if char == "[", style.link == nil, let (textEnd, close, url) = link(index, end) {
                    Self.flush(&buffer, style, into: &out)
                    var inner = style
                    inner.link = url
                    parse((index + 1)..<textEnd, inner)
                    formatted = true
                    index = close + 1
                    continue
                }
                if char == "h" || char == "H", style.link == nil, let (urlEnd, url) = bareURL(index, end) {
                    Self.flush(&buffer, style, into: &out)
                    var inner = style
                    inner.link = url
                    out.append(Self.span(String(chars[index..<urlEnd]), inner))
                    index = urlEnd
                    continue
                }
                if char.isASCII, Self.isWordChar(char), style.link == nil,
                   let (urlEnd, url) = schemelessURL(index, end) {
                    Self.flush(&buffer, style, into: &out)
                    var inner = style
                    inner.link = url
                    out.append(Self.span(String(chars[index..<urlEnd]), inner))
                    index = urlEnd
                    continue
                }
                if let (length, kind) = delimiter(index, end), canOpen(index, length, end),
                   let close = closing(from: index + length, marker: char, length: length, end: end) {
                    Self.flush(&buffer, style, into: &out)
                    var inner = style
                    switch kind {
                    case .bold: inner.bold = true
                    case .italic: inner.italic = true
                    case .strikethrough: inner.strikethrough = true
                    }
                    parse((index + length)..<close, inner)
                    formatted = true
                    index = close + length
                    continue
                }
                buffer.append(char)
                index += 1
            }
            Self.flush(&buffer, style, into: &out)
        }

        private static func isWordChar(_ char: Character) -> Bool { char.isLetter || char.isNumber }

        /// Closing backtick on the same line, with at least one character inside.
        /// Like the other delimiters, a code span sits at word boundaries: French apostrophes typed as
        /// backticks, as in « l`ami », stay as typed.
        private func codeClose(_ open: Int, _ end: Int) -> Int? {
            if open > 0, Self.isWordChar(chars[open - 1]) { return nil }
            var index = open + 1
            while index < end {
                let char = chars[index]
                if char.isNewline { return nil }
                if char == "`" {
                    if index == open + 1 { return nil }
                    if index + 1 >= end || !Self.isWordChar(chars[index + 1]) { return index }
                }
                index += 1
            }
            return nil
        }

        /// `[text](http(s)://…)` on one line: index of `]`, index of `)`, and the URL.
        private func link(_ open: Int, _ end: Int) -> (Int, Int, URL)? {
            var index = open + 1
            while index < end, chars[index] != "]" {
                if chars[index].isNewline || chars[index] == "[" { return nil }
                index += 1
            }
            let textEnd = index
            guard textEnd > open + 1, textEnd + 1 < end, chars[textEnd + 1] == "(" else { return nil }
            var depth = 0
            index = textEnd + 2
            while index < end {
                let char = chars[index]
                if char.isWhitespace { return nil }
                if char == "(" { depth += 1 }
                if char == ")" {
                    if depth == 0 { break }
                    depth -= 1
                }
                index += 1
            }
            guard index < end, let url = InlineMarkdown.isWebURL(String(chars[(textEnd + 2)..<index])) else {
                return nil
            }
            return (textEnd, index, url)
        }

        /// Case-insensitive ASCII prefix match at `index`.
        private func matches(_ pattern: String, at index: Int, _ end: Int) -> Bool {
            var position = index
            for scalar in pattern.utf8 {
                guard position < end, let ascii = chars[position].asciiValue,
                      ascii == scalar || (ascii | 0x20) == scalar else { return false }
                position += 1
            }
            return true
        }

        /// A bare URL up to the next whitespace, without trailing punctuation or an unbalanced `)`.
        private func bareURL(_ start: Int, _ end: Int) -> (Int, URL)? {
            if start > 0, Self.isWordChar(chars[start - 1]) { return nil }
            let prefix: Int
            if matches("https://", at: start, end) { prefix = 8 }
            else if matches("http://", at: start, end) { prefix = 7 }
            else { return nil }
            let index = candidateEnd(start, keeping: prefix, end)
            guard index > start + prefix, let url = InlineMarkdown.isWebURL(String(chars[start..<index])) else {
                return nil
            }
            return (index, url)
        }

        /// End of a link candidate: the next whitespace, then without trailing punctuation or an unbalanced `)`,
        /// never shorter than `keeping` characters.
        private func candidateEnd(_ start: Int, keeping: Int, _ end: Int) -> Int {
            var index = start + keeping
            while index < end, !chars[index].isWhitespace { index += 1 }
            var opened = 0, closed = 0
            for position in start..<index {
                if chars[position] == "(" { opened += 1 }
                if chars[position] == ")" { closed += 1 }
            }
            while index > start + keeping {
                let last = chars[index - 1]
                if ".,;:!?'\"".contains(last) {
                    index -= 1
                } else if last == ")" && closed > opened {
                    closed -= 1
                    index -= 1
                } else {
                    break
                }
            }
            return index
        }

        private static let schemelessTLDs: Set<String> = [
            "com", "org", "net", "fr", "eu", "be", "ch", "ca", "io", "dev", "app", "info", "me", "co", "ai", "uk", "de",
        ]

        /// A link without a scheme (`www.exemple.fr`, `exemple.fr/page`), opened as `https://` + the text.
        /// Starts on an ASCII letter or digit not preceded by a letter, digit, `@`, `.`, `/`, `-` or `:`
        /// (not inside an e-mail address or a word). The host (up to `/`, `?`, `#` or `:`) has at least two
        /// labels of 1 to 63 `[A-Za-z0-9-]`, no `-` at either end, a letters-only TLD, and either starts with
        /// `www.` with three labels or more, or ends with a TLD of the list.
        private func schemelessURL(_ start: Int, _ end: Int) -> (Int, URL)? {
            if start > 0 {
                let previous = chars[start - 1]
                if Self.isWordChar(previous) || "@./-:".contains(previous) { return nil }
            }
            let index = candidateEnd(start, keeping: 0, end)
            var hostEnd = start
            while hostEnd < index, !"/?#:".contains(chars[hostEnd]) { hostEnd += 1 }
            let labels = String(chars[start..<hostEnd]).split(separator: ".", omittingEmptySubsequences: false)
            guard labels.count >= 2, labels.allSatisfy({ label in
                (1...63).contains(label.count) && label.first != "-" && label.last != "-"
                    && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            }), let tld = labels.last, tld.allSatisfy(\.isLetter) else { return nil }
            let www = labels.count >= 3 && labels[0].lowercased() == "www"
            guard www || Self.schemelessTLDs.contains(tld.lowercased()),
                  let url = URL(string: "https://" + String(chars[start..<index])),
                  let host = url.host, !host.isEmpty else { return nil }
            return (index, url)
        }

        private func delimiter(_ index: Int, _ end: Int) -> (Int, Delimiter)? {
            let char = chars[index]
            let doubled = index + 1 < end && chars[index + 1] == char
            switch char {
            case "*": return doubled ? (2, .bold) : (1, .italic)
            case "_": return (doubled ? 2 : 1, .italic)
            case "~": return doubled ? (2, .strikethrough) : nil
            default: return nil
            }
        }

        private func canOpen(_ index: Int, _ length: Int, _ end: Int) -> Bool {
            let after = index + length
            guard after < end, !chars[after].isWhitespace else { return false }
            if index > 0, Self.isWordChar(chars[index - 1]) { return false }
            return true
        }

        /// Index of the closing marker for a span whose content starts at `start`, nil if none on this line.
        private func closing(from start: Int, marker: Character, length: Int, end: Int) -> Int? {
            var index = start + 1                              // at least one character inside
            while index + length <= end {
                if chars[index].isNewline { return nil }
                if chars[index] == marker, length == 1 || chars[index + 1] == marker,
                   !chars[index - 1].isWhitespace {
                    let after = index + length
                    let next: Character? = after < end ? chars[after] : nil
                    let atWordEnd = next.map { !Self.isWordChar($0) } ?? true
                    // A single `*` or `_` must not be half of a double one (`*a**`).
                    let whole = length == 2 || (next != marker && chars[index - 1] != marker)
                    if atWordEnd && whole { return index }
                }
                index += 1
            }
            return nil
        }
    }
}

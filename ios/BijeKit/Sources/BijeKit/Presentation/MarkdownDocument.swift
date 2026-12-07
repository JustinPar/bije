import Foundation

/// A message body as Markdown blocks, each holding `InlineMarkdown` spans.
/// Blocks are recognised per line, only at the start of the line:
/// `# `, `## `, `### ` headings; `> ` quotes (consecutive lines form one block); `- `, `* `, `+ ` bullets
/// and `1. ` / `1) ` numbered items; a fenced code block between a line ```` ``` ```` (optionally followed
/// by a language word) and the next line ```` ``` ````, kept verbatim. An unclosed fence leaves the rest
/// of the message as unstyled text. Every other line is paragraph text, line breaks kept as typed, so
/// a body with no construct is one paragraph equal to the body.
public struct MarkdownDocument: Equatable, Sendable {
    public typealias Span = InlineMarkdown.Span

    public enum Block: Equatable, Sendable {
        case paragraph([Span])
        case heading(level: Int, [Span])
        case quote([Span])
        /// `marker` is "•" for bullets, the typed number for numbered items ("1.", "2)").
        case listItem(marker: String, [Span])
        case codeBlock(language: String?, String)
    }

    public let blocks: [Block]
    /// The writer used a construct (a bare URL alone does not count): the composer shows a preview.
    public let hasFormatting: Bool

    public init(parsing source: String) {
        var parser = Parser()
        parser.run(source)
        blocks = parser.blocks
        hasFormatting = parser.formatted
    }

    /// Parses once per distinct body: bubbles re-render on scroll and would otherwise re-parse each time.
    public static func cached(_ source: String) -> MarkdownDocument {
        let key = source as NSString
        if let box = DocumentCache.shared.object(forKey: key) { return box.document }
        let document = MarkdownDocument(parsing: source)
        DocumentCache.shared.setObject(DocumentBox(document), forKey: key)
        return document
    }

    /// The text without markers: list previews, reply quotes, VoiceOver. Bullets read "• ", numbered
    /// items keep their number, code fences are dropped (contents kept), links give their text.
    public var plainText: String {
        blocks.map { block in
            switch block {
            case .paragraph(let spans), .heading(_, let spans), .quote(let spans):
                return Self.text(spans)
            case .listItem(let marker, let spans):
                return "\(marker) \(Self.text(spans))"
            case .codeBlock(_, let code):
                return code
            }
        }.joined(separator: "\n")
    }

    private static func text(_ spans: [Span]) -> String { spans.map(\.text).joined() }
}

private final class DocumentBox {
    let document: MarkdownDocument
    init(_ document: MarkdownDocument) { self.document = document }
}

/// NSCache is thread-safe and evicts on its own; the count limit keeps it small.
private enum DocumentCache {
    static let shared: NSCache<NSString, DocumentBox> = {
        let cache = NSCache<NSString, DocumentBox>()
        cache.countLimit = 300
        return cache
    }()
}

private struct Parser {
    typealias Block = MarkdownDocument.Block

    private struct Line {
        let text: Substring
        /// The line break after it as typed ("\n", "\r\n", …), empty for the last line.
        let separator: String
    }

    private enum Group { case paragraph, quote }

    /// A block, or paragraph text kept raw until every block is known (see `finish`).
    private enum Item {
        case block(Block)
        /// `styled` is false for the rest of a message after an unclosed fence.
        case text(String, styled: Bool)
    }

    var blocks: [Block] = []
    var formatted = false
    private var items: [Item] = []
    private var group: Group?
    private var groupText = ""
    private var groupSeparator = ""

    mutating func run(_ source: String) {
        let lines = Self.split(source)
        var index = 0
        while index < lines.count {
            let line = lines[index].text
            if let language = Self.fenceLanguage(line) {
                guard let close = lines[(index + 1)...].firstIndex(where: { $0.text == "```" }) else {
                    // Unclosed: the rest stays as typed, unstyled, together with the paragraph lines
                    // just before it, so a stray ``` in ordinary text does not split the body.
                    var rest = Self.join(lines[index...])
                    if group == .paragraph {
                        rest = groupText + groupSeparator + rest
                        group = nil
                        groupText = ""
                        groupSeparator = ""
                    }
                    closeGroup()
                    items.append(.text(rest, styled: false))
                    break
                }
                closeGroup()
                items.append(.block(.codeBlock(language: language.isEmpty ? nil : language,
                                               Self.join(lines[(index + 1)..<close]))))
                formatted = true
                index = close + 1
                continue
            }
            if let (level, content) = Self.heading(line) {
                closeGroup()
                items.append(.block(.heading(level: level, inline(content))))
                formatted = true
            } else if let content = Self.content(line, after: "> ") {
                append(content, separator: lines[index].separator, to: .quote)
            } else if let (marker, content) = Self.listItem(line) {
                closeGroup()
                items.append(.block(.listItem(marker: marker, inline(content))))
                formatted = true
            } else {
                append(line, separator: lines[index].separator, to: .paragraph)
            }
            index += 1
        }
        closeGroup()
        finish()
    }

    /// Paragraph text becomes blocks. Next to other blocks, blank lines would draw as empty rows: the
    /// paragraphs lose their leading and trailing blank lines (blank-only ones disappear). A document
    /// that is only paragraph text keeps every character.
    private mutating func finish() {
        let hasBlocks = items.contains { if case .block = $0 { return true } else { return false } }
        for item in items {
            switch item {
            case .block(let block):
                blocks.append(block)
            case .text(var text, let styled):
                if hasBlocks { text = Self.trimBlankLines(text) }
                guard !text.isEmpty else { continue }
                blocks.append(.paragraph(styled ? inline(text) : [InlineMarkdown.Span(text)]))
            }
        }
    }

    private mutating func inline(_ text: some StringProtocol) -> [InlineMarkdown.Span] {
        let (spans, used) = InlineMarkdown.parse(String(text))
        if used { formatted = true }
        return spans
    }

    private mutating func append(_ text: Substring, separator: String, to kind: Group) {
        if group != kind {
            closeGroup()
            group = kind
            if kind == .quote { formatted = true }
        } else {
            groupText += groupSeparator
        }
        groupText += text
        groupSeparator = separator
    }

    private mutating func closeGroup() {
        guard let kind = group else { return }
        switch kind {
        case .paragraph: items.append(.text(groupText, styled: true))
        case .quote: items.append(.block(.quote(inline(groupText))))
        }
        group = nil
        groupText = ""
        groupSeparator = ""
    }

    /// Drops whole lines made only of spaces at both ends of `text`, with their line breaks.
    private static func trimBlankLines(_ text: String) -> String {
        var lines = split(text)
        while lines.count > 1, let first = lines.first, first.text.allSatisfy(\.isWhitespace) {
            lines.removeFirst()
        }
        while lines.count > 1, let last = lines.last, last.text.allSatisfy(\.isWhitespace) {
            lines.removeLast()
        }
        if lines.count == 1, lines[0].text.allSatisfy(\.isWhitespace) { return "" }
        return join(lines[...])
    }

    // MARK: Lines

    private static func split(_ source: String) -> [Line] {
        var lines: [Line] = []
        var start = source.startIndex
        var index = start
        while index < source.endIndex {
            let char = source[index]
            let next = source.index(after: index)
            if char.isNewline {
                lines.append(Line(text: source[start..<index], separator: String(char)))
                start = next
            }
            index = next
        }
        lines.append(Line(text: source[start...], separator: ""))
        return lines
    }

    private static func join(_ lines: ArraySlice<Line>) -> String {
        var text = ""
        for (offset, line) in lines.enumerated() {
            text += line.text
            if offset < lines.count - 1 { text += line.separator }
        }
        return text
    }

    /// "```" or "```swift": the language ("" for none); nil when the line is not a fence.
    private static func fenceLanguage(_ line: Substring) -> String? {
        guard line.hasPrefix("```") else { return nil }
        let rest = line.dropFirst(3)
        guard rest.allSatisfy({ $0.isLetter || $0.isNumber || "+-_#.".contains($0) }) else { return nil }
        return String(rest)
    }

    /// Text after `prefix`, when it holds something other than spaces.
    private static func content(_ line: Substring, after prefix: String) -> Substring? {
        guard line.hasPrefix(prefix) else { return nil }
        let rest = line.dropFirst(prefix.count)
        return rest.allSatisfy(\.isWhitespace) ? nil : rest
    }

    private static func heading(_ line: Substring) -> (Int, Substring)? {
        for level in 1...3 {
            if let content = content(line, after: String(repeating: "#", count: level) + " ") {
                return (level, content)
            }
        }
        return nil
    }

    private static func listItem(_ line: Substring) -> (String, Substring)? {
        for bullet in ["- ", "* ", "+ "] {
            if let content = content(line, after: bullet) { return ("•", content) }
        }
        let digits = line.prefix(while: { $0.isASCII && $0.isNumber })
        guard (1...9).contains(digits.count) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard let punctuation = rest.first, punctuation == "." || punctuation == ")",
              let content = content(rest.dropFirst(), after: " ") else { return nil }
        return (String(digits) + String(punctuation), content)
    }
}

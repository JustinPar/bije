import BijeKit
import SwiftUI

/// A message body drawn from its `MarkdownDocument`: headings, quotes, lists, code blocks and inline
/// styles. Used by the bubble and by the composer's preview, so both look the same.
struct MarkdownText: View {
    let source: String
    /// On my blue bubble: white underlined links and white bars; on others: accent.
    let onOutgoing: Bool
    /// The author's custom bubble style: links, quotes and code follow its text colour (the pair is
    /// AA, so they stay readable); links are underlined since they no longer differ by colour.
    var style: MessageStyle? = nil
    /// Display names of the conversation's members: their `@mentions` are highlighted (never in code).
    var mentionNames: [String] = []

    /// Prose fonts carry the typeface explicitly: an environment `.fontDesign` would also override the
    /// monospaced design of code, so the bubble sets none. Code always stays monospaced.
    private func prose(_ textStyle: Font.TextStyle, bold: Bool = false) -> Font {
        let font = style.map { Font.system(textStyle, design: $0.typeface.design) } ?? Font.system(textStyle)
        return bold ? font.bold() : font
    }

    var body: some View {
        // Parsed once per distinct body (cache in BijeKit), not on every re-render.
        let document = MarkdownDocument.cached(source)
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(Array(document.blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .tint(linkColor)
    }

    @ViewBuilder private func view(for block: MarkdownDocument.Block) -> some View {
        switch block {
        case .paragraph(let spans):
            text(spans, base: prose(.body))
        case .heading(let level, let spans):
            text(spans, base: level == 1 ? prose(.title3, bold: true) : prose(.headline))
                .accessibilityAddTraits(.isHeader)
        case .quote(let spans):
            text(spans, base: prose(.body))
                .foregroundStyle(quoteColor)
                .padding(.leading, Theme.Spacing.s + 3)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(barColor).frame(width: 3)
                }
        case .listItem(let marker, let spans):
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs + 2) {
                Text(verbatim: marker).font(prose(.body)).monospacedDigit()
                text(spans, base: prose(.body))
            }
        case .codeBlock(_, let code):
            Text(verbatim: code)
                .font(.system(.callout, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Theme.Spacing.s)
                .padding(.vertical, Theme.Spacing.xs + 2)
                .background(codeBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    private func text(_ spans: [InlineMarkdown.Span], base: Font) -> some View {
        LinkAwareText(string: attributed(spans, base: base))
            .font(base)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func attributed(_ spans: [InlineMarkdown.Span], base: Font) -> AttributedString {
        var result = AttributedString()
        var codeRanges: [Range<AttributedString.Index>] = []
        for span in spans {
            var part = AttributedString(span.text)
            if span.bold || span.italic || span.code {
                var font = span.code ? Font.system(.body, design: .monospaced) : base
                if span.bold { font = font.bold() }
                if span.italic { font = font.italic() }
                part.font = font
            }
            if span.code { part.backgroundColor = codeBackground }
            if span.strikethrough { part.strikethroughStyle = .single }
            if let link = span.link {
                part.link = link
                part.foregroundColor = linkColor
                if onOutgoing || style != nil { part.underlineStyle = .single }
            }
            let start = result.endIndex
            result += part
            if span.code { codeRanges.append(start..<result.endIndex) }
        }
        return highlightingMentions(in: result, codeRanges: codeRanges)
    }

    /// Marks `@Name` runs on top of the Markdown runs (a mention inside bold stays bold): the accent
    /// colour on a default incoming bubble (AA there, see BrandColorTests); on my blue bubble or a
    /// custom style, where a blue would not be readable, an underline in the text colour. Code spans
    /// are left alone.
    private func highlightingMentions(in text: AttributedString, codeRanges: [Range<AttributedString.Index>]) -> AttributedString {
        guard !mentionNames.isEmpty else { return text }
        var text = text
        let plain = String(text.characters)
        let coloured = style == nil && !onOutgoing
        for range in Mentions.ranges(in: plain, names: mentionNames) {
            let lower = text.characters.index(text.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: range.lowerBound))
            let upper = text.characters.index(lower, offsetBy: plain.distance(from: range.lowerBound, to: range.upperBound))
            if codeRanges.contains(where: { $0.overlaps(lower..<upper) }) { continue }
            if coloured {
                text[lower..<upper].foregroundColor = Theme.Palette.accent
            } else {
                text[lower..<upper].underlineStyle = .single
            }
        }
        return text
    }

    private var customText: Color? { style.map { Color($0.text) } }
    private var linkColor: Color { customText ?? (onOutgoing ? Theme.Palette.onBrand : Theme.Palette.accent) }
    /// Solid colours, not `.secondary`: translucent white on the blue bubble falls under AA.
    private var quoteColor: Color { customText ?? (onOutgoing ? Theme.Palette.onBrand : Theme.Palette.incomingMeta) }
    private var barColor: Color { customText?.opacity(0.7) ?? (onOutgoing ? Theme.Palette.onBrand.opacity(0.7) : Theme.Palette.accent) }
    /// A shade over the bubble: darker blue under white text, a light grey film on incoming bubbles.
    private var codeBackground: Color { customText?.opacity(0.14) ?? (onOutgoing ? Color.black.opacity(0.22) : Color.primary.opacity(0.08)) }
}

#Preview("Markdown") {
    let source = "# Samedi\nOn fait **comme ça** :\n- Tom : ~~gâteau~~ _tarte_\n1. midi\n> pas avant\n"
        + "```\nlet heure = 12\n```\nPlan : [ici](https://exemple.fr) et `12 h`"
    VStack(spacing: 12) {
        MarkdownText(source: source, onOutgoing: true).padding(12).foregroundStyle(.white)
            .background(Theme.Palette.bubbleOutgoing, in: RoundedRectangle(cornerRadius: 18))
        MarkdownText(source: source, onOutgoing: false).padding(12)
            .background(Theme.Palette.bubbleIncoming, in: RoundedRectangle(cornerRadius: 18))
    }
    .padding()
}

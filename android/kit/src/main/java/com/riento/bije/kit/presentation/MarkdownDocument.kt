package com.riento.bije.kit.presentation

/**
 * A message body as Markdown blocks, each holding [InlineMarkdown] spans.
 * Blocks are recognised per line, only at the start of the line:
 * `# `, `## `, `### ` headings; `> ` quotes (consecutive lines form one block); `- `, `* `, `+ ` bullets
 * and `1. ` / `1) ` numbered items; a fenced code block between a line ```` ``` ```` (optionally followed
 * by a language word) and the next line ```` ``` ````, kept verbatim. An unclosed fence leaves the rest
 * of the message as unstyled text. Every other line is paragraph text, line breaks kept as typed, so
 * a body with no construct is one paragraph equal to the body.
 */
data class MarkdownDocument(
    val blocks: List<Block>,
    /** The writer used a construct (a bare URL alone does not count): the composer shows a preview. */
    val hasFormatting: Boolean,
) {
    sealed interface Block {
        data class Paragraph(val spans: List<InlineMarkdown.Span>) : Block
        data class Heading(val level: Int, val spans: List<InlineMarkdown.Span>) : Block
        data class Quote(val spans: List<InlineMarkdown.Span>) : Block

        /** [marker] is "•" for bullets, the typed number for numbered items ("1.", "2)"). */
        data class ListItem(val marker: String, val spans: List<InlineMarkdown.Span>) : Block
        data class CodeBlock(val language: String?, val code: String) : Block
    }

    /**
     * The text without markers: list previews, reply quotes, TalkBack. Bullets read "• ", numbered
     * items keep their number, code fences are dropped (contents kept), links give their text.
     */
    val plainText: String
        get() = blocks.joinToString("\n") { block ->
            when (block) {
                is Block.Paragraph -> text(block.spans)
                is Block.Heading -> text(block.spans)
                is Block.Quote -> text(block.spans)
                is Block.ListItem -> "${block.marker} ${text(block.spans)}"
                is Block.CodeBlock -> block.code
            }
        }

    /** Every link of the body in reading order (cases `contract/cases/links.json`); a code block holds none. */
    val links: List<InlineMarkdown.Link>
        get() = blocks.flatMap { block ->
            when (block) {
                is Block.Paragraph -> InlineMarkdown.links(block.spans)
                is Block.Heading -> InlineMarkdown.links(block.spans)
                is Block.Quote -> InlineMarkdown.links(block.spans)
                is Block.ListItem -> InlineMarkdown.links(block.spans)
                is Block.CodeBlock -> emptyList()
            }
        }

    companion object {
        private const val CACHE_LIMIT = 300

        /** The link « Liens » shows for a message without a preview card: the body's first one, null without any. */
        fun firstLink(body: String): String? = cached(body).links.firstOrNull()?.url

        /** Access-ordered: the least recently used body is evicted first. */
        private val cache = object : LinkedHashMap<String, MarkdownDocument>(64, 0.75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, MarkdownDocument>?) = size > CACHE_LIMIT
        }

        fun parse(source: String): MarkdownDocument {
            val parser = Parser()
            parser.run(source)
            return MarkdownDocument(parser.blocks, parser.formatted)
        }

        /** Parses once per distinct body: bubbles re-render on scroll and would otherwise re-parse each time. */
        fun cached(source: String): MarkdownDocument {
            synchronized(cache) { cache[source]?.let { return it } }
            val document = parse(source)
            synchronized(cache) { cache[source] = document }
            return document
        }

        private fun text(spans: List<InlineMarkdown.Span>) = spans.joinToString("") { it.text }
    }
}

private class Parser {
    private class Line(
        val text: String,
        /** The line break after it as typed ("\n", "\r\n", …), empty for the last line. */
        val separator: String,
    )

    private enum class Group { PARAGRAPH, QUOTE }

    /** A block, or paragraph text kept raw until every block is known (see [finish]). */
    private sealed interface Item {
        class BlockItem(val block: MarkdownDocument.Block) : Item

        /** [styled] is false for the rest of a message after an unclosed fence. */
        class Text(val text: String, val styled: Boolean) : Item
    }

    val blocks = mutableListOf<MarkdownDocument.Block>()
    var formatted = false
    private val items = mutableListOf<Item>()
    private var group: Group? = null
    private var groupText = StringBuilder()
    private var groupSeparator = ""

    fun run(source: String) {
        val lines = split(source)
        var index = 0
        while (index < lines.size) {
            val line = lines[index].text
            val language = fenceLanguage(line)
            if (language != null) {
                val close = (index + 1 until lines.size).firstOrNull { lines[it].text == "```" }
                if (close == null) {
                    // Unclosed: the rest stays as typed, unstyled, together with the paragraph lines
                    // just before it, so a stray ``` in ordinary text does not split the body.
                    var rest = join(lines.subList(index, lines.size))
                    if (group == Group.PARAGRAPH) {
                        rest = groupText.toString() + groupSeparator + rest
                        group = null
                        groupText = StringBuilder()
                        groupSeparator = ""
                    }
                    closeGroup()
                    items += Item.Text(rest, styled = false)
                    break
                }
                closeGroup()
                items += Item.BlockItem(
                    MarkdownDocument.Block.CodeBlock(language.ifEmpty { null }, join(lines.subList(index + 1, close))),
                )
                formatted = true
                index = close + 1
                continue
            }
            val heading = heading(line)
            val quote = content(line, "> ")
            val listItem = listItem(line)
            when {
                heading != null -> {
                    closeGroup()
                    items += Item.BlockItem(MarkdownDocument.Block.Heading(heading.first, inline(heading.second)))
                    formatted = true
                }
                quote != null -> append(quote, lines[index].separator, Group.QUOTE)
                listItem != null -> {
                    closeGroup()
                    items += Item.BlockItem(MarkdownDocument.Block.ListItem(listItem.first, inline(listItem.second)))
                    formatted = true
                }
                else -> append(line, lines[index].separator, Group.PARAGRAPH)
            }
            index += 1
        }
        closeGroup()
        finish()
    }

    /**
     * Paragraph text becomes blocks. Next to other blocks, blank lines would draw as empty rows: the
     * paragraphs lose their leading and trailing blank lines (blank-only ones disappear). A document
     * that is only paragraph text keeps every character.
     */
    private fun finish() {
        val hasBlocks = items.any { it is Item.BlockItem }
        for (item in items) {
            when (item) {
                is Item.BlockItem -> blocks += item.block
                is Item.Text -> {
                    val text = if (hasBlocks) trimBlankLines(item.text) else item.text
                    if (text.isEmpty()) continue
                    blocks += MarkdownDocument.Block.Paragraph(if (item.styled) inline(text) else listOf(InlineMarkdown.Span(text)))
                }
            }
        }
    }

    private fun inline(text: String): List<InlineMarkdown.Span> {
        val (spans, used) = InlineMarkdown.parse(text)
        if (used) formatted = true
        return spans
    }

    private fun append(text: String, separator: String, kind: Group) {
        if (group != kind) {
            closeGroup()
            group = kind
            if (kind == Group.QUOTE) formatted = true
        } else {
            groupText.append(groupSeparator)
        }
        groupText.append(text)
        groupSeparator = separator
    }

    private fun closeGroup() {
        val kind = group ?: return
        when (kind) {
            Group.PARAGRAPH -> items += Item.Text(groupText.toString(), styled = true)
            Group.QUOTE -> items += Item.BlockItem(MarkdownDocument.Block.Quote(inline(groupText.toString())))
        }
        group = null
        groupText = StringBuilder()
        groupSeparator = ""
    }

    private companion object {
        /** Drops whole lines made only of spaces at both ends of [text], with their line breaks. */
        fun trimBlankLines(text: String): String {
            val lines = split(text).toMutableList()
            while (lines.size > 1 && allWhitespace(lines.first().text)) lines.removeAt(0)
            while (lines.size > 1 && allWhitespace(lines.last().text)) lines.removeAt(lines.size - 1)
            if (lines.size == 1 && allWhitespace(lines[0].text)) return ""
            return join(lines)
        }

        // Lines

        fun split(source: String): List<Line> {
            val lines = mutableListOf<Line>()
            var start = 0
            var index = 0
            while (index < source.length) {
                val char = source[index]
                if (isNewlineScalar(char.code)) {
                    val separator = if (char == '\r' && index + 1 < source.length && source[index + 1] == '\n') "\r\n" else char.toString()
                    lines += Line(source.substring(start, index), separator)
                    index += separator.length
                    start = index
                } else {
                    index += 1
                }
            }
            lines += Line(source.substring(start), "")
            return lines
        }

        fun join(lines: List<Line>): String {
            val text = StringBuilder()
            lines.forEachIndexed { offset, line ->
                text.append(line.text)
                if (offset < lines.size - 1) text.append(line.separator)
            }
            return text.toString()
        }

        /** "```" or "```swift": the language ("" for none); null when the line is not a fence. */
        fun fenceLanguage(line: String): String? {
            if (!line.startsWith("```")) return null
            val rest = line.substring(3)
            val valid = graphemes(rest).all { isLetter(it) || isNumber(it) || (it.length == 1 && it[0] in "+-_#.") }
            return if (valid) rest else null
        }

        /** Text after [prefix], when it holds something other than spaces. */
        fun content(line: String, prefix: String): String? {
            if (!line.startsWith(prefix)) return null
            val rest = line.substring(prefix.length)
            return if (allWhitespace(rest)) null else rest
        }

        fun heading(line: String): Pair<Int, String>? {
            for (level in 1..3) {
                content(line, "#".repeat(level) + " ")?.let { return level to it }
            }
            return null
        }

        fun listItem(line: String): Pair<String, String>? {
            for (bullet in listOf("- ", "* ", "+ ")) {
                content(line, bullet)?.let { return "•" to it }
            }
            val digits = line.takeWhile { it in '0'..'9' }
            if (digits.length !in 1..9) return null
            val rest = line.substring(digits.length)
            val punctuation = rest.firstOrNull() ?: return null
            if (punctuation != '.' && punctuation != ')') return null
            val content = content(rest.substring(1), " ") ?: return null
            return digits + punctuation to content
        }
    }
}

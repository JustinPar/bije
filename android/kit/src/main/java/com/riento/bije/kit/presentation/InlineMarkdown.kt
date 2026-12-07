package com.riento.bije.kit.presentation

import java.net.URI
import java.net.URISyntaxException

/**
 * Inline styles in message bodies: `**gras**`, `__italique__`, `*italique*`, `_italique_`, `~~barré~~`,
 * `` `code` ``, `[texte](https://…)`, bare `http(s)://…` links and links without a scheme
 * (`www.exemple.fr`, `exemple.fr/page`, opened as `https://` + the typed text; rules in
 * `docs/superpowers/specs/2026-10-13-link-previews-design.md`, section 2). No backslash escapes, so ordinary
 * text never loses a character: a construct that does not open AND close stays as typed.
 * A delimiter span opens on a delimiter not preceded by a letter or digit and followed by a non-space,
 * and closes on the same delimiter preceded by a non-space and not followed by a letter or digit
 * (so `snake_case`, `2 * 3 * 4` and `a=*b*c` stay as typed). Spans nest; no span crosses a line break.
 * Code spans take their contents literally; links accept only `http` and `https` URLs.
 */
object InlineMarkdown {
    data class Span(
        val text: String,
        val bold: Boolean = false,
        val italic: Boolean = false,
        val strikethrough: Boolean = false,
        val code: Boolean = false,
        /** Set for `[texte](url)` and for bare URLs: the URL as typed (`https://` + the text without a scheme). */
        val link: String? = null,
    )

    fun spans(source: String): List<Span> = parse(source).first

    /** The text without the markers (list previews, reply quotes, TalkBack). */
    fun plainText(source: String): String = spans(source).joinToString("") { it.text }

    /** A link of a text: what it shows and the URL it opens. */
    data class Link(val text: String, val url: String)

    /** The links of [spans] in order, the consecutive spans of one link (`[un **beau** site](…)`) merged into one. */
    fun links(spans: List<Span>): List<Link> {
        val links = mutableListOf<Link>()
        var previous: String? = null
        for (span in spans) {
            val url = span.link
            if (url != null && url == previous) {
                links[links.lastIndex] = Link(links.last().text + span.text, url)
            } else if (url != null) {
                links += Link(span.text, url)
            }
            previous = url
        }
        return links
    }

    /** Spans plus whether the writer used any construct (a bare URL, with or without a scheme, does not count). */
    internal fun parse(source: String): Pair<List<Span>, Boolean> {
        val scanner = Scanner(graphemes(source))
        scanner.parse(0, scanner.chars.size, Style())
        return scanner.out to scanner.formatted
    }

    /**
     * `http://` or `https://` followed by a host. Swift checks `URL(string:)`, which encodes what it
     * does not accept; here only the host is required (no whitespace can reach this point).
     */
    internal fun isWebUrl(string: String): String? {
        val lower = string.lowercase()
        val prefix = when {
            lower.startsWith("https://") -> 8
            lower.startsWith("http://") -> 7
            else -> return null
        }
        val rest = string.substring(prefix)
        var authority = rest.substring(0, rest.indexOfFirst { it == '/' || it == '?' || it == '#' }.let { if (it < 0) rest.length else it })
        authority = authority.substringAfterLast('@')
        val host = if (authority.startsWith("[")) authority.substringBefore(']').drop(1) else authority.substringBefore(':')
        return if (host.isEmpty()) null else string
    }

    private val schemelessTlds = setOf(
        "com", "org", "net", "fr", "eu", "be", "ch", "ca", "io", "dev", "app", "info", "me", "co", "ai", "uk", "de",
    )

    private fun isAsciiLetterOrDigit(code: Int) = code in 'a'.code..'z'.code || code in 'A'.code..'Z'.code || code in '0'.code..'9'.code

    /**
     * At least two dot-separated labels of 1 to 63 `[A-Za-z0-9-]` (no `-` at either end), a letters-only last
     * label, and either a `www.` start with three labels or more, or a last label from [schemelessTlds].
     */
    internal fun isSchemelessHost(host: String): Boolean {
        val labels = host.split('.')
        if (labels.size < 2) return false
        for (label in labels) {
            if (label.isEmpty() || label.length > 63 || label.startsWith("-") || label.endsWith("-")) return false
            if (!label.all { isAsciiLetterOrDigit(it.code) || it == '-' }) return false
        }
        val tld = labels.last()
        if (!tld.all { it in 'a'..'z' || it in 'A'..'Z' }) return false
        val www = labels.size >= 3 && labels.first().equals("www", ignoreCase = true)
        return www || tld.lowercase() in schemelessTlds
    }

    private data class Style(
        val bold: Boolean = false,
        val italic: Boolean = false,
        val strikethrough: Boolean = false,
        val link: String? = null,
    )

    private enum class Delimiter { BOLD, ITALIC, STRIKETHROUGH }

    /** Works on one grapheme list of the whole body, by index ranges. */
    private class Scanner(val chars: List<String>) {
        val out = mutableListOf<Span>()
        var formatted = false

        private fun span(text: String, style: Style, code: Boolean = false) =
            Span(text, style.bold, style.italic, style.strikethrough, code, style.link)

        private fun flush(buffer: StringBuilder, style: Style) {
            if (buffer.isNotEmpty()) {
                out += span(buffer.toString(), style)
                buffer.setLength(0)
            }
        }

        private fun text(from: Int, until: Int) = chars.subList(from, until).joinToString("")

        fun parse(start: Int, end: Int, style: Style) {
            val buffer = StringBuilder()
            var index = start
            while (index < end) {
                val char = chars[index]
                if (char == "`") {
                    val close = codeClose(index, end)
                    if (close != null) {
                        flush(buffer, style)
                        out += span(text(index + 1, close), style, code = true)
                        formatted = true
                        index = close + 1
                        continue
                    }
                    if (index + 1 < end && chars[index + 1] == "`") { // `` is never an empty code span
                        buffer.append("``")
                        index += 2
                        continue
                    }
                }
                if (char == "[" && style.link == null) {
                    val found = link(index, end)
                    if (found != null) {
                        val (textEnd, close, url) = found
                        flush(buffer, style)
                        parse(index + 1, textEnd, style.copy(link = url))
                        formatted = true
                        index = close + 1
                        continue
                    }
                }
                if ((char == "h" || char == "H") && style.link == null) {
                    val found = bareUrl(index, end)
                    if (found != null) {
                        val (urlEnd, url) = found
                        flush(buffer, style)
                        out += span(text(index, urlEnd), style.copy(link = url))
                        index = urlEnd
                        continue
                    }
                }
                if (style.link == null && asciiValue(char)?.let { isAsciiLetterOrDigit(it) } == true) {
                    val found = schemelessUrl(index, end)
                    if (found != null) {
                        val (urlEnd, url) = found
                        flush(buffer, style)
                        out += span(text(index, urlEnd), style.copy(link = url))
                        index = urlEnd
                        continue
                    }
                }
                val delimiter = delimiter(index, end)
                if (delimiter != null) {
                    val (length, kind) = delimiter
                    val close = if (canOpen(index, length, end)) closing(index + length, char, length, end) else null
                    if (close != null) {
                        flush(buffer, style)
                        val inner = when (kind) {
                            Delimiter.BOLD -> style.copy(bold = true)
                            Delimiter.ITALIC -> style.copy(italic = true)
                            Delimiter.STRIKETHROUGH -> style.copy(strikethrough = true)
                        }
                        parse(index + length, close, inner)
                        formatted = true
                        index = close + length
                        continue
                    }
                }
                buffer.append(char)
                index += 1
            }
            flush(buffer, style)
        }

        /**
         * Closing backtick on the same line, with at least one character inside.
         * Like the other delimiters, a code span sits at word boundaries: French apostrophes typed as
         * backticks, as in « l`ami », stay as typed.
         */
        private fun codeClose(open: Int, end: Int): Int? {
            if (open > 0 && isWordChar(chars[open - 1])) return null
            var index = open + 1
            while (index < end) {
                val char = chars[index]
                if (isNewline(char)) return null
                if (char == "`") {
                    if (index == open + 1) return null
                    if (index + 1 >= end || !isWordChar(chars[index + 1])) return index
                }
                index += 1
            }
            return null
        }

        /** `[text](http(s)://…)` on one line: index of `]`, index of `)`, and the URL. */
        private fun link(open: Int, end: Int): Triple<Int, Int, String>? {
            var index = open + 1
            while (index < end && chars[index] != "]") {
                if (isNewline(chars[index]) || chars[index] == "[") return null
                index += 1
            }
            val textEnd = index
            if (textEnd <= open + 1 || textEnd + 1 >= end || chars[textEnd + 1] != "(") return null
            var depth = 0
            index = textEnd + 2
            while (index < end) {
                val char = chars[index]
                if (isWhitespace(char)) return null
                if (char == "(") depth += 1
                if (char == ")") {
                    if (depth == 0) break
                    depth -= 1
                }
                index += 1
            }
            if (index >= end) return null
            val url = isWebUrl(text(textEnd + 2, index)) ?: return null
            return Triple(textEnd, index, url)
        }

        /** Case-insensitive ASCII prefix match at [index]. */
        private fun matches(pattern: String, index: Int, end: Int): Boolean {
            var position = index
            for (expected in pattern) {
                if (position >= end) return false
                val ascii = asciiValue(chars[position]) ?: return false
                if (ascii != expected.code && (ascii or 0x20) != expected.code) return false
                position += 1
            }
            return true
        }

        /** A bare URL up to the next whitespace, without trailing punctuation or an unbalanced `)`. */
        private fun bareUrl(start: Int, end: Int): Pair<Int, String>? {
            if (start > 0 && isWordChar(chars[start - 1])) return null
            val prefix = when {
                matches("https://", start, end) -> 8
                matches("http://", start, end) -> 7
                else -> return null
            }
            val index = trimmedEnd(start, start + prefix, end)
            if (index <= start + prefix) return null
            val url = isWebUrl(text(start, index)) ?: return null
            return index to url
        }

        /**
         * A link without a scheme at [start] (an ASCII letter or digit): the candidate up to the next
         * whitespace, trimmed like a bare URL, whose host passes [isSchemelessHost]. Opens `https://` + the text.
         */
        private fun schemelessUrl(start: Int, end: Int): Pair<Int, String>? {
            if (start > 0) {
                val before = chars[start - 1]
                if (isWordChar(before) || before == "@" || before == "." || before == "/" || before == "-" || before == ":") return null
            }
            val index = trimmedEnd(start, start, end)
            if (index <= start) return null
            val candidate = text(start, index)
            val hostEnd = candidate.indexOfFirst { it == '/' || it == '?' || it == '#' || it == ':' }
            if (!isSchemelessHost(if (hostEnd < 0) candidate else candidate.substring(0, hostEnd))) return null
            val url = "https://$candidate"
            val host = try {
                URI(url).host
            } catch (_: URISyntaxException) {
                null
            }
            return if (host.isNullOrEmpty()) null else index to url
        }

        /**
         * End of the run of non-whitespace from [start], without trailing punctuation or an unbalanced `)`;
         * never shorter than [minimum].
         */
        private fun trimmedEnd(start: Int, minimum: Int, end: Int): Int {
            var index = minimum
            while (index < end && !isWhitespace(chars[index])) index += 1
            var opened = 0
            var closed = 0
            for (position in start until index) {
                if (chars[position] == "(") opened += 1
                if (chars[position] == ")") closed += 1
            }
            while (index > minimum) {
                val last = chars[index - 1]
                if (last.length == 1 && last[0] in ".,;:!?'\"") {
                    index -= 1
                } else if (last == ")" && closed > opened) {
                    closed -= 1
                    index -= 1
                } else {
                    break
                }
            }
            return index
        }

        private fun delimiter(index: Int, end: Int): Pair<Int, Delimiter>? {
            val char = chars[index]
            val doubled = index + 1 < end && chars[index + 1] == char
            return when (char) {
                "*" -> if (doubled) 2 to Delimiter.BOLD else 1 to Delimiter.ITALIC
                "_" -> (if (doubled) 2 else 1) to Delimiter.ITALIC
                "~" -> if (doubled) 2 to Delimiter.STRIKETHROUGH else null
                else -> null
            }
        }

        private fun canOpen(index: Int, length: Int, end: Int): Boolean {
            val after = index + length
            if (after >= end || isWhitespace(chars[after])) return false
            if (index > 0 && isWordChar(chars[index - 1])) return false
            return true
        }

        /** Index of the closing marker for a span whose content starts at [start], null if none on this line. */
        private fun closing(start: Int, marker: String, length: Int, end: Int): Int? {
            var index = start + 1 // at least one character inside
            while (index + length <= end) {
                if (isNewline(chars[index])) return null
                if (chars[index] == marker && (length == 1 || chars[index + 1] == marker) && !isWhitespace(chars[index - 1])) {
                    val after = index + length
                    val next = if (after < end) chars[after] else null
                    val atWordEnd = next?.let { !isWordChar(it) } ?: true
                    // A single `*` or `_` must not be half of a double one (`*a**`).
                    val whole = length == 2 || (next != marker && chars[index - 1] != marker)
                    if (atWordEnd && whole) return index
                }
                index += 1
            }
            return null
        }
    }
}

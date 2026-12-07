package com.riento.bije.kit.presentation

import java.text.BreakIterator
import java.text.Normalizer
import java.util.Locale

/*
 * Swift's `Character` helpers for Kotlin strings. A "character" here is a grapheme cluster
 * (what Swift's `String` iterates), held as a `String`; its properties come from its first
 * scalar, like Swift's `Character.isLetter`, `isNumber`, `isWhitespace` and `isNewline`.
 */

/** The grapheme clusters of [text], in order. */
internal fun graphemes(text: String): List<String> {
    if (text.isEmpty()) return emptyList()
    val iterator = BreakIterator.getCharacterInstance()
    iterator.setText(text)
    val out = ArrayList<String>(text.length)
    var start = iterator.first()
    var end = iterator.next()
    while (end != BreakIterator.DONE) {
        out += text.substring(start, end)
        start = end
        end = iterator.next()
    }
    return out
}

/** The first [count] grapheme clusters of [text] (Swift's `prefix` on a `String`). */
internal fun graphemePrefix(text: String, count: Int): String {
    val iterator = BreakIterator.getCharacterInstance()
    iterator.setText(text)
    var end = iterator.first()
    repeat(count) {
        val next = iterator.next()
        if (next == BreakIterator.DONE) return text
        end = next
    }
    return text.substring(0, end)
}

/** The grapheme cluster that ends at UTF-16 index [index], null at the start. */
internal fun graphemeBefore(text: String, index: Int): String? {
    if (index <= 0) return null
    val iterator = BreakIterator.getCharacterInstance()
    iterator.setText(text)
    val start = iterator.preceding(index)
    return text.substring(if (start == BreakIterator.DONE) 0 else start, index)
}

/** The grapheme cluster that starts at UTF-16 index [index], null at the end. */
internal fun graphemeAt(text: String, index: Int): String? {
    if (index >= text.length) return null
    val iterator = BreakIterator.getCharacterInstance()
    iterator.setText(text)
    val end = iterator.following(index)
    return text.substring(index, if (end == BreakIterator.DONE) text.length else end)
}

private fun String.firstScalar(): Int = if (isEmpty()) -1 else codePointAt(0)

internal fun isLetter(g: String) = g.isNotEmpty() && Character.isLetter(g.firstScalar())

/** Swift's `isNumber`: any scalar with a numeric type (digits, letter numbers, other numbers). */
internal fun isNumber(g: String): Boolean {
    if (g.isEmpty()) return false
    return when (Character.getType(g.firstScalar())) {
        Character.DECIMAL_DIGIT_NUMBER.toInt(), Character.LETTER_NUMBER.toInt(), Character.OTHER_NUMBER.toInt() -> true
        else -> false
    }
}

internal fun isWordChar(g: String) = isLetter(g) || isNumber(g)

/** Unicode `White_Space`, which includes line breaks and no-break spaces. */
internal fun isWhitespaceScalar(scalar: Int) =
    Character.isWhitespace(scalar) || Character.isSpaceChar(scalar) || scalar == 0x85

internal fun isWhitespace(g: String) = g.isNotEmpty() && isWhitespaceScalar(g.firstScalar())

/** Line separators: `\n`, `\r` (and `\r\n`), vertical tab, form feed, NEL, U+2028, U+2029. */
internal fun isNewlineScalar(scalar: Int) =
    scalar == 0x0A || scalar == 0x0B || scalar == 0x0C || scalar == 0x0D || scalar == 0x85 || scalar == 0x2028 || scalar == 0x2029

internal fun isNewline(g: String) = g.isNotEmpty() && isNewlineScalar(g.firstScalar())

/** Swift's `Character.asciiValue` ("\r\n" counts as "\n"). */
internal fun asciiValue(g: String): Int? = when {
    g == "\r\n" -> 0x0A
    g.length == 1 && g[0].code < 128 -> g[0].code
    else -> null
}

/** Every grapheme of [text] is white space (true for ""). */
internal fun allWhitespace(text: String) = graphemes(text).all(::isWhitespace)

/** Case and accent folding for French comparisons (« Léa » and « lea » fold alike). */
internal fun fold(text: String): String =
    Normalizer.normalize(text, Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "").lowercase(Locale.FRENCH)

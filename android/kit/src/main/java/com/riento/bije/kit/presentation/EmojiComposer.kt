package com.riento.bije.kit.presentation

import android.content.Context
import android.content.SharedPreferences
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * The « :nom » list of the composer (#160), Slack-style. The caret is assumed at the end of the text,
 * like [MentionComposer]. Rules: « Émojis » in the design spec; shared cases in `contract/cases/emoji.json`.
 */
object EmojiComposer {
    const val MAX_SUGGESTIONS = 8
    const val MAX_QUERY_LENGTH = 30

    /** One entry of `emoji.json`: the emoji, its Slack codes, then its French name and keywords. */
    @Serializable
    data class Entry(val e: String, val n: List<String>, val k: List<String> = emptyList())

    /** A row of the list: the emoji as in the file, and the code shown next to it (without colons). */
    data class Suggestion(val emoji: String, val code: String)

    /** The bundled list, read once, on first use. */
    val all: List<Entry> by lazy {
        val stream = EmojiComposer::class.java.classLoader?.getResourceAsStream("emoji.json")
            ?: error("emoji.json missing from the kit resources")
        Json.decodeFromString<List<Entry>>(stream.bufferedReader().use { it.readText() })
    }

    /**
     * What follows the `:` being typed: the `:` is at the start or after white space, then 1 to 30
     * characters, a letter or a digit first, then letters, digits, `_`, `+` or `-`. null: no menu.
     */
    fun query(text: String): String? {
        val colon = text.lastIndexOf(':')
        if (colon < 0) return null
        val before = graphemeBefore(text, colon)
        if (before != null && !isWhitespace(before)) return null
        val query = text.substring(colon + 1)
        val scalars = query.codePoints().toArray()
        if (scalars.isEmpty() || scalars.size > MAX_QUERY_LENGTH) return null
        if (!Character.isLetterOrDigit(scalars[0])) return null
        if (!scalars.all { Character.isLetterOrDigit(it) || it == '_'.code || it == '+'.code || it == '-'.code }) return null
        return query
    }

    /** An entry with its codes and French words already folded: folding them on each keystroke is too slow. */
    private class Folded(val entry: Entry) {
        val codes = entry.n.map(::emojiFold)
        val words = entry.k.map(::emojiFold)
    }

    private val foldedAll: List<Folded> by lazy { all.map(::Folded) }

    /** Reads and folds the list now (off the main thread), so the first « : » typed does not wait for it. */
    fun preload() {
        foldedAll.size
    }

    /** At most [MAX_SUGGESTIONS] emojis for [query], best first; [usage]: my choices, keyed by [usageKey]. */
    fun search(query: String, usage: Map<String, Int> = emptyMap()): List<Suggestion> {
        val wanted = emojiFold(query)
        if (wanted.isEmpty()) return emptyList()
        val defaults = QuickReactions.BUILT_IN.map(::usageKey).toSet()
        data class Hit(val score: Int, val uses: Int, val isDefault: Boolean, val nameLength: Int, val index: Int, val suggestion: Suggestion)
        val hits = foldedAll.mapIndexedNotNull { index, folded ->
            val entry = folded.entry
            val (score, code) = match(folded, wanted) ?: return@mapIndexedNotNull null
            val key = usageKey(entry.e)
            val nameLength = if (score == 3) entry.k.first().let { it.codePointCount(0, it.length) } else 0
            Hit(score, usage[key] ?: 0, key in defaults, nameLength, index, Suggestion(entry.e, code))
        }
        return hits.sortedWith(
            compareBy<Hit> { it.score }
                .thenByDescending { it.uses }
                .thenBy { if (it.isDefault) 0 else 1 }
                .thenBy { it.nameLength }
                .thenBy { it.index },
        ).take(MAX_SUGGESTIONS).map { it.suggestion }
    }

    /** Replaces the `:query` being typed with [emoji] and a space. */
    fun complete(text: String, emoji: String): String {
        if (query(text) == null) return text
        return text.substring(0, text.lastIndexOf(':')) + emoji + " "
    }

    /** Emojis compare without U+FE0F (usage counts, default reactions). */
    fun usageKey(emoji: String): String = emoji.replace("️", "")

    /** [fold] plus the French ligatures: « cœur » and « coeur » fold alike. */
    internal fun emojiFold(text: String): String = fold(text.replace("œ", "oe").replace("Œ", "OE").replace("æ", "ae").replace("Æ", "AE"))

    /** The best score of [entry] for the folded [wanted] (0 best, 5 worst) and the code to show; null: no match. */
    private fun match(folded: Folded, wanted: String): Pair<Int, String>? {
        val entry = folded.entry
        var best: Int? = null
        var code = entry.n.firstOrNull() ?: return null
        for ((name, foldedName) in entry.n.zip(folded.codes)) {
            val score = when {
                foldedName == wanted -> 0
                foldedName.startsWith(wanted) -> 1
                foldedName.split('_', '-').any { it.isNotEmpty() && it.startsWith(wanted) } -> 2
                else -> null
            }
            if (score != null && (best == null || score < best)) {
                best = score
                code = name
            }
        }
        if (best != null) return best to code
        val words = folded.words
        val first = entry.n.first()
        return when {
            words.firstOrNull()?.startsWith(wanted) == true -> 3 to first
            words.any { it == wanted } -> 4 to first
            words.any { keyword -> keyword.split(' ', '-', '\'', '’').any { it.isNotEmpty() && it.startsWith(wanted) } } -> 5 to first
            else -> null
        }
    }
}

/** How many times I picked each emoji in the « :nom » list, on this device only. */
interface EmojiUsageStore {
    /** Counts keyed by [EmojiComposer.usageKey]. */
    fun counts(): Map<String, Int>

    fun record(emoji: String)
}

class SharedPreferencesEmojiUsage(private val prefs: SharedPreferences) : EmojiUsageStore {
    constructor(context: Context) : this(context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE))

    override fun counts(): Map<String, Int> = prefs.all.mapNotNull { (key, value) -> (value as? Int)?.let { key to it } }.toMap()

    override fun record(emoji: String) {
        val key = EmojiComposer.usageKey(emoji)
        prefs.edit().putInt(key, prefs.getInt(key, 0) + 1).apply()
    }

    companion object {
        const val PREFS_NAME = "bije.emojiUsage"
    }
}

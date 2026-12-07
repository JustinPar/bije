package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.BotUser
import com.riento.bije.kit.store.MemberRow
import com.riento.bije.kit.session.graphemeCount
import java.text.Collator
import java.util.Locale

/**
 * `@Name` mentions, same rule as the server (`server/src/mentions.rs`): `@` at the start or after a
 * non-word character, a member's display name (case-insensitive), then the end, a non-word character
 * or a sentence-ending `.`; the longest name wins where several match at one `@`.
 */
object Mentions {
    /** Ranges of the mentions of [names] in [text], `@` included, as UTF-16 indexes ([String.substring] takes them). */
    fun ranges(text: String, names: List<String>): List<IntRange> {
        val candidates = names.filter { it.isNotEmpty() }.sortedByDescending { it.graphemeCount() }
        val result = mutableListOf<IntRange>()
        var searchFrom = 0
        while (true) {
            val at = text.indexOf('@', searchFrom)
            if (at < 0) break
            searchFrom = at + 1
            if (graphemeBefore(text, at)?.let { isWordChar(it) } == true) continue
            for (name in candidates) {
                if (!text.regionMatches(searchFrom, name, 0, name.length, ignoreCase = true)) continue
                val end = searchFrom + name.length
                if (!endsAtBoundary(text, end)) continue
                result += at until end
                searchFrom = end
                break
            }
        }
        return result
    }

    /**
     * The names that mention someone in a conversation (#261): every real name first, then the nicknames, so a real
     * name wins a tie with a nickname of the same length ([ranges] sorts stably by length).
     */
    fun names(people: Collection<MemberName>): List<String> =
        people.map { it.realName } + people.mapNotNull { name -> name.primary.takeIf { name.real != null } }

    /** Who [text] mentions, each once, in order: [people] by user id, by real name or nickname. */
    fun mentioned(text: String, people: Map<String, MemberName>): List<String> =
        ranges(text, names(people.values)).mapNotNull { range ->
            val typed = text.substring(range).drop(1)
            people.entries.firstOrNull { it.value.realName.equals(typed, ignoreCase = true) }?.key
                ?: people.entries.firstOrNull { it.value.real != null && it.value.primary.equals(typed, ignoreCase = true) }?.key
        }.distinct()

    internal fun isWordChar(character: String) = isLetter(character) || isNumber(character) || character == "_"

    private fun endsAtBoundary(text: String, end: Int): Boolean {
        val next = graphemeAt(text, end) ?: return true
        if (next == ".") return graphemeAt(text, end + 1)?.let { !isWordChar(it) } ?: true
        return !isWordChar(next)
    }
}

/**
 * The « @ » list of the composer. The caret is assumed at the end of the text, which is where one
 * types a mention.
 */
object MentionComposer {
    /** Rows the « @ » list shows before it scrolls; every matching name is listed. */
    const val VISIBLE_SUGGESTIONS = 5

    /**
     * What follows the last `@` that can start a mention (not inside a word such as an e-mail
     * address, no line break, at most 40 characters); null when no mention is being typed.
     */
    fun query(text: String): String? {
        val at = text.lastIndexOf('@')
        if (at < 0) return null
        if (graphemeBefore(text, at)?.let(Mentions::isWordChar) == true) return null
        val query = text.substring(at + 1)
        if (query.any { isNewlineScalar(it.code) } || query.graphemeCount() > 40) return null
        return query
    }

    /** Real name to nickname, for the « @ » list to search and show both (#261). */
    fun nicknames(members: List<MemberRow>): Map<String, String> =
        members.mapNotNull { row -> row.name.takeIf { it.real != null }?.let { row.displayName to it.primary } }.toMap()

    /** Who the « @ » list may offer: the members but me, never a deleted account. */
    fun candidates(members: List<MemberRow>, me: String): List<String> =
        members.filter { it.member.userId != me && it.user?.deleted != true && it.user?.isSystem != true }.map { it.displayName }

    /** The AI personas among the members (`kind == "bot"`), listed right after « ia ». */
    fun botNames(members: List<MemberRow>): List<String> =
        members.filter { row -> row.user?.let { it.isBot && !it.deleted } == true }.map { it.displayName }

    /**
     * Names that start with [query], or have a later word that does (case and accents ignored), sorted:
     * « ia » first whenever it matches, then the other AI personas ([botNames]), then people;
     * every match (the list scrolls past [VISIBLE_SUGGESTIONS] rows). A member's nickname ([nicknames], by real name)
     * matches too and orders the row; the row still writes the real name.
     */
    fun suggestions(
        query: String,
        names: List<String>,
        botNames: List<String> = emptyList(),
        nicknames: Map<String, String> = emptyMap(),
    ): List<String> {
        val wanted = fold(query)
        val bot = fold(BotUser.DISPLAY_NAME)
        val bots = botNames.map { fold(it) }.toSet()
        fun rank(name: String): Int {
            val folded = fold(name)
            return if (folded == bot) 0 else if (folded in bots) 1 else 2
        }
        val collator = Collator.getInstance(Locale.FRENCH)
        fun matches(name: String): Boolean {
            val folded = fold(name)
            return folded.startsWith(wanted) || folded.split(" ").any { it.isNotEmpty() && it.startsWith(wanted) }
        }
        return names
            .filter { name -> wanted.isEmpty() || matches(name) || nicknames[name]?.let(::matches) == true }
            .sortedWith { lhs, rhs ->
                val byRank = rank(lhs).compareTo(rank(rhs))
                if (byRank != 0) byRank else collator.compare(nicknames[lhs] ?: lhs, nicknames[rhs] ?: rhs)
            }
    }

    /** What the « @ » list shows: [rows] first, then [folded] under one « IA (n) » row the user unfolds. */
    data class Menu(val rows: List<String>, val folded: List<String>)

    /**
     * With no letter typed: people first, the AI personas folded under one row (« ia » first among them).
     * With a letter: every match flat, in [suggestions] order, nothing folded.
     */
    fun menu(query: String, names: List<String>, botNames: List<String> = emptyList(), nicknames: Map<String, String> = emptyMap()): Menu {
        val all = suggestions(query, names, botNames, nicknames)
        if (query.isNotEmpty()) return Menu(all, emptyList())
        val bots = (listOf(BotUser.DISPLAY_NAME) + botNames).map { fold(it) }.toSet()
        return Menu(all.filter { fold(it) !in bots }, all.filter { fold(it) in bots })
    }

    /** Replaces the mention being typed with `@<name> `. */
    fun complete(text: String, name: String): String {
        if (query(text) == null) return text
        val at = text.lastIndexOf('@')
        return text.substring(0, at) + "@" + name + " "
    }
}

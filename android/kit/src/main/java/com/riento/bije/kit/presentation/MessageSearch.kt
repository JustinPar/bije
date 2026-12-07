package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.MessageDto
import java.text.Normalizer
import java.util.Locale

/**
 * Message search (#31, spec docs/superpowers/specs/2026-11-05-message-search-design.md): the rule the server searches
 * with (each character folded on its own, every word found), what a result row shows (an excerpt, the words found in
 * bold, the kind's pictogram) and the texts. Shared cases: `contract/cases/message_search.json`.
 */
object MessageSearch {
    /** The query, once trimmed, holds 2 to 100 characters: under 2 the server is not asked. */
    const val MIN_LENGTH = 2
    const val MAX_LENGTH = 100
    const val MAX_TERMS = 10
    const val PAGE_SIZE = 30
    /** The pause in typing before a search (the server allows 60 a minute). */
    const val DEBOUNCE_MS = 300L

    /** The app's: lost after a 404 of `GET /search/messages`, no search asks the server again until the app restarts. */
    val SERVER = ServerFeature()

    /** An excerpt is cut when its first word found starts past this character… */
    private const val CUT_AFTER = 30
    /** …at the word holding the character this many before it. */
    private const val CUT_LEAD = 20

    // Texts

    /** The third section of the conversation list's search. */
    const val SECTION = "Messages"
    const val SEARCHING = "Recherche dans les messages…"
    const val NO_MESSAGES = "Aucun message"
    const val NO_MESSAGES_HERE = "Aucun message trouvé"
    const val FAILED = "Impossible de chercher dans les messages."
    const val RATE_LIMITED = "Trop de recherches, réessaie dans un instant."
    const val UNAVAILABLE = "La recherche n'est pas disponible sur ce serveur."
    const val RETRY = "Réessayer"
    /** The magnifier of a conversation's header (TalkBack), and the field it opens. */
    const val SEARCH_IN_CONVERSATION = "Rechercher dans la conversation"
    const val CLOSE = "Fermer"
    const val OLDER = "Plus ancien"
    const val NEWER = "Plus récent"
    const val RESULTS = "Résultats"
    const val ME = "Toi"
    /** An author the app does not know. */
    const val SOMEONE = "Quelqu'un"
    /** While older history loads up to a message (a result, a quote, a notification). */
    const val LOADING_MESSAGE = "Chargement du message…"
    /** Not found within the pages the app loads, or the loading failed. */
    const val TOO_OLD = "Ce message est trop ancien pour être affiché."

    /** A message found, with its author's name as its conversation shows it (nickname included, #261). */
    data class Hit(val message: MessageDto, val authorName: String, val isMine: Boolean) {
        /** « Toi » for mine. */
        val author: String get() = if (isMine) ME else authorName
    }

    /** One page of results, newest first; [nextBefore]: the `before` of the next page, null at the end. */
    data class Page(val hits: List<Hit>, val nextBefore: String?)

    /** The line of a result: [highlights] are the words found, as ranges of [text]. */
    data class Excerpt(val text: String, val highlights: List<IntRange>)

    /**
     * The text sent as `q`: trimmed, at most [MAX_LENGTH] characters (code points, as the server counts); null under
     * [MIN_LENGTH], when the server is not asked.
     */
    fun query(text: String): String? {
        val trimmed = text.trim()
        val points = trimmed.codePoints().limit(MAX_LENGTH.toLong()).toArray()
        val query = String(points, 0, points.size).trim()
        return query.takeIf { it.codePointCount(0, it.length) >= MIN_LENGTH }
    }

    /**
     * Case, accents, typographic apostrophes and « œ æ ß » ignored, each character folded on its own: lowercase,
     * decomposed (NFD), marks U+0300 to U+036F dropped, ’ ‘ ʼ made ', then œ → oe, æ → ae, ß → ss.
     */
    fun fold(text: String): String = folding(text).text

    /** The words of [query]: split on white space, repeats dropped (before folding), the first [MAX_TERMS] kept. */
    fun terms(query: String): List<String> {
        val terms = ArrayList<String>()
        for (word in words(query)) {
            if (terms.size == MAX_TERMS) break
            if (word !in terms) terms += word
        }
        return terms
    }

    /** [text] holds every word of [query], anywhere, in any order (folded). */
    fun matches(text: String, query: String): Boolean {
        val folded = fold(text)
        return terms(query).all { folded.contains(fold(it)) }
    }

    /**
     * The words of [query] in [text], scanning from the left: at each position the longest word found there, then
     * on after it (no overlap). Each range covers whole characters of [text] (« sœ » for « so ») and the combining
     * marks after its last one.
     */
    fun highlights(text: String, query: String): List<IntRange> {
        val wanted = terms(query).map(::fold).filter { it.isNotEmpty() }
        if (wanted.isEmpty()) return emptyList()
        val folded = folding(text)
        val f = folded.text
        val found = ArrayList<IntRange>()
        var i = 0
        while (i < f.length) {
            val best = wanted.filter { f.startsWith(it, i) }.maxByOrNull { it.length }
            if (best == null) {
                i++
                continue
            }
            val start = folded.starts[i]
            var end = folded.ends[i + best.length - 1]
            while (end < text.length) {
                val scalar = text.codePointAt(end)
                if (!isMark(scalar)) break
                end += Character.charCount(scalar)
            }
            found += start until end
            i += best.length
            while (i < f.length && folded.starts[i] < end) i++
        }
        return found
    }

    /**
     * The line shown for a result: the first of [body], [transcript], [fileName] that is not empty and holds a word
     * (folded), else the first that is not empty; white space runs made one space, then trimmed. A first word found
     * past character 30 cuts the start at the word holding the character 20 before it, behind « … ».
     */
    fun excerpt(query: String, body: String, transcript: String? = null, fileName: String? = null): Excerpt {
        val candidates = listOfNotNull(body, transcript, fileName).filter { it.isNotEmpty() }
        val wanted = terms(query).map(::fold).filter { it.isNotEmpty() }
        val source = candidates.firstOrNull { candidate -> fold(candidate).let { f -> wanted.any { f.contains(it) } } }
            ?: candidates.firstOrNull().orEmpty()
        var text = collapsed(source)
        val first = highlights(text, query).firstOrNull()
        if (first != null && first.first > CUT_AFTER) {
            val cut = text.lastIndexOf(' ', first.first - CUT_LEAD) + 1
            if (cut > 0) text = "…" + text.substring(cut)
        }
        return Excerpt(text, highlights(text, query))
    }

    /** A result's excerpt: its text (a caption, a poll's or a Bijou's fallback text), its transcript, its file's name. */
    fun excerpt(message: MessageDto, query: String): Excerpt =
        excerpt(query, message.body, message.voice?.transcript, message.file?.name)

    /**
     * Before the excerpt, as the conversation list's preview marks a message: 📷, 🎤, 📎, 🎬 (a video), 📊 (a poll), 💎 (a Bijou's
     * card); none for a text, nor when [excerpt] already starts with it (a poll's fallback text « 📊 Sondage : … »).
     */
    fun pictogram(message: MessageDto, excerpt: String): String? {
        val sign = when (message.kind) {
            "image" -> "📷"
            "voice" -> "🎤"
            "file" -> "📎"
            "video" -> "🎬"
            "poll" -> "📊"
            "bijou" -> "💎"
            else -> return null
        }
        return sign.takeUnless { excerpt.startsWith(it) }
    }

    /** Before the excerpt in the conversation list's « Messages »: « Toi : » for mine, « Léa : » in a group, else nothing. */
    fun listPrefix(hit: Hit, isGroup: Boolean): String? = when {
        hit.isMine -> "$ME : "
        isGroup -> "${hit.authorName} : "
        else -> null
    }

    /** The navigation bar in a conversation: « 3 sur 12 », « 3 sur 12+ » while pages remain ([index] from 0). */
    fun position(index: Int, count: Int, more: Boolean): String = "${index + 1} sur $count" + if (more) "+" else ""

    /**
     * The author line of a result from one of the conversation's Bijoux (spec 2026-11-20-conversation-bijoux-design.md):
     * « 💎 Pique-nique · Toi », [discussion] being the title of the Bijou's discussion.
     */
    fun bijouAuthor(discussion: String, author: String): String = "💎 $discussion · $author"

    /**
     * A row of the search in a conversation: [index] is the result's place in the results; [discussion] is the title
     * of the Bijou discussion it comes from, null for a result of the conversation open.
     */
    data class Row(val index: Int, val hit: Hit, val discussion: String?) {
        /** « Toi », « Léa », or « 💎 Pique-nique · Toi » for a result from a Bijou. */
        val author: String get() = discussion?.let { bijouAuthor(it, hit.author) } ?: hit.author
    }

    /**
     * The rows of the search in [conversationId] (`include_bijoux=true`): its own results, and those of its Bijoux'
     * discussions whose title the app knows ([titles], by conversation); a result of a discussion the app does not
     * know (yet) is left out, as in the list's search. Same order as [hits].
     */
    fun rows(hits: List<Hit>, conversationId: String, titles: Map<String, String>): List<Row> =
        hits.mapIndexedNotNull { index, hit ->
            val from = hit.message.conversationId
            if (from == conversationId) Row(index, hit, null) else titles[from]?.let { Row(index, hit, it) }
        }

    /** A folded text, with each of its UTF-16 units' character in the original: [starts] and [ends] (exclusive). */
    private class Folded(val text: String, val starts: IntArray, val ends: IntArray)

    private fun folding(text: String): Folded {
        val out = StringBuilder(text.length)
        var starts = IntArray(text.length + 4)
        var ends = IntArray(text.length + 4)
        var i = 0
        while (i < text.length) {
            val scalar = text.codePointAt(i)
            val next = i + Character.charCount(scalar)
            val from = out.length
            appendFolded(out, scalar)
            if (out.length > starts.size) {
                starts = starts.copyOf(maxOf(out.length, starts.size * 2))
                ends = ends.copyOf(starts.size)
            }
            for (k in from until out.length) {
                starts[k] = i
                ends[k] = next
            }
            i = next
        }
        return Folded(out.toString(), starts, ends)
    }

    /** One character (a code point, so an emoji's surrogate pair stays whole), folded on its own. */
    private fun appendFolded(out: StringBuilder, scalar: Int) {
        if (scalar < 0x80) {
            out.append(if (scalar in 0x41..0x5A) (scalar + 0x20).toChar() else scalar.toChar())
            return
        }
        val decomposed = Normalizer.normalize(String(Character.toChars(scalar)).lowercase(Locale.ROOT), Normalizer.Form.NFD)
        var i = 0
        while (i < decomposed.length) {
            val c = decomposed.codePointAt(i)
            i += Character.charCount(c)
            when (c) {
                in 0x300..0x36F -> Unit
                0x2019, 0x2018, 0x2BC -> out.append('\'')
                0x153 -> out.append("oe")
                0xE6 -> out.append("ae")
                0xDF -> out.append("ss")
                else -> out.appendCodePoint(c)
            }
        }
    }

    /** A combining mark (any of the `M` categories): it stays with the letter before it. */
    private fun isMark(scalar: Int): Boolean {
        val type = Character.getType(scalar)
        return type == Character.NON_SPACING_MARK.toInt() || type == Character.COMBINING_SPACING_MARK.toInt() ||
            type == Character.ENCLOSING_MARK.toInt()
    }

    /** The parts of [text] between white space. */
    private fun words(text: String): List<String> {
        val words = ArrayList<String>()
        var start = -1
        for (i in text.indices) {
            if (text[i].isWhitespace()) {
                if (start >= 0) words += text.substring(start, i)
                start = -1
            } else if (start < 0) {
                start = i
            }
        }
        if (start >= 0) words += text.substring(start)
        return words
    }

    /** White space runs made one space, none at either end. */
    private fun collapsed(text: String): String = words(text).joinToString(" ")
}

/**
 * Whether the server offers a feature (the search of messages, « Demander à l'IA »): lost after its 404, for the rest
 * of the process, so that an older server is not asked again at each key. The app holds one per feature
 * ([MessageSearch.SERVER], [AskAi.SERVER]); a fresh one knows nothing yet (tests).
 */
class ServerFeature {
    @Volatile
    var available: Boolean = true
        private set

    fun lost() {
        available = false
    }
}

/**
 * One query's results as they load (#31), newest first, page after page: each page goes on from the previous one's
 * `next_before`, none is the end. In a conversation, the result shown is an index of [hits] (↑ older, ↓ newer).
 */
data class MessageSearchResults(
    /** The query asked ([MessageSearch.query]); "" while there is none. */
    val query: String = "",
    val hits: List<MessageSearch.Hit> = emptyList(),
    val phase: Phase = Phase.IDLE,
    /** The `before` of the next page; null: the end. */
    val nextBefore: String? = null,
    val loadingMore: Boolean = false,
    /** A next page failed: its text, until « Réessayer ». */
    val moreError: String? = null,
) {
    enum class Phase {
        /** Under 2 characters: no search. */
        IDLE,
        /** The first page is awaited (the pause in typing included). */
        LOADING,
        RESULTS,
        EMPTY,
        FAILED,
        /** 429: too many searches. */
        RATE_LIMITED,
        /** 404: a server older than the search. */
        UNAVAILABLE,
    }

    val hasMore: Boolean get() = nextBefore != null

    /** Near the end of the list: ask for the next page, unless one is on its way, the end was reached, or it failed. */
    val canLoadMore: Boolean get() = phase == Phase.RESULTS && hasMore && !loadingMore && moreError == null

    /**
     * What stands instead of the rows, null with rows (or no query). The conversation list hides its section on a
     * server older than the search; a conversation says so.
     */
    fun status(inConversation: Boolean): String? = when (phase) {
        Phase.LOADING -> MessageSearch.SEARCHING
        Phase.EMPTY -> if (inConversation) MessageSearch.NO_MESSAGES_HERE else MessageSearch.NO_MESSAGES
        Phase.FAILED -> MessageSearch.FAILED
        Phase.RATE_LIMITED -> MessageSearch.RATE_LIMITED
        Phase.UNAVAILABLE -> if (inConversation) MessageSearch.UNAVAILABLE else null
        Phase.IDLE, Phase.RESULTS -> null
    }

    /** « Réessayer » under the status. */
    val offersRetry: Boolean get() = phase == Phase.FAILED || phase == Phase.RATE_LIMITED

    /** The conversation list's « Messages »: absent without a query and on a server older than the search. */
    val showsSection: Boolean get() = phase != Phase.IDLE && phase != Phase.UNAVAILABLE

    /** Finished without a message to show: « Aucun résultat pour « … » » may stand alone (#46). */
    val foundNothing: Boolean get() = phase == Phase.IDLE || phase == Phase.EMPTY || phase == Phase.UNAVAILABLE

    /** A page arrived: the first one replaces, the next ones append (a message already listed stays once). */
    fun appending(page: MessageSearch.Page): MessageSearchResults {
        val known = hits.mapTo(HashSet()) { it.message.id }
        val all = hits + page.hits.filter { known.add(it.message.id) }
        return copy(
            hits = all, phase = if (all.isEmpty()) Phase.EMPTY else Phase.RESULTS, nextBefore = page.nextBefore,
            loadingMore = false, moreError = null,
        )
    }

    /** The first page failed ([phase]: [Phase.FAILED], [Phase.RATE_LIMITED] or [Phase.UNAVAILABLE]). */
    fun failed(phase: Phase) = copy(hits = emptyList(), phase = phase, nextBefore = null, loadingMore = false, moreError = null)

    /** A next page failed: the rows stay, with [text] and « Réessayer » after them. */
    fun moreFailed(text: String) = copy(loadingMore = false, moreError = text)

    /** « 3 sur 12 », « 3 sur 12+ » for the result at [index]. */
    fun position(index: Int): String = MessageSearch.position(index, hits.size, hasMore)

    /** ↑ « Plus ancien »: a result after [index], loaded or on a next page. */
    fun hasOlder(index: Int): Boolean = index + 1 < hits.size || hasMore

    /** ↓ « Plus récent »: a result before [index]. */
    fun hasNewer(index: Int): Boolean = index > 0 && hits.isNotEmpty()

    // In a conversation searched with its Bijoux (spec 2026-11-20-conversation-bijoux-design.md): « 3 sur 12 », ↑ and
    // ↓ count and reach only the results of [conversationId], skipping those of its Bijoux' discussions. [index] stays
    // an index of [hits].

    /** « 3 sur 12 », « 3 sur 12+ »: the results of [conversationId] alone. */
    fun position(index: Int, conversationId: String): String {
        var before = 0
        var count = 0
        hits.forEachIndexed { i, hit ->
            if (hit.message.conversationId == conversationId) {
                if (i < index) before++
                count++
            }
        }
        return MessageSearch.position(before, count, hasMore)
    }

    /** The next result of [conversationId] after [index] among those loaded; null: none yet (maybe on a next page). */
    fun olderIndex(index: Int, conversationId: String): Int? =
        (index + 1 until hits.size).firstOrNull { hits[it].message.conversationId == conversationId }

    /** The previous result of [conversationId] before [index]; null: none. */
    fun newerIndex(index: Int, conversationId: String): Int? =
        (minOf(index, hits.size) - 1 downTo 0).firstOrNull { hits[it].message.conversationId == conversationId }

    /** ↑ « Plus ancien »: a result of [conversationId] after [index], loaded, or maybe on a next page. */
    fun hasOlder(index: Int, conversationId: String): Boolean = olderIndex(index, conversationId) != null || hasMore

    /** ↓ « Plus récent »: a result of [conversationId] before [index]. */
    fun hasNewer(index: Int, conversationId: String): Boolean = newerIndex(index, conversationId) != null
}

package com.riento.bije.kit.presentation

/**
 * « Demander à l'IA » in the search (spec docs/superpowers/specs/2026-11-06-ask-ai-search-design.md): a question in
 * plain words, answered for me alone from my own messages, with the messages it rests on. The row, then the card in its
 * place, and their texts.
 */
object AskAi {
    /** The question, once trimmed, holds 2 to 300 characters (code points, as the server counts). */
    const val MIN_LENGTH = 2
    const val MAX_LENGTH = 300

    // Texts

    /** The row, behind ✨ (`Icons.Filled.AutoAwesome`). */
    const val TITLE = "Demander à l'IA"
    const val THINKING = "L'IA cherche dans tes messages…"
    const val SOURCES = "Sources"
    const val NOTICE = "Réponse privée, d'après tes messages : l'IA peut se tromper."
    const val RETRY = "Réessayer"

    /** What went wrong, in the card; « Réessayer » unless [retry] is false (too many questions, an older server). */
    enum class Failure(val text: String, val retry: Boolean) {
        /** 503 `ai_unavailable`. */
        UNAVAILABLE("L'IA est indisponible pour le moment.", true),
        /** 504 `ai_timeout`, or no answer within the client's wait. */
        TIMEOUT("L'IA met trop de temps, réessaie plus tard.", true),
        /** 429 `rate_limited`: 20 questions an hour. */
        RATE_LIMITED("Trop de questions à l'IA, réessaie plus tard.", false),
        /** 404: a server older than « Demander à l'IA »; the row then stays hidden until the app restarts. */
        NOT_ON_SERVER("L'IA n'est pas disponible sur ce serveur.", false),
        /** Anything else, the network included. */
        FAILED("Impossible de joindre l'IA.", true),
    }

    /** The AI's answer, its sources as rows of the search (3 at most, author names resolved), and the searches it made. */
    data class Answer(val text: String, val sources: List<MessageSearch.Hit>, val queries: List<String>)

    /** The app's: lost after a 404 of `POST /search/ask`, no row offers it again until the app restarts. */
    val SERVER = ServerFeature()

    /** The question sent for the search field's [text]: trimmed, at most 300 characters; null under 2 (no row). */
    fun question(text: String): String? {
        val points = text.trim().codePoints().limit(MAX_LENGTH.toLong()).toArray()
        val question = String(points, 0, points.size).trim()
        return question.takeIf { it.codePointCount(0, it.length) >= MIN_LENGTH }
    }

    /** Under the row's title: the question in quotes. */
    fun quoted(question: String): String = "« $question »"

    /** At the card's foot: « Cherché : anniv · anniversaire Léa »; null without a search. */
    fun searched(queries: List<String>): String? =
        queries.filter { it.isNotBlank() }.takeIf { it.isNotEmpty() }?.joinToString(" · ", prefix = "Cherché : ")
}

/**
 * The row « Demander à l'IA » for the search field's question, then the card that takes its place once touched. A new
 * question brings the row back (an answer awaited for the old one is ignored); no question forgets the card.
 */
data class AskAiState(
    /** The field's question ([AskAi.question]); null: none, no row. */
    val question: String? = null,
    val phase: Phase = Phase.ROW,
    val answer: AskAi.Answer? = null,
    val failure: AskAi.Failure? = null,
    /** The server answers « Demander à l'IA » (see [AskAi.SERVER]). */
    val available: Boolean = true,
    /** Where a 404 is learnt for the process ([AskAi.SERVER] in the app): read when shown, a 404 met elsewhere hides the row too. */
    val server: ServerFeature? = null,
) {
    enum class Phase {
        /** « ✨ Demander à l'IA » and the question: not asked yet. */
        ROW,
        /** « L'IA cherche dans tes messages… ». */
        ASKING,
        ANSWERED,
        FAILED,
    }

    /**
     * The row or the card stands at the top of the results: a question of 2 characters or more, a server with the
     * search of messages ([messageSearch] is not its 404) and with « Demander à l'IA » (a card that learnt otherwise
     * still says so).
     */
    fun shows(messageSearch: MessageSearchResults.Phase): Boolean =
        question != null && messageSearch != MessageSearchResults.Phase.UNAVAILABLE && (serverAnswers || phase != Phase.ROW)

    /** [available], and no 404 learnt since by [server]. */
    val serverAnswers: Boolean get() = available && server?.available != false

    /** « Réessayer » under the failure's text. */
    val offersRetry: Boolean get() = phase == Phase.FAILED && failure?.retry == true

    /** « Cherché : … » under an answer. */
    val searched: String? get() = answer?.let { AskAi.searched(it.queries) }

    /** The question touched (or « Réessayer »): the card waits for the answer. */
    fun asking() = copy(phase = Phase.ASKING, answer = null, failure = null)

    fun answered(answer: AskAi.Answer) = copy(phase = Phase.ANSWERED, answer = answer, failure = null)

    /** [failure]; after a 404 the server is known to lack the feature. */
    fun failed(failure: AskAi.Failure) =
        copy(phase = Phase.FAILED, answer = null, failure = failure, available = available && failure != AskAi.Failure.NOT_ON_SERVER)
}

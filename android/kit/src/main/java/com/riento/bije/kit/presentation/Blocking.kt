package com.riento.bije.kit.presentation

import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRow
import com.riento.bije.kit.store.MySettings
import com.riento.bije.kit.store.UserRecord

/**
 * Reporting a message and blocking a person (#3, `docs/superpowers/specs/2026-12-26-report-block-design.md`): who can be
 * blocked, what can be reported, and what a block hides on this side (the server hides nothing in groups).
 */
object Blocking {
    const val REPORT = "Signaler"
    const val REPORT_TITLE = "Signaler ce message"
    const val REPORT_INTRO = "Le message est transmis à l'exploitant du serveur, qui l'examine sous 24 h."
    const val REASON_LABEL = "Raison (facultatif)"
    const val REPORTED = "Merci, le message a été signalé."
    const val HIDDEN_MESSAGE = "Message d'une personne bloquée"
    const val CANNOT_WRITE = "Tu ne peux pas écrire dans cette conversation."
    const val UNBLOCK = "Débloquer"
    const val BLOCKED_PEOPLE = "Personnes bloquées"
    const val NOBODY_BLOCKED = "Tu n'as bloqué personne."
    const val BLOCKED_PEOPLE_HELP =
        "Une personne bloquée ne peut plus t'écrire en privé ni t'ajouter à un groupe, et ses messages de groupe sont masqués. " +
            "Elle n'est pas prévenue."

    /** « Personnes bloquées »: someone this device never heard of (never « Compte supprimé »). */
    const val UNKNOWN_PERSON = "Personne inconnue"
    const val BLOCK = "Bloquer"
    const val CANCEL = "Annuler"

    /** The confirmation before blocking from a message's menu or the info (its text is [BLOCKED_PEOPLE_HELP]). */
    fun confirmTitle(name: String) = "Bloquer $name ?"

    /** A server older than blocks and reports (404 on their routes). */
    const val UNAVAILABLE = "Ton serveur ne propose pas encore le signalement ni le blocage."
    const val REASON_LIMIT = 500

    fun blockAction(name: String) = "Bloquer $name"
    fun alsoBlock(name: String) = "Bloquer aussi $name"
    fun blockedByMe(name: String) = "Tu as bloqué $name."

    /** A person's account that is not mine: never the AI, its personas, `bije_app`, nor a deleted account. */
    fun canBlock(user: UserRecord?, me: String): Boolean =
        user != null && user.id != me && user.kind == "human" && !user.deleted

    /** « Signaler »: any acknowledged message of someone else, the AI's too, but the system lines and deleted messages. */
    fun canReport(row: MessageRow): Boolean =
        !row.isMine && row.message.kind != "system" && row.message.seq != null &&
            row.message.status == DeliveryStatus.SENT && !row.message.isDeleted

    /** The reason as sent: at most [REASON_LIMIT] characters (the request trims it and sends null for a blank one). */
    fun reason(text: String): String = text.take(REASON_LIMIT)

    /** In a group, a message of someone I blocked shows as one grey line, until tapped ([revealed]: the row ids shown). */
    fun hidesMessage(row: MessageRow, isGroup: Boolean, blocked: Set<String>, revealed: Set<String>): Boolean =
        isGroup && !row.isMine && row.message.kind != "system" && row.message.authorId in blocked && row.id !in revealed

    /** The reactions without those of the people I blocked (an emoji only they used goes). */
    fun reactions(summaries: List<ReactionSummary>, blocked: Set<String>): List<ReactionSummary> {
        if (blocked.isEmpty()) return summaries
        return summaries.mapNotNull { summary ->
            val kept = summary.reactors.filter { it.userId !in blocked }
            when {
                kept.size == summary.reactors.size -> summary
                kept.isEmpty() -> null
                else -> summary.copy(reactors = kept)
            }
        }
    }

    /** [row] with [reactions] applied; the same row when nothing changes. */
    fun row(row: MessageRow, blocked: Set<String>): MessageRow {
        if (blocked.isEmpty() || row.reactions.isEmpty()) return row
        val kept = reactions(row.reactions, blocked)
        return if (kept == row.reactions) row else row.copy(reactions = kept)
    }

    /** A list of people (new conversation, add a member, mentions) without those I blocked. */
    fun <T> people(items: List<T>, blocked: Set<String>, id: (T) -> String): List<T> =
        if (blocked.isEmpty()) items else items.filter { id(it) !in blocked }

    sealed class ComposerState {
        data object Open : ComposerState()

        /** A direct conversation with someone I blocked: the composer gives way to this line and « Débloquer ». */
        data class BlockedByMe(val userId: String, val name: String) : ComposerState() {
            val text: String get() = blockedByMe(name)
        }

        /**
         * A send or a reaction was refused with `blocked` while I blocked nobody here: [CANNOT_WRITE] above a composer
         * that stays usable.
         */
        data object CannotWrite : ComposerState()
    }

    /**
     * [other]: the other person of a direct conversation. [refusedUnder]: my blocked list when the server last refused
     * a send or a reaction here with `blocked` (null: none since the last successful send); the notice goes once my
     * list changed. The bar of a person I blocked wins: it says enough.
     */
    fun composer(isDirect: Boolean, other: UserRecord?, blocked: Set<String>, refusedUnder: Set<String>? = null): ComposerState = when {
        isDirect && other != null && other.id in blocked -> ComposerState.BlockedByMe(other.id, other.displayName)
        refusedUnder != null && refusedUnder == blocked -> ComposerState.CannotWrite
        else -> ComposerState.Open
    }

    /** Quick reactions (the menu's row, a double tap) are offered unless the composer is a person I blocked's bar. */
    fun offersQuickReactions(state: ComposerState): Boolean = state !is ComposerState.BlockedByMe

    /** The name of each blocked id in « Personnes bloquées »: [UNKNOWN_PERSON] when this device does not know it. */
    fun blockedName(user: UserRecord?): String = user?.displayName ?: UNKNOWN_PERSON

    /** Signaler and Bloquer are offered only once my settings come from a server that knows blocks. */
    fun isAvailable(settings: MySettings): Boolean = settings.supported && settings.values.supportsBlocks

    const val CANNOT_ADD = "Tu ne peux pas ajouter cette personne."

    /** Adding a member refused with `blocked`: they blocked me. */
    fun addRefusal(error: Throwable): String? = if (error is ApiError && error.code == "blocked") CANNOT_ADD else null

    /** A send or a reaction refused with `blocked` while I blocked nobody there: never says who blocked whom. */
    fun refusal(error: Throwable): String? = if (error is ApiError && error.code == "blocked") CANNOT_WRITE else null
}

/** The terms of use (#3): accepted once per account, on any device. */
object Terms {
    const val TITLE = "Conditions d'utilisation"
    const val CHECKBOX = "J'accepte les conditions d'utilisation"
    const val READ = "Lire les conditions d'utilisation"

    /** The blocking sheet: a welcome, three rules (title and one line each), the link and the button. */
    const val WELCOME = "Bienvenue sur Bije"
    const val INTRO = "Avant de commencer, trois règles pour que chacun s'y sente bien."
    const val ACCEPT = "J'accepte et je continue"

    data class Rule(val title: String, val detail: String)

    /** In order: respect (people icon), nothing illegal (forbidden icon), report and block (flag icon). */
    val RULES = listOf(
        Rule("Respecte les autres", "Pas de haine, de harcèlement ni de menaces."),
        Rule("Rien d'illégal ni de choquant", "Aucun contenu sexuel non consenti, violent ou illégal."),
        Rule("Signale, bloque", "Un message signalé est examiné sous 24 h, et son auteur peut être exclu."),
    )

    /** The blocking sheet: only once the server said so (an older server knows no terms, and they are then accepted). */
    fun mustAccept(settings: MySettings): Boolean = settings.supported && !settings.values.termsAccepted
}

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
    const val REPORT_TITLE = "Signaler le message"
    const val REASON_LABEL = "Raison (facultatif)"
    const val REPORTED = "Merci, le message a été signalé."
    const val HIDDEN_MESSAGE = "Message d'une personne bloquée"
    const val CANNOT_WRITE = "Tu ne peux pas écrire dans cette conversation."
    const val UNBLOCK = "Débloquer"
    const val BLOCKED_PEOPLE = "Personnes bloquées"
    const val NOBODY_BLOCKED = "Tu n'as bloqué personne."
    const val REASON_LIMIT = 500

    fun blockAction(name: String) = "Bloquer $name"
    fun alsoBlock(name: String) = "Bloquer aussi $name"
    fun blockedByMe(name: String) = "Tu as bloqué $name."

    /** A send refused in a direct conversation with someone I blocked. */
    fun blockedByMeRefusal(name: String) = "Tu as bloqué $name. Débloque-le pour lui écrire."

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
    }

    /** [other]: the other person of a direct conversation. */
    fun composer(isDirect: Boolean, other: UserRecord?, blocked: Set<String>): ComposerState =
        if (isDirect && other != null && other.id in blocked) ComposerState.BlockedByMe(other.id, other.displayName) else ComposerState.Open

    const val CANNOT_ADD = "Tu ne peux pas ajouter cette personne."

    /** Adding a member refused with `blocked`: they blocked me. */
    fun addRefusal(error: Throwable): String? = if (error is ApiError && error.code == "blocked") CANNOT_ADD else null

    /** A new group without the people who blocked me (`skipped_member_ids`), never saying why. */
    fun skippedMembers(names: List<String>): String =
        if (names.size == 1) "${names[0]} n'a pas pu être ajouté au groupe." else "${names.joinToString(", ")} n'ont pas pu être ajoutés au groupe."

    /** A send or a reaction refused with `blocked` while I blocked nobody there: never says who blocked whom. */
    fun refusal(error: Throwable): String? = if (error is ApiError && error.code == "blocked") CANNOT_WRITE else null
}

/** The terms of use (#3): accepted once per account, on any device. */
object Terms {
    const val TITLE = "Conditions d'utilisation"
    const val ACCEPT = "J'accepte"
    const val CHECKBOX = "J'accepte les conditions d'utilisation"
    const val READ = "Lire les conditions"
    const val SUMMARY =
        "Pour utiliser Bije, tu acceptes les conditions d'utilisation. Aucun contenu inacceptable n'est toléré : " +
            "haine, harcèlement, menaces, contenus sexuels non consentis ou impliquant des mineurs, contenus illégaux, spam. " +
            "Un message signalé est examiné sous 24 h, retiré s'il enfreint les règles, et son auteur peut être exclu. " +
            "Tu peux signaler un message et bloquer une personne depuis le menu d'un message."

    /** The blocking sheet: only once the server said so (an older server knows no terms, and they are then accepted). */
    fun mustAccept(settings: MySettings): Boolean = settings.supported && !settings.values.termsAccepted
}

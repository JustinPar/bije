package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.ConversationListItem

/**
 * The conversations offered straight in the system's share sheet, beside the apps (« Famille », « Léa »), and the one
 * the sheet « Envoyer à… » opens on (spec `2026-10-16-share-to-bije-design.md`, « Conversations dans la feuille du
 * système »). Shared cases: `contract/cases/share.json`.
 */
object ShareSuggestions {
    /** Published to the system, which picks and orders those it shows. */
    const val MAX_OFFERED = 8

    data class Opening(val selected: String?, val conversations: List<ConversationListItem>)

    /**
     * The sheet as it opens on [suggested]: that conversation chosen and first in the list. Unknown (left since, a
     * removed account's) or null (Bije itself was picked): nothing chosen, the list as usual.
     */
    fun opening(conversations: List<ConversationListItem>, suggested: String?): Opening {
        val chosen = conversations.firstOrNull { it.id == suggested } ?: return Opening(null, conversations)
        return Opening(chosen.id, listOf(chosen) + (conversations - chosen))
    }

    /** An account's most recent ones, without the direct conversations with someone I blocked (#3). */
    fun offered(conversations: List<ConversationListItem>, blocked: List<String>): List<ConversationListItem> =
        conversations.filter { it.id !in blocked }.take(MAX_OFFERED)

    /** Drawn when the conversation has no photo, like its avatar in the app. */
    sealed interface Placeholder {
        data class Emoji(val emoji: String) : Placeholder
        data class Initials(val initials: String) : Placeholder
        data object Group : Placeholder
    }

    fun placeholder(isGroup: Boolean, title: String, emoji: String?): Placeholder = when {
        !isGroup -> Placeholder.Initials(initials(title))
        emoji != null -> Placeholder.Emoji(emoji)
        else -> Placeholder.Group
    }

    /** « Léa Martin » → « LM », « ? » without a name. */
    fun initials(name: String): String {
        val letters = name.split(" ").filter { it.isNotEmpty() }.take(2).map { it.substring(0, Character.charCount(it.codePointAt(0))) }
        return letters.joinToString("").uppercase().ifEmpty { "?" }
    }
}

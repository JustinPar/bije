package com.riento.bije.kit.presentation

/**
 * The conversation with oneself, « Toi » (spec `2026-10-24-self-conversation-design.md`): a direct conversation whose
 * only member is me, for notes and the `/rappelperso` reminders. Its title is « Toi », its avatar mine, and its header
 * shows neither presence nor typing. A group where I am alone is not « Toi ».
 */
object SelfConversation {
    /** The title of « Toi » wherever a conversation is named (list, header, search, pickers). */
    const val TITLE = "Toi"

    /** The subtitle of the « Toi » row heading the people of « Nouvelle conversation ». */
    const val NEW_CONVERSATION_SUBTITLE = "Notes et rappels perso"

    /** Whether a conversation of this wire [kind] and these [memberIds] is « Toi » for [me]. */
    fun isSelf(kind: String, memberIds: Collection<String>, me: String): Boolean =
        kind == "direct" && memberIds.isNotEmpty() && memberIds.all { it == me }
}

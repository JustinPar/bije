package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.SettingsDto

/**
 * « Styles des autres » in a conversation's details (spec 2026-10-20). Two levels, most specific
 * first: my choice for the conversation, then my general setting « Afficher les styles des autres »
 * ([SettingsDto.showOthersStyles] resolves them). Nobody else sees or sets these choices.
 */
object OthersStyles {
    const val ROW = "Styles des autres"
    const val FOOTER = "Les couleurs et la police que les autres choisissent pour leurs bulles. Personne d'autre ne voit ce choix."

    /** The three entries of the menu; [show] is what is sent (null removes my choice). */
    enum class Choice(val show: Boolean?, val tag: String) {
        AS_SETTINGS(null, "asSettings"),
        SHOWN(true, "shown"),
        HIDDEN(false, "hidden"),
    }

    /** My current choice for [conversationId]. */
    fun choice(settings: SettingsDto, conversationId: String): Choice = when (settings.othersStylesChoice(conversationId)) {
        null -> Choice.AS_SETTINGS
        true -> Choice.SHOWN
        false -> Choice.HIDDEN
    }

    /** The words of [choice]; the first one recalls what my general setting gives ([general]). */
    fun label(choice: Choice, general: Boolean): String = when (choice) {
        Choice.AS_SETTINGS -> if (general) "Comme dans Réglages (affichés)" else "Comme dans Réglages (masqués)"
        Choice.SHOWN -> "Affichés"
        Choice.HIDDEN -> "Masqués"
    }
}

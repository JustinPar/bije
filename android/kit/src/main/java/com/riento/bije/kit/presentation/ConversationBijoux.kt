package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.BijouDto

/**
 * The « Bijoux » section of a conversation's « Infos » (spec docs/superpowers/specs/2026-11-20-conversation-bijoux-design.md):
 * the Bijoux born in it, in the server's order (upcoming first, then past). Up to [MAX_ROWS] rows, then « Voir les 7
 * Bijoux » that opens the page with all of them. Hidden while nothing came, when empty, and on any error (offline, an
 * older server): it is a complement, not a screen.
 */
object ConversationBijoux {
    /** The section's title, and the title of the page with all of them. */
    const val TITLE = "Bijoux"
    const val MAX_ROWS = 3

    /** The section shows: a list came and holds a Bijou (null: nothing received, or an error). */
    fun shows(bijoux: List<BijouDto>?): Boolean = !bijoux.isNullOrEmpty()

    /** The rows of the section: the first [MAX_ROWS]. */
    fun rows(bijoux: List<BijouDto>): List<BijouDto> = bijoux.take(MAX_ROWS)

    /** The last line past [MAX_ROWS], « Voir les 7 Bijoux » (with ›); null with 3 or fewer. */
    fun seeAll(bijoux: List<BijouDto>): String? = if (bijoux.size > MAX_ROWS) "Voir les ${bijoux.size} Bijoux" else null

    /** A `bijou.changed` of [bijouId] reloads the section when it shows that Bijou (on its page included). */
    fun reloads(shown: List<BijouDto>?, bijouId: String): Boolean = shown.orEmpty().any { it.id == bijouId }
}

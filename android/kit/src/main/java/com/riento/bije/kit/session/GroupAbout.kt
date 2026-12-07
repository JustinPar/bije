package com.riento.bije.kit.session

/** Limits of a group's description and AI instructions (server: `conversations.rs`). */
object GroupAbout {
    const val MAX_DESCRIPTION = 500
    const val MAX_AI_INSTRUCTIONS = 1000

    /** Characters as the server counts them: code points, after trimming. */
    fun length(text: String): Int = text.trim().let { it.codePointCount(0, it.length) }
}

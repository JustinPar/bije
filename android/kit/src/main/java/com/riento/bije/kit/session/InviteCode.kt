package com.riento.bije.kit.session

/**
 * Invite input on the onboarding screen: a full link `https://host/invite/<code>`, such a link
 * inside a pasted sentence (possibly followed by punctuation), or the bare code. The code is 16
 * lowercase hex characters (BijeKit `InviteCode`).
 */
object InviteCode {
    fun parse(input: String): String? {
        var text = input.trim()
        val at = text.lowercase().lastIndexOf("/invite/")
        if (at >= 0) text = text.substring(at + "/invite/".length)
        val run = text.takeWhile { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }
        return if (run.length == 16) run.lowercase() else null
    }
}

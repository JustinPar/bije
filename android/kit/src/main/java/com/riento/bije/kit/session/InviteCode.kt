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

/**
 * What an invite gives (#5): the code, and the server of a link `https://<server>/invite/<code>` (`host`,
 * `host:port`, `http(s)://…`, inside a pasted sentence too). A bare code has no server: the user types it.
 */
data class InviteLink(val code: String, val server: String?) {
    companion object {
        fun parse(input: String): InviteLink? {
            val code = InviteCode.parse(input) ?: return null
            val at = input.lowercase().lastIndexOf("/invite/")
            if (at < 0) return InviteLink(code, null)
            // The address is the last word before `/invite/`, without the opening punctuation of a sentence.
            val word = input.substring(0, at).split(Regex("\\s+")).last()
                .dropWhile { !it.isLetterOrDigit() }
            return InviteLink(code, AppConfig.normalizedServerUrl(word))
        }
    }
}

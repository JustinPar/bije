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
 * `host:port`, `http(s)://…`, inside a pasted sentence too). A bare code, or a link whose server is refused by
 * [AppConfig.normalizedServerUrl] (`https://a.b@evil.example/…`), has no server: the user types it.
 */
data class InviteLink(val code: String, val server: String?) {
    companion object {
        fun parse(input: String): InviteLink? {
            val code = InviteCode.parse(input) ?: return null
            val at = input.lowercase().lastIndexOf("/invite/")
            if (at < 0) return InviteLink(code, null)
            return InviteLink(code, server(input.substring(0, at)))
        }

        /** The server is what precedes `/invite/<code>`, from `http(s)://` on, or else its last word. */
        private fun server(before: String): String? {
            val token = before.split(Regex("\\s+")).last()
            val scheme = Regex("https?://", RegexOption.IGNORE_CASE).find(token)
            // Another scheme (`ftp://…`): no server, rather than the host read as an https address.
            if (scheme == null && "://" in token) return null
            val address = scheme?.let { token.substring(it.range.first) }
                ?: token.split(Regex("[^\\p{L}\\p{N}.:\\[\\]-]+")).last().dropWhile { !it.isLetterOrDigit() }
            return AppConfig.normalizedServerUrl(address)
        }
    }
}

package com.riento.bije.kit.presentation

/**
 * A member's name in one conversation (#261): the nickname they gave themselves there, then their
 * real name as `@Rob`; without a nickname, the real name alone. The title shows only in the bubble
 * header and the member list. Spec: `docs/superpowers/specs/2026-10-21-nickname-title-design.md`.
 */
data class MemberName(val primary: String, val real: String?, val title: String?) {
    /** The real name, without the `@`: what a mention writes. */
    val realName: String get() = real?.removePrefix("@") ?: primary

    /** One line of text: `Le Baron @Rob`, or `Rob`. */
    val text: String get() = if (real != null) "$primary $real" else primary

    /** Under the name in the member list: `@Rob · Mec incroyable`, each part only when it exists. */
    val memberSubtitle: String? get() = listOfNotNull(real, title).joinToString(" · ").ifEmpty { null }
}

/**
 * The one place that turns a member into their name in a conversation. A blank nickname, or one equal
 * to the real name (any case), is no nickname; a blank title is no title.
 */
fun memberName(displayName: String, nickname: String?, title: String?): MemberName {
    val nick = nickname?.trim()?.takeIf { it.isNotEmpty() && !it.equals(displayName, ignoreCase = true) }
    val tag = title?.trim()?.takeIf { it.isNotEmpty() }
    return if (nick != null) MemberName(nick, "@$displayName", tag) else MemberName(displayName, null, tag)
}

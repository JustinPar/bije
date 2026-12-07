package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.UserRecord

/**
 * Touching an avatar opens its photo full screen; an avatar without one (initials, a group's emoji,
 * group or bot icon) opens nothing.
 */
object AvatarViewer {
    /** The photo to show for a person's avatar, null when the avatar has none (the bot is always drawn with its icon). */
    fun mediaId(user: UserRecord?): String? = if (user == null || user.isBot) null else user.avatarMediaId

    /**
     * The photo of a conversation's avatar: the group's, or in a direct conversation the other person's (never the bot's).
     * A group's emoji is no photo: [groupPhoto] is null then.
     */
    fun conversationMediaId(isGroup: Boolean, groupPhoto: String?, other: UserRecord?): String? =
        if (isGroup) groupPhoto else mediaId(other)
}

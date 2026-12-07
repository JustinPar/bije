package com.riento.bije.kit.presentation

/**
 * « Marquer comme non lu », like WhatsApp: a swipe to the right on a row of the conversation list
 * offers « Non lu » while nothing is unread and the conversation is not marked yet, « Lu » otherwise.
 * The mark is mine, kept by the server (`marked_unread`) and cleared by my next `PUT …/read`.
 */
object MarkUnread {
    enum class Action(
        /** Under the icon the swipe reveals. */
        val swipeLabel: String,
        /** Long-press menu entry and TalkBack action. */
        val menuLabel: String,
    ) {
        /** `PUT …/unread`. */
        MARK_UNREAD("Non lu", "Marquer comme non lu"),

        /** `PUT …/read` up to the conversation's last message. */
        MARK_READ("Lu", "Marquer comme lu"),
    }

    /** What TalkBack says for the dot. */
    const val DOT_DESCRIPTION = "marquée comme non lue"

    /** What the swipe and the long-press menu offer. */
    fun action(unreadCount: Long, markedUnread: Boolean): Action =
        if (unreadCount == 0L && !markedUnread) Action.MARK_UNREAD else Action.MARK_READ

    /** A dot without a number where the unread badge goes: marked, nothing unread. With unread messages the badge shows. */
    fun showsDot(unreadCount: Long, markedUnread: Boolean): Boolean = markedUnread && unreadCount == 0L

    /** The row is drawn as unread (accent timestamp): unread messages, or the mark. */
    fun looksUnread(unreadCount: Long, markedUnread: Boolean): Boolean = unreadCount > 0 || markedUnread

    /** A conversation's share of the app badge (server rule): its unread count, or 1 when marked with nothing unread. */
    fun badgeCount(unreadCount: Long, markedUnread: Boolean): Long = if (showsDot(unreadCount, markedUnread)) 1 else unreadCount
}

/**
 * My « non lu » mark in the conversation on screen. Opened marked, the conversation sends
 * `PUT …/read` when the read rule fires, even with nothing new to read: that clears the mark. A
 * mark set while the conversation is already on screen (from another device) stays until it is
 * opened again. Mutable, like [SummaryGate]; [equals] compares the state.
 */
class OpenedMark {
    /** The first value of the mark came. */
    private var known = false

    /** Marked at open, and not cleared since. */
    private var pending = false

    /** Feed every value of my mark in this conversation: the first one is the mark at open. */
    fun observed(markedUnread: Boolean) {
        if (!known) {
            known = true
            pending = markedUnread
        } else if (!markedUnread) {
            pending = false
        }
    }

    /**
     * The read rule fired with [newestSeq] on screen (0 for a conversation without messages) and my
     * read position at [lastReadSeq]: whether to send `PUT …/read` for the mark. Not when there is
     * something new to read: that read goes out anyway and clears the mark too.
     */
    fun sendsRead(newestSeq: Long, lastReadSeq: Long?): Boolean = pending && lastReadSeq != null && newestSeq <= lastReadSeq

    override fun equals(other: Any?) = other is OpenedMark && other.known == known && other.pending == pending
    override fun hashCode() = 31 * known.hashCode() + pending.hashCode()
}

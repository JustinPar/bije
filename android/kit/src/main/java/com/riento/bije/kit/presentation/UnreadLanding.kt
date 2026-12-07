package com.riento.bije.kit.presentation

/**
 * Where the conversation screen opens (like WhatsApp): on the « n messages non lus » bar when
 * others wrote since my read position, so reading starts at the first unread message; on the
 * newest message otherwise. Decided once per visit (BijeKit `UnreadLanding`).
 */
object UnreadLanding {
    sealed interface Decision {
        /** The read position, the unread count or the page holding the bar is not known yet. */
        data object Wait : Decision
        data object StayAtNewest : Decision

        /** Scroll once to this row ([com.riento.bije.kit.store.MessageRow.id]), the one the bar sits above. */
        data class Land(val rowId: String) : Decision
    }

    /** Beyond this backlog the screen opens on the newest message (the summary pill is the way in). */
    const val MAX_UNREAD = 500L

    /**
     * [pageCoversReadPosition]: the loaded page reaches `lastReadSeq + 1` (or holds the whole
     * conversation), so a missing bar means no unread message from others.
     */
    fun decide(divider: UnreadDivider.Placement?, lastReadSeq: Long?, unreadAtOpen: Long?, pageCoversReadPosition: Boolean): Decision {
        if (lastReadSeq == null || unreadAtOpen == null) return Decision.Wait
        if (unreadAtOpen == 0L || unreadAtOpen > MAX_UNREAD) return Decision.StayAtNewest
        if (divider != null) return Decision.Land(divider.rowId)
        return if (pageCoversReadPosition) Decision.StayAtNewest else Decision.Wait
    }

    /** Rows to load so the page reaches the read position (whole pages; never less than [current]). */
    fun pageLimit(lastSeqAtOpen: Long, lastReadSeq: Long, pageSize: Int, current: Int): Int {
        val gap = maxOf(0L, lastSeqAtOpen - lastReadSeq).toInt()
        return maxOf(current, (gap / pageSize + 1) * pageSize)
    }
}

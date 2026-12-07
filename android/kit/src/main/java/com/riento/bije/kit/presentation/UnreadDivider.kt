package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.MessageRow

/**
 * The « n messages non lus » bar of the conversation screen (like WhatsApp): above the oldest
 * message from someone else with `seq > lastReadSeq`, where `lastReadSeq` is my read position when
 * the screen opened (the screen freezes it for the visit). Shown only when the loaded page reaches
 * `lastReadSeq + 1`, and ignoring messages past `lastSeqAtOpen` (the conversation's last seq when the
 * screen opened), so the bar is never drawn above a partial set of unread messages.
 */
object UnreadDivider {
    data class Placement(
        /** [MessageRow.id] of the row the bar sits above. */
        val rowId: String,
        val count: Int,
    ) {
        val label: String get() = if (count == 1) "1 message non lu" else "$count messages non lus"
    }

    fun placement(newestFirst: List<MessageRow>, lastReadSeq: Long?, lastSeqAtOpen: Long? = null): Placement? {
        if (lastReadSeq == null) return null
        // Frozen for the visit: messages that arrived after the screen opened are never counted.
        val cap = lastSeqAtOpen ?: Long.MAX_VALUE
        val unread = newestFirst.filter { !it.isMine && (it.message.seq ?: 0) > lastReadSeq && (it.message.seq ?: 0) <= cap }
        val oldest = unread.lastOrNull() ?: return null
        val oldestLoaded = newestFirst.mapNotNull { it.message.seq }.minOrNull() ?: return null
        if (oldestLoaded > lastReadSeq + 1) return null
        return Placement(oldest.id, unread.size)
    }
}

package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.MessageRow

/**
 * The « ↓ » button of the conversation screen: visible while the newest message is off screen,
 * with the number of messages from others (system lines excluded) that arrived since it left.
 * Mutable, like BijeKit's `mutating` struct; [equals] compares the state.
 */
class JumpToLatest {
    /** Highest acknowledged seq when the newest row left the screen; null while it is on screen. */
    private var baselineSeq: Long? = null

    val isVisible: Boolean get() = baselineSeq != null

    /** The newest row scrolled off screen. [latestSeq]: the highest acknowledged seq at that moment. */
    fun newestLeftScreen(latestSeq: Long?) {
        if (baselineSeq != null) return
        baselineSeq = latestSeq ?: 0
    }

    fun newestCameOnScreen() {
        baselineSeq = null
    }

    /** [rows] in any order (the screen passes its newest-first page). */
    fun newMessageCount(rows: List<MessageRow>): Int {
        val baseline = baselineSeq ?: return 0
        return rows.count { !it.isMine && it.message.kind != "system" && (it.message.seq ?: 0) > baseline }
    }

    override fun equals(other: Any?) = other is JumpToLatest && other.baselineSeq == baselineSeq
    override fun hashCode() = baselineSeq.hashCode()
}

package com.riento.bije.kit.presentation

/**
 * Read-position hold of the conversation screen (ruling R1).
 *
 * The screen opens on the newest message, and marking it seen (`PUT /read`) would zero the
 * unread count within about a second: the « Résumer ce que j'ai raté » pill would vanish and the
 * summary would get 400. So when the conversation opens with at least [THRESHOLD] unread, that
 * count is frozen for the pill and the sheet, and nothing is marked seen until the summary sheet
 * closes, the user sends a message, or dismisses the pill (ruling R1). Below the threshold,
 * marking is allowed as soon as the count is known, but the gate stays open to a backlog: a
 * later value at or above the threshold (a push opened the screen on a stale cache, then the
 * sync brought the messages) starts the hold with that value (ruling R1b). Only a user event
 * releases for good. Leaving the screen is one (F3): the newest message shown during the visit
 * is then marked seen, so reading a busy group and going back clears its unread count.
 * Mutable, like BijeKit's `mutating` struct; [equals] compares the state.
 */
class SummaryGate {
    enum class Event {
        SUMMARY_CLOSED,
        MESSAGE_SENT,
        PILL_DISMISSED,

        /** The conversation screen went away (back to the list). */
        SCREEN_LEFT,
    }

    private sealed interface State {
        /** The unread count at open is not known yet: hold. */
        data object Undecided : State

        /** Below the threshold so far: marking allowed, a backlog can still start a hold. */
        data object Open : State
        data class Holding(val unreadAtOpen: Long) : State

        /** Released by the user: final. */
        data object Released : State
    }

    private var state: State = State.Undecided

    /** Highest seq that was the newest acknowledged message while it was on screen. */
    private var newestShownSeq: Long? = null

    /** Feed every value of the conversation's live unread count. A hold freezes the first value at or above the threshold. */
    fun observed(unreadCount: Long) {
        if (state == State.Undecided || state == State.Open) {
            state = if (unreadCount >= THRESHOLD) State.Holding(unreadCount) else State.Open
        }
    }

    @Suppress("UNUSED_PARAMETER")
    fun handle(event: Event) {
        state = State.Released
    }

    /** The newest acknowledged message ([seq]) is on screen. */
    fun newestShown(seq: Long) {
        newestShownSeq = maxOf(newestShownSeq ?: seq, seq)
    }

    /**
     * The seq to mark when the screen is left: the newest message shown during this visit, once
     * released. null when the newest message never came on screen.
     */
    val seqToMarkOnLeave: Long? get() = if (allowsMarkingSeen) newestShownSeq else null

    /** Whether the screen may pass the newest seq to `markSeen`. */
    val allowsMarkingSeen: Boolean get() = state == State.Open || state == State.Released

    /** The unread count frozen at open while the pill is offered, null when there is no pill. */
    val pillUnreadCount: Long? get() = (state as? State.Holding)?.unreadAtOpen

    override fun equals(other: Any?) = other is SummaryGate && other.state == state && other.newestShownSeq == newestShownSeq
    override fun hashCode() = 31 * state.hashCode() + newestShownSeq.hashCode()

    companion object {
        const val THRESHOLD = 10L
    }
}

package com.riento.bije.kit.presentation

/**
 * The time a push may spend before `onMessageReceived` returns (#309). FCM gives about 10 s, then Android may stop the
 * process: the sync and a Bijou's calendar event share one deadline of [TOTAL_MS], counted from the push's arrival,
 * which leaves room for showing the notification. A Bijou push keeps [CALENDAR_RESERVE_MS] of it for the calendar.
 * Times in milliseconds of a monotonic clock.
 */
class PushBudget(private val startedAtMs: Long) {
    /** What is left of the budget at [nowMs], never negative. */
    fun remainingMs(nowMs: Long): Long = (startedAtMs + TOTAL_MS - nowMs).coerceAtLeast(0)

    /** The sync's timeout: the rest of the budget, minus the calendar's share when it follows. */
    fun syncTimeoutMs(nowMs: Long, keepForCalendar: Boolean): Long =
        (remainingMs(nowMs) - if (keepForCalendar) CALENDAR_RESERVE_MS else 0).coerceAtLeast(0)

    companion object {
        const val TOTAL_MS = 6_000L
        const val CALENDAR_RESERVE_MS = 2_000L
    }
}

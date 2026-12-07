package com.riento.bije.kit.presentation

import org.junit.Assert.assertEquals
import org.junit.Test

/** One deadline for all the work of a push, inside FCM's ~10 s (#309). */
class PushBudgetTest {
    @Test
    fun aMessagePushGivesTheSyncTheWholeBudget() {
        val budget = PushBudget(startedAtMs = 1_000)
        assertEquals(PushBudget.TOTAL_MS, budget.syncTimeoutMs(nowMs = 1_000, keepForCalendar = false))
    }

    @Test
    fun aBijouPushKeepsTimeForTheCalendar() {
        val budget = PushBudget(startedAtMs = 1_000)
        assertEquals(PushBudget.TOTAL_MS - PushBudget.CALENDAR_RESERVE_MS, budget.syncTimeoutMs(nowMs = 1_000, keepForCalendar = true))
    }

    @Test
    fun theCalendarGetsWhatTheSyncLeft() {
        val budget = PushBudget(startedAtMs = 1_000)
        assertEquals(4_500, budget.remainingMs(nowMs = 2_500))
    }

    @Test
    fun theTimeAlreadySpentCountsAndNothingGoesNegative() {
        val budget = PushBudget(startedAtMs = 0)
        assertEquals(0, budget.syncTimeoutMs(nowMs = PushBudget.TOTAL_MS - 100, keepForCalendar = true))
        assertEquals(0, budget.remainingMs(nowMs = PushBudget.TOTAL_MS + 5_000))
    }

}

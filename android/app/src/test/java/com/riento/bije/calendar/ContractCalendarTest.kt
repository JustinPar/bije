package com.riento.bije.calendar

import android.provider.CalendarContract.Events
import com.riento.bije.kit.presentation.BijouRules
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** #255: the calendar 📅 writes to, and what it writes (the provider itself needs a phone). */
@RunWith(RobolectricTestRunner::class)
class ContractCalendarTest {
    private fun calendar(id: Long, google: Boolean = false, primary: Boolean = false) =
        ContractCalendar.Candidate(id, if (google) "com.google" else "com.samsung.android.exchange", primary)

    @Test
    fun theGooglePrimaryCalendarComesFirstThenTheFirstWritable() {
        assertEquals(3L, ContractCalendar.choose(listOf(calendar(1), calendar(2, google = true), calendar(3, google = true, primary = true))))
        assertEquals("a primary that is not Google's does not win", 2L, ContractCalendar.choose(listOf(calendar(1, primary = true), calendar(2, google = true, primary = true))))
        assertEquals("no Google primary: the first writable", 1L, ContractCalendar.choose(listOf(calendar(1, primary = true), calendar(2, google = true))))
        assertNull(ContractCalendar.choose(emptyList()))
    }

    @Test
    fun theEventIsWrittenWithEveryTrackedField() {
        val event = BijouRules.CalendarEvent(
            "💎 Les 30 ans de Rob", Instant.parse("2026-10-24T19:00:00Z"), Instant.parse("2026-10-24T23:00:00Z"), null,
            "https://bije.pariente.org/b/1", "https://bije.pariente.org/b/1",
        )
        val values = ContractCalendar.values(event, "Europe/Paris")
        assertEquals("💎 Les 30 ans de Rob", values.getAsString(Events.TITLE))
        assertEquals(event.start.toEpochMilli(), values.getAsLong(Events.DTSTART))
        assertEquals(event.end.toEpochMilli(), values.getAsLong(Events.DTEND))
        assertEquals("Europe/Paris", values.getAsString(Events.EVENT_TIMEZONE))
        assertEquals("https://bije.pariente.org/b/1", values.getAsString(Events.DESCRIPTION))
        assertTrue("a place removed is cleared", values.containsKey(Events.EVENT_LOCATION))
        assertNull(values.getAsString(Events.EVENT_LOCATION))
    }
}

package com.riento.bije.kit.presentation

import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Test

/** « ⏰ Reviendra le … » under a message with a pending `/remind` (#267). */
class RemindLabelTest {
    private val paris = ZoneId.of("Europe/Paris")
    private val now = Instant.parse("2026-10-21T22:00:00Z")

    @Test
    fun thisYearHasNoYear() {
        assertEquals("⏰ Reviendra le 22 octobre à 12 h 18", MessageText.remindLabel(Instant.parse("2026-10-22T10:18:00Z"), now, paris))
        assertEquals("⏰ Reviendra le 1 décembre à 9 h 05", MessageText.remindLabel(Instant.parse("2026-12-01T08:05:00Z"), now, paris))
    }

    @Test
    fun anotherYearShowsIt() {
        assertEquals("⏰ Reviendra le 21 octobre 2027 à 14 h 30", MessageText.remindLabel(Instant.parse("2027-10-21T12:30:00Z"), now, paris))
    }

    @Test
    fun theDeviceZoneIsUsed() {
        val tokyo = ZoneId.of("Asia/Tokyo")
        assertEquals("⏰ Reviendra le 22 octobre à 19 h 18", MessageText.remindLabel(Instant.parse("2026-10-22T10:18:00Z"), now, tokyo))
    }
}

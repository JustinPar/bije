package com.riento.bije.kit.presentation

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

/**
 * French date and time labels used by the screens. [ZoneId] and `now` are parameters so tests do
 * not depend on the machine's clock or time zone.
 */
object DateLabels {
    val locale: Locale = Locale.FRENCH

    /** Bubble time: "14:05". */
    fun time(date: Instant, zone: ZoneId = ZoneId.systemDefault()): String = format("HH:mm", date, zone)

    /** TalkBack time: "14 h 05". */
    fun spokenTime(date: Instant, zone: ZoneId = ZoneId.systemDefault()): String = format("H 'h' mm", date, zone)

    /** Day separator: "Aujourd'hui", "Hier", "Lundi 28 septembre", "Lundi 28 septembre 2025". */
    fun day(date: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val day = localDate(date, zone)
        val today = localDate(now, zone)
        if (day == today) return "Aujourd'hui"
        if (day == today.minusDays(1)) return "Hier"
        val text = format(if (day.year == today.year) "EEEE d MMMM" else "EEEE d MMMM yyyy", date, zone)
        return text.take(1).uppercase(locale) + text.drop(1)
    }

    /** Conversation list: "14:05" today, "Hier", weekday within the last 6 days, else "28/09/2026". */
    fun listTimestamp(date: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val days = ChronoUnit.DAYS.between(localDate(date, zone), localDate(now, zone))
        return when {
            days == 0L -> time(date, zone)
            days == 1L -> "Hier"
            days in 2..6 -> format("EEEE", date, zone)
            else -> format("dd/MM/yyyy", date, zone)
        }
    }

    /**
     * Mute end in the details screen (a future date): "Jusqu'à 22:05" today, "Jusqu'à demain,
     * 06:05", else "Jusqu'au 7 octobre, 22:05" (with the year when it differs). The time once.
     */
    fun mutedUntil(date: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val clock = time(date, zone)
        val day = localDate(date, zone)
        val today = localDate(now, zone)
        if (day == today) return "Jusqu'à $clock"
        if (day == today.plusDays(1)) return "Jusqu'à demain, $clock"
        return "Jusqu'au ${format(if (day.year == today.year) "d MMMM" else "d MMMM yyyy", date, zone)}, $clock"
    }

    private fun localDate(date: Instant, zone: ZoneId): LocalDate = date.atZone(zone).toLocalDate()

    private fun format(pattern: String, date: Instant, zone: ZoneId): String =
        DateTimeFormatter.ofPattern(pattern, locale).withZone(zone).format(date)
}

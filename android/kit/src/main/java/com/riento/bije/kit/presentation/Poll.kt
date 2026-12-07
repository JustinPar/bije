package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.PollDto
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/**
 * Polls (docs/superpowers/specs/2026-10-17-polls-design.md): the rules every client shares
 * (`contract/cases/polls.json`) and the texts of the card. Port of BijeKit `Poll.swift`.
 */
object PollRules {
    const val MAX_QUESTION_CHARS = 300
    const val MAX_OPTION_CHARS = 100
    const val MAX_OPTIONS = 10
    const val MAX_TOTAL_OPTIONS = 20

    /** Case and repeated spaces ignored: « Pizza  au feu » is « pizza au FEU ». */
    private fun fold(text: String) = text.trim().split(Regex("\\s+")).joinToString(" ").lowercase()

    private fun length(text: String) = text.codePointCount(0, text.length)

    /** The answers kept (trimmed, empty ones dropped) when the poll can be sent, else null. */
    fun validate(question: String, options: List<String>): List<String>? {
        val q = question.trim()
        if (q.isEmpty() || length(q) > MAX_QUESTION_CHARS) return null
        val kept = options.map { it.trim() }.filter { it.isNotEmpty() }
        if (kept.size !in 2..MAX_OPTIONS || kept.any { length(it) > MAX_OPTION_CHARS }) return null
        if (kept.map(::fold).toSet().size != kept.size) return null
        return kept
    }

    /** An answer a member may add: not empty, not too long, not already there. */
    fun canAdd(text: String, poll: PollDto): Boolean {
        val t = text.trim()
        return t.isNotEmpty() && length(t) <= MAX_OPTION_CHARS && poll.options.size < MAX_TOTAL_OPTIONS &&
            poll.options.none { fold(it.text) == fold(t) }
    }

    /** « Aucun votant », « 1 votant », « 12 votants » (people, not votes). */
    fun votersLabel(count: Int) = when (count) {
        0 -> "Aucun votant"
        1 -> "1 votant"
        else -> "$count votants"
    }

    /** Closed by someone, or past its date (the server closes it within a minute). */
    fun isClosed(poll: PollDto, now: Instant = Instant.now()) = poll.closedAt != null || poll.closesAt?.let { !it.isAfter(now) } == true

    data class Results(val winners: List<Int>, val widths: List<Double>)

    /** The winners (indices, only once closed and with votes) and each bar's width (votes / the highest count). */
    fun results(votes: List<Int>, closed: Boolean): Results {
        val best = votes.maxOrNull() ?: 0
        val winners = if (closed && best > 0) votes.indices.filter { votes[it] == best } else emptyList()
        return Results(winners, votes.map { if (best == 0) 0.0 else it.toDouble() / best })
    }

    /** My answers after touching [optionId]: moves (single) or toggles (multiple); touching my single answer takes it back. */
    fun toggled(mine: List<String>, optionId: String, multiple: Boolean): List<String> = when {
        multiple -> if (optionId in mine) mine - optionId else mine + optionId
        mine == listOf(optionId) -> emptyList()
        else -> listOf(optionId)
    }

    /** « Se termine aujourd'hui à 21 h », « … demain à 9 h 30 », « … le 24/10 à 21 h » (in [zone]). */
    fun closesLabel(at: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val date = at.atZone(zone)
        val days = ChronoUnit.DAYS.between(now.atZone(zone).toLocalDate(), date.toLocalDate())
        val day = when (days) {
            0L -> "aujourd’hui"
            1L -> "demain"
            else -> "le %02d/%02d".format(date.dayOfMonth, date.monthValue)
        }
        val hour = if (date.minute == 0) "${date.hour} h" else "${date.hour} h %02d".format(date.minute)
        return "Se termine $day à $hour"
    }

    /** One closing choice of the composer; [at] null: never closes. */
    data class ClosePreset(val label: String, val at: Instant?)

    /** The closing choices of the composer; « Ce soir » only before 20 h. */
    fun closePresets(now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): List<ClosePreset> {
        val local = now.atZone(zone)
        return buildList {
            add(ClosePreset("Jamais", null))
            add(ClosePreset("Dans 1 heure", now.plus(Duration.ofHours(1))))
            if (local.hour < 20) add(ClosePreset("Ce soir", local.withHour(21).withMinute(0).withSecond(0).withNano(0).toInstant()))
            add(ClosePreset("Demain", local.plusDays(1).toInstant()))
            add(ClosePreset("Dans une semaine", local.plusDays(7).toInstant()))
        }
    }

    /** A chosen date the server accepts: 5 minutes to 90 days ahead. */
    fun closeDateIsValid(at: Instant, now: Instant = Instant.now()): Boolean {
        val ahead = Duration.between(now, at)
        return ahead >= Duration.ofMinutes(5) && ahead <= Duration.ofDays(90)
    }

    /** « 📊 Où dîner ? »: the list line and the quoted reply (the fallback body starts with « 📊 Sondage : <question> »). */
    fun preview(body: String): String = "📊 " + question(null, body)

    /** The question of a poll message; without its `poll` object (an older server), from the fallback body. */
    fun question(poll: PollDto?, body: String): String =
        poll?.question ?: body.substringBefore('\n').removePrefix("📊 Sondage : ")
}

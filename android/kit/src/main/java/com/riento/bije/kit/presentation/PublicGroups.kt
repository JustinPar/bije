package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.PublicConversationDto
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/**
 * Finding the public groups (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md): the
 * « Groupes publics » button of the list, with its dot, and each group's activity in the list of public
 * groups. The texts are the same on every client (shared cases: `contract/cases/public_groups.json`).
 */
object PublicGroups {
    /** The button's tooltip, and its TalkBack label without the dot. */
    const val TITLE = "Groupes publics"

    /** Height of a non-empty week, as a share of the busiest one: a lone message stays visible next to a week at 100. */
    const val MIN_BAR = 0.15

    /** Written in full, never from the device's locale, so that every client says the same. */
    private val MONTHS = listOf(
        "janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre",
    )

    /** TalkBack label of the button: the dot is an invitation, without a number. */
    fun buttonLabel(hasNewGroups: Boolean): String = if (hasNewGroups) "$TITLE, nouveaux groupes" else TITLE

    /** « ≈ 12 messages par mois », « Aucun message depuis 2 mois » (nothing in 8 weeks), « Aucun message pour l'instant ». */
    fun activityText(messagesPerMonth: Int, lastMessageAt: Instant?): String = when {
        lastMessageAt == null -> "Aucun message pour l'instant"
        messagesPerMonth == 0 -> "Aucun message depuis 2 mois"
        messagesPerMonth == 1 -> "≈ 1 message par mois"
        else -> "≈ $messagesPerMonth messages par mois"
    }

    /**
     * « dernier message aujourd'hui », « … hier », « … il y a 3 jours » (2 to 6 days), then « … le 1er août », with the
     * year when it is not this year's: by calendar day in [zone]. A message in the future (clocks apart) is today's.
     */
    fun lastMessageText(lastMessageAt: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val day = lastMessageAt.atZone(zone).toLocalDate()
        val today = now.atZone(zone).toLocalDate()
        val days = ChronoUnit.DAYS.between(day, today)
        return when {
            days <= 0 -> "dernier message aujourd'hui"
            days == 1L -> "dernier message hier"
            days <= 6 -> "dernier message il y a $days jours"
            else -> {
                val number = if (day.dayOfMonth == 1) "1er" else day.dayOfMonth.toString()
                val year = if (day.year != today.year) " ${day.year}" else ""
                "dernier message le $number ${MONTHS[day.monthValue - 1]}$year"
            }
        }
    }

    /** Heights of the weekly bars, 0 to 1: a share of the busiest week, at least [MIN_BAR] for a week with a message, 0 for an empty one. */
    fun bars(activity: List<Int>): List<Double> {
        val max = activity.maxOrNull() ?: 0
        return activity.map { if (max <= 0 || it <= 0) 0.0 else maxOf(MIN_BAR, it.toDouble() / max) }
    }

    /** Under the description: « 12 membres · dernier message hier »; the member count alone without a message or from an older server. */
    fun membersLine(group: PublicConversationDto, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val members = MessageText.memberCount(group.memberCount)
        val last = group.lastMessageAt
        return if (group.messagesPerMonth != null && last != null) "$members · ${lastMessageText(last, now, zone)}" else members
    }

    /** The text of the activity line; null from a server older than the activity (no line at all). */
    fun activityLine(group: PublicConversationDto): String? = group.messagesPerMonth?.let { activityText(it, group.lastMessageAt) }

    /** The bars go before the activity text, but for a group without any message (the text alone says so). */
    fun showsBars(group: PublicConversationDto): Boolean = group.messagesPerMonth != null && group.lastMessageAt != null
}

package com.riento.bije.kit.presentation

import java.time.Duration
import java.time.Instant
import java.time.ZoneId

/**
 * Bubble grouping for the conversation screen. Consecutive messages of one author less than
 * 2 minutes apart on the same day form a run: tighter spacing, the author name on the first
 * bubble of the run, the avatar next to the last one. A day separator precedes the first
 * message of each day.
 */
data class BubblePosition(
    val startsRun: Boolean,
    val endsRun: Boolean,
    /** Label to draw above this message ("Aujourd'hui", "Hier", date), null if same day as the previous one. */
    val daySeparator: String?,
)

object MessageLayout {
    val groupingWindow: Duration = Duration.ofSeconds(120)

    data class Item(val authorId: String, val date: Instant, val isSystem: Boolean = false)

    /** [items] newest first (the order of `Queries.messagePage`); the result is in the same order. */
    fun positions(newestFirst: List<Item>, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): List<BubblePosition> {
        val chronological = newestFirst.reversed()
        return chronological.mapIndexed { index, item ->
            val previous = chronological.getOrNull(index - 1)
            val next = chronological.getOrNull(index + 1)
            val newDay = previous?.let { !sameDay(it.date, item.date, zone) } ?: true
            BubblePosition(
                startsRun = previous?.let { !sameRun(it, item, zone) } ?: true,
                endsRun = next?.let { !sameRun(item, it, zone) } ?: true,
                daySeparator = if (newDay) DateLabels.day(item.date, now, zone) else null,
            )
        }.reversed()
    }

    private fun sameDay(a: Instant, b: Instant, zone: ZoneId) = a.atZone(zone).toLocalDate() == b.atZone(zone).toLocalDate()

    private fun sameRun(earlier: Item, later: Item, zone: ZoneId): Boolean {
        val gap = Duration.between(earlier.date, later.date)
        return !earlier.isSystem && !later.isSystem &&
            earlier.authorId == later.authorId &&
            !gap.isNegative && gap < groupingWindow &&
            sameDay(earlier.date, later.date, zone)
    }
}

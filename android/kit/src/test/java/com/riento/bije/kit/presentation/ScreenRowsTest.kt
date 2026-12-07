package com.riento.bije.kit.presentation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** JumpToLatestTests and UnreadDividerTests. */
class JumpToLatestTest {
    @Test
    fun hiddenWhileTheNewestMessageIsOnScreen() {
        val jump = JumpToLatest()
        assertFalse(jump.isVisible)
        assertEquals(0, jump.newMessageCount(listOf(row(3))))
    }

    @Test
    fun countsMessagesOfOthersArrivedSinceTheNewestLeftTheScreen() {
        val jump = JumpToLatest()
        jump.newestLeftScreen(5)
        assertTrue(jump.isVisible)
        // Newest first: two from Tom, one of mine, one system line, then what was already there.
        val rows = listOf(row(9), row(8), row(7, mine = true), row(6, kind = "system"), row(5), row(4), row(null, mine = true))
        assertEquals(2, jump.newMessageCount(rows))
    }

    @Test
    fun leavingAgainKeepsTheFirstBaseline() {
        val jump = JumpToLatest()
        jump.newestLeftScreen(5)
        jump.newestLeftScreen(8)
        assertEquals(3, jump.newMessageCount(listOf(row(8), row(7), row(6))))
    }

    @Test
    fun comingBackHidesAndResets() {
        val jump = JumpToLatest()
        jump.newestLeftScreen(5)
        jump.newestCameOnScreen()
        assertFalse(jump.isVisible)
        assertEquals(0, jump.newMessageCount(listOf(row(6))))
    }

    @Test
    fun noAcknowledgedMessageYetCountsFromZero() {
        val jump = JumpToLatest()
        jump.newestLeftScreen(null)
        assertEquals(1, jump.newMessageCount(listOf(row(1))))
    }
}

class UnreadDividerTest {
    private fun rows(seqs: LongRange) = seqs.reversed().map { row(it) }

    @Test
    fun nothingBeforeTheReadPositionIsKnown() {
        assertNull(UnreadDivider.placement(rows(1L..5L), lastReadSeq = null))
    }

    @Test
    fun sitsAboveTheOldestUnreadMessage() {
        val placement = UnreadDivider.placement(rows(1L..5L), lastReadSeq = 3)
        assertEquals("m4", placement?.rowId)
        assertEquals(2, placement?.count)
        assertEquals("2 messages non lus", placement?.label)
        assertEquals("1 message non lu", UnreadDivider.placement(rows(1L..5L), lastReadSeq = 4)?.label)
    }

    @Test
    fun nothingWhenEverythingIsRead() {
        assertNull(UnreadDivider.placement(rows(1L..5L), lastReadSeq = 5))
    }

    /** Review Focus 3. */
    @Test
    fun myOwnMessagesAreNeverUnread() {
        val mineOnly = listOf(row(5, mine = true), row(4, mine = true), row(3))
        assertNull(UnreadDivider.placement(mineOnly, lastReadSeq = 3))
        val interleaved = listOf(row(null, mine = true), row(6), row(5, mine = true), row(4), row(3))
        val placement = UnreadDivider.placement(interleaved, lastReadSeq = 3)
        assertEquals("m4", placement?.rowId)
        assertEquals(2, placement?.count)
    }

    /** Review Focus 3: with more unread than the loaded page, the bar would sit too high. */
    @Test
    fun noSeparatorUntilEveryUnreadMessageIsLoaded() {
        assertNull(UnreadDivider.placement(rows(6L..10L), lastReadSeq = 2))
        assertEquals("m3", UnreadDivider.placement(rows(3L..10L), lastReadSeq = 2)?.rowId)
        // My message right after the read position still proves the page reaches it.
        val page = listOf(row(5), row(4, mine = true))
        assertEquals("m5", UnreadDivider.placement(page, lastReadSeq = 3)?.rowId)
    }

    /** The bar is frozen for the visit: arrivals after the screen opened never join it. */
    @Test
    fun messagesArrivingDuringTheVisitAreIgnored() {
        // Fully read at open (last seq 5), then a live message 6: no bar.
        assertNull(UnreadDivider.placement(rows(1L..6L), lastReadSeq = 5, lastSeqAtOpen = 5))
        // 3 unread at open (3...5 after read 2), then live 6 and 7: still 3, same anchor.
        val placement = UnreadDivider.placement(rows(1L..7L), lastReadSeq = 2, lastSeqAtOpen = 5)
        assertEquals("m3", placement?.rowId)
        assertEquals(3, placement?.count)
    }
}

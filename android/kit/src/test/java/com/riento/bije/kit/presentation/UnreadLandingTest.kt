package com.riento.bije.kit.presentation

import com.riento.bije.kit.presentation.UnreadLanding.Decision
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * UnreadLandingTests: where the conversation screen opens, on the « n messages non lus » bar when
 * others wrote since my read position, on the newest message otherwise.
 */
class UnreadLandingTest {
    private val divider = UnreadDivider.Placement("m17", 2)

    @Test
    fun waitsUntilTheReadPositionAndCountAreKnown() {
        assertEquals(Decision.Wait, UnreadLanding.decide(divider, lastReadSeq = null, unreadAtOpen = 2, pageCoversReadPosition = true))
        assertEquals(Decision.Wait, UnreadLanding.decide(divider, lastReadSeq = 16, unreadAtOpen = null, pageCoversReadPosition = true))
    }

    @Test
    fun nothingUnreadStaysOnTheNewest() {
        assertEquals(Decision.StayAtNewest, UnreadLanding.decide(null, lastReadSeq = 18, unreadAtOpen = 0, pageCoversReadPosition = true))
    }

    @Test
    fun unreadFromOthersLandsOnTheBar() {
        assertEquals(Decision.Land("m17"), UnreadLanding.decide(divider, lastReadSeq = 16, unreadAtOpen = 2, pageCoversReadPosition = true))
    }

    @Test
    fun waitsForOlderPagesWhileTheBarIsNotLoaded() {
        assertEquals(Decision.Wait, UnreadLanding.decide(null, lastReadSeq = 16, unreadAtOpen = 80, pageCoversReadPosition = false))
    }

    @Test
    fun onlyMyOwnMessagesSinceTheReadPositionStaysOnTheNewest() {
        // Sent from another device: unread on the server's count, but no bar (only others' messages count).
        assertEquals(Decision.StayAtNewest, UnreadLanding.decide(null, lastReadSeq = 16, unreadAtOpen = 2, pageCoversReadPosition = true))
    }

    @Test
    fun aHugeBacklogStaysOnTheNewest() {
        assertEquals(
            Decision.StayAtNewest,
            UnreadLanding.decide(null, lastReadSeq = 0, unreadAtOpen = UnreadLanding.MAX_UNREAD + 1, pageCoversReadPosition = false),
        )
    }

    @Test
    fun pageLimitCoversTheReadPosition() {
        assertEquals(50, UnreadLanding.pageLimit(lastSeqAtOpen = 18, lastReadSeq = 16, pageSize = 50, current = 50))
        assertEquals(150, UnreadLanding.pageLimit(lastSeqAtOpen = 130, lastReadSeq = 10, pageSize = 50, current = 50))
        assertEquals("never shrinks a page the user already scrolled", 200, UnreadLanding.pageLimit(lastSeqAtOpen = 130, lastReadSeq = 10, pageSize = 50, current = 200))
    }
}

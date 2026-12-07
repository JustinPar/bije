package com.riento.bije.kit.presentation

import com.riento.bije.kit.presentation.MarkUnread.Action
import com.riento.bije.kit.session.FeatureUnavailable
import com.riento.bije.kit.session.UserFacingError
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MarkUnreadTest {
    /** Like WhatsApp: « Non lu » only on a read, unmarked conversation; « Lu » clears unread messages and the mark alike. */
    @Test
    fun theSwipeOffersNonLuOnlyWhenNothingLooksUnread() {
        assertEquals(Action.MARK_UNREAD, MarkUnread.action(unreadCount = 0, markedUnread = false))
        assertEquals(Action.MARK_READ, MarkUnread.action(unreadCount = 0, markedUnread = true))
        assertEquals(Action.MARK_READ, MarkUnread.action(unreadCount = 3, markedUnread = false))
        assertEquals(Action.MARK_READ, MarkUnread.action(unreadCount = 3, markedUnread = true))
        assertEquals(listOf("Non lu", "Lu"), Action.entries.map { it.swipeLabel })
        assertEquals(listOf("Marquer comme non lu", "Marquer comme lu"), Action.entries.map { it.menuLabel })
    }

    @Test
    fun theDotShowsOnlyForAMarkWithNothingUnread() {
        assertTrue(MarkUnread.showsDot(unreadCount = 0, markedUnread = true))
        assertFalse("the numbered badge shows instead", MarkUnread.showsDot(unreadCount = 2, markedUnread = true))
        assertFalse(MarkUnread.showsDot(unreadCount = 0, markedUnread = false))
        assertTrue(MarkUnread.looksUnread(unreadCount = 0, markedUnread = true))
        assertTrue(MarkUnread.looksUnread(unreadCount = 1, markedUnread = false))
        assertFalse(MarkUnread.looksUnread(unreadCount = 0, markedUnread = false))
        assertEquals("marquée comme non lue", MarkUnread.DOT_DESCRIPTION)
    }

    /** Server badge rule: unread messages, or 1 for a mark with nothing to read. */
    @Test
    fun aMarkCountsOneInTheBadgeOnlyWithNothingUnread() {
        assertEquals(1L, MarkUnread.badgeCount(unreadCount = 0, markedUnread = true))
        assertEquals(4L, MarkUnread.badgeCount(unreadCount = 4, markedUnread = true))
        assertEquals(4L, MarkUnread.badgeCount(unreadCount = 4, markedUnread = false))
        assertEquals(0L, MarkUnread.badgeCount(unreadCount = 0, markedUnread = false))
    }

    @Test
    fun openedMarkedTheConversationSendsAReadWithNothingNewToRead() {
        val mark = OpenedMark()
        assertFalse("not known yet", mark.sendsRead(newestSeq = 5, lastReadSeq = 5))
        mark.observed(true)
        assertTrue(mark.sendsRead(newestSeq = 5, lastReadSeq = 5))
        assertTrue("a conversation without messages", mark.sendsRead(newestSeq = 0, lastReadSeq = 0))
        assertFalse("something new to read: that read clears the mark", mark.sendsRead(newestSeq = 6, lastReadSeq = 5))
        assertFalse("not a member", mark.sendsRead(newestSeq = 5, lastReadSeq = null))
        mark.observed(true)
        assertTrue(mark.sendsRead(newestSeq = 5, lastReadSeq = 5))
        mark.observed(false) // cleared (this read, a sync, another device)
        assertFalse(mark.sendsRead(newestSeq = 5, lastReadSeq = 5))
        mark.observed(true) // marked again while on screen: stays until the next open
        assertFalse(mark.sendsRead(newestSeq = 5, lastReadSeq = 5))
    }

    @Test
    fun openedUnmarkedTheConversationNeverSendsForTheMark() {
        val mark = OpenedMark()
        mark.observed(false)
        mark.observed(true) // marked from another device while on screen
        assertFalse(mark.sendsRead(newestSeq = 5, lastReadSeq = 5))
        assertEquals(OpenedMark().apply { observed(false) }, mark)
    }

    @Test
    fun anOldServerSaysSo() {
        assertEquals(
            "Ton serveur ne propose pas encore « Marquer comme non lu ».",
            UserFacingError.message(FeatureUnavailable.MarkUnread),
        )
    }
}

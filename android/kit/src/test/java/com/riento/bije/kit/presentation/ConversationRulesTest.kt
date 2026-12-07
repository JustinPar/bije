package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.MessageRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

class SummaryGateTest {
    @Test
    fun nothingIsMarkedBeforeTheUnreadCountAtOpenIsKnown() {
        val gate = SummaryGate()
        assertFalse(gate.allowsMarkingSeen)
        assertNull(gate.pillUnreadCount)
    }

    @Test
    fun fewUnreadMarksAtOnceAndShowsNoPill() {
        val gate = SummaryGate()
        gate.observed(9)
        assertTrue(gate.allowsMarkingSeen)
        assertNull(gate.pillUnreadCount)
    }

    @Test
    fun tenUnreadHoldsTheReadPositionAndFreezesTheCount() {
        val gate = SummaryGate()
        gate.observed(14)
        assertFalse(gate.allowsMarkingSeen)
        assertEquals(14L, gate.pillUnreadCount)
        // Later values of the live count (new messages, or a read from another device) change nothing.
        gate.observed(0)
        gate.observed(20)
        assertFalse(gate.allowsMarkingSeen)
        assertEquals(14L, gate.pillUnreadCount)
        assertEquals(10L, SummaryGate.THRESHOLD)
    }

    @Test
    fun openingTheSummaryKeepsHoldingUntilTheSheetCloses() {
        val gate = SummaryGate()
        gate.observed(10)
        assertEquals(10L, gate.pillUnreadCount)
        gate.handle(SummaryGate.Event.SUMMARY_CLOSED)
        assertTrue(gate.allowsMarkingSeen)
        assertNull(gate.pillUnreadCount)
    }

    @Test
    fun sendingOrDismissingThePillReleasesTheHold() {
        for (event in SummaryGate.Event.entries) {
            val gate = SummaryGate()
            gate.observed(30)
            gate.handle(event)
            assertTrue("$event", gate.allowsMarkingSeen)
            assertNull("$event", gate.pillUnreadCount)
            // Released for good: the pill never comes back on this screen.
            gate.observed(30)
            assertTrue("$event", gate.allowsMarkingSeen)
            assertNull("$event", gate.pillUnreadCount)
        }
    }

    /** A push opens the screen on a stale cache (2 unread); the sync then brings 15. */
    @Test
    fun aBacklogArrivingAfterAFewUnreadOpenStillOffersThePill() {
        val gate = SummaryGate()
        gate.observed(3)
        assertTrue(gate.allowsMarkingSeen)
        gate.observed(15)
        assertFalse(gate.allowsMarkingSeen)
        assertEquals(15L, gate.pillUnreadCount)
        gate.observed(16)
        assertEquals(15L, gate.pillUnreadCount)
        gate.handle(SummaryGate.Event.PILL_DISMISSED)
        assertTrue(gate.allowsMarkingSeen)
        gate.observed(40)
        assertTrue(gate.allowsMarkingSeen)
        assertNull(gate.pillUnreadCount)
    }

    @Test
    fun aUserReleaseIsFinalEvenAfterAFewUnreadOpen() {
        val gate = SummaryGate()
        gate.observed(0)
        gate.handle(SummaryGate.Event.MESSAGE_SENT)
        gate.observed(20)
        assertTrue(gate.allowsMarkingSeen)
        assertNull(gate.pillUnreadCount)
    }

    /** F3: a busy group read without touching the pill is marked read when the user goes back. */
    @Test
    fun leavingTheScreenReleasesAndMarksTheNewestMessageShown() {
        val gate = SummaryGate()
        gate.observed(15)
        gate.newestShown(40)
        gate.newestShown(38)
        assertNull("held while the screen is open", gate.seqToMarkOnLeave)
        assertEquals(15L, gate.pillUnreadCount)
        gate.handle(SummaryGate.Event.SCREEN_LEFT)
        assertTrue(gate.allowsMarkingSeen)
        assertNull(gate.pillUnreadCount)
        assertEquals(40L, gate.seqToMarkOnLeave)
    }

    @Test
    fun leavingBeforeTheNewestMessageCameOnScreenMarksNothing() {
        val gate = SummaryGate()
        gate.observed(15)
        gate.handle(SummaryGate.Event.SCREEN_LEFT)
        assertTrue(gate.allowsMarkingSeen)
        assertNull(gate.seqToMarkOnLeave)
    }

    @Test
    fun anEventBeforeTheCountIsKnownStillReleases() {
        val gate = SummaryGate()
        gate.handle(SummaryGate.Event.MESSAGE_SENT)
        gate.observed(12)
        assertTrue(gate.allowsMarkingSeen)
        assertNull(gate.pillUnreadCount)
    }
}

class ReplyRuleTest {
    @Test
    fun systemLinesAcceptNoReply() {
        assertFalse(row(4, kind = "system").acceptsReplies)
        assertTrue(row(4).acceptsReplies)
    }

    private fun row(seq: Long?, status: DeliveryStatus, deleted: Boolean = false): MessageRow {
        val dto = MessageDto(
            id = "m1", conversationId = "c", seq = seq ?: 0, authorId = "lea", kind = "text", body = "Salut",
            createdAt = Instant.now(), deletedAt = if (deleted) Instant.now() else null,
        )
        val message = MessageRecord.of(dto).copy(seq = seq, status = status)
        return MessageRow(message, author = null, isMine = false, reply = null, reactions = emptyList(), receipt = null, pendingImage = null)
    }

    @Test
    fun onlyAcknowledgedMessagesAcceptReplies() {
        assertTrue(row(3, DeliveryStatus.SENT).acceptsReplies)
        assertFalse(row(3, DeliveryStatus.SENT, deleted = true).acceptsReplies)
        assertFalse(row(null, DeliveryStatus.SENT).acceptsReplies)
    }

    @Test
    fun pendingAndFailedSendsAcceptNoReply() {
        val pending = MessageRecord.pending("abc", "c", "me", "text", "x", replyToId = null, createdAt = Instant.now(), localOrder = 1)
        val failed = pending.copy(status = DeliveryStatus.FAILED)
        for (message in listOf(pending, failed)) {
            val row = MessageRow(message, author = null, isMine = true, reply = null, reactions = emptyList(), receipt = null, pendingImage = null)
            assertFalse(row.acceptsReplies)
        }
        // Even with a seq, a "local:" id is never a server message.
        val local = pending.copy(seq = 5, status = DeliveryStatus.SENT)
        assertFalse(
            MessageRow(local, author = null, isMine = true, reply = null, reactions = emptyList(), receipt = null, pendingImage = null).acceptsReplies,
        )
    }
}

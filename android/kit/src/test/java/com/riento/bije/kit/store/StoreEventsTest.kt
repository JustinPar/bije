package com.riento.bije.kit.store

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.ConversationBundle
import com.riento.bije.kit.model.EventDto
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.LinkPreviewDto
import com.riento.bije.kit.model.MemberAddedPayload
import com.riento.bije.kit.model.MemberRemovedPayload
import com.riento.bije.kit.model.MemberUpdatedPayload
import com.riento.bije.kit.model.ReactionPayload
import com.riento.bije.kit.model.ReadPayload
import com.riento.bije.kit.model.SyncResponse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class StoreEventsTest {
    private val store = Store.inMemory().also {
        it.applySnapshot(Make.snapshot(messages = listOf(Make.message("m1", "g", seq = 1))), cursor = 10)
    }

    private fun apply(events: List<EventDto>, cursor: Long = 99) = store.applyEvents(events, cursor, me = Make.ME)
    private fun count(table: String) = store.db.read { it.longOf("SELECT COUNT(*) FROM $table") }

    @Test
    fun fixtureBatchAppliesInOneGo() {
        val store = Store.inMemory()
        store.applySnapshot(Fixture.decode<SyncResponse>("sync_snapshot").snapshot!!, cursor = 57)
        val batch = Fixture.decode<SyncResponse>("sync_events")
        val lea = "8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b"
        val tom = "9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c"
        val famille = "c0000000-0000-4000-8000-00000000000a"
        assertEquals(ApplyOutcome.APPLIED, store.applyEvents(batch.events, batch.cursor, me = lea))
        assertEquals(118L, store.cursor())
        assertEquals("Moi !", store.message("a0000000-0000-4000-8000-000000000004")?.body)
        assertNotNull(store.message("a0000000-0000-4000-8000-000000000001")?.deletedAt)
        assertEquals(3L, store.conversation(famille)?.lastSeq)
        assertEquals(listOf("👨‍👩‍👧"), store.db.read { it.strings("SELECT emoji FROM reactions") })
        assertEquals(3L, store.lastReadSeq(famille, lea))
        assertEquals("Voisins", store.conversation("c0000000-0000-4000-8000-00000000000c")?.title)
        assertEquals("the owner comes with conversation.updated", tom, store.conversation("c0000000-0000-4000-8000-00000000000c")?.ownerUserId)
        assertEquals("member", store.conversation("c0000000-0000-4000-8000-00000000000c")?.newMemberRole)
        assertEquals(lea, store.conversation(famille)?.ownerUserId)
        assertEquals("Thomas", store.user(tom)?.displayName)
        assertNull(store.lastReadSeq(famille, tom))
    }

    @Test
    fun unknownEventIsSkippedAndTheCursorMoves() {
        assertEquals(ApplyOutcome.APPLIED, apply(listOf(Make.event(11, EventPayload.Unknown("server.future_thing"), null))))
        assertEquals(99L, store.cursor())
    }

    @Test
    fun aiMemoryChangedIsNotStoredAndTheCursorMoves() {
        assertEquals(ApplyOutcome.APPLIED, apply(listOf(Make.event(11, EventPayload.AiMemoryChanged("g"), "g")), cursor = 11))
        assertEquals(11L, store.cursor())
    }

    @Test
    fun publicGroupsChangedIsNotStoredAndTheCursorMoves() {
        assertEquals(ApplyOutcome.APPLIED, apply(listOf(Make.event(11, EventPayload.PublicGroupsChanged, null)), cursor = 11))
        assertEquals(11L, store.cursor())
    }

    @Test
    fun messageNewForMyPendingSendReplacesItInsteadOfDuplicating() {
        val clientId = store.enqueueText("g", "Salut", replyToId = null, authorId = Make.ME)
        val echoed = Make.message("m2", "g", seq = 2, author = Make.ME, body = "Salut", clientId = clientId)
        assertEquals(ApplyOutcome.APPLIED, apply(listOf(Make.event(11, EventPayload.MessageNew(echoed), "g"))))
        assertEquals(listOf("m2"), store.db.read { it.strings("SELECT id FROM messages WHERE clientId = ?", clientId) })
        assertEquals(DeliveryStatus.SENT, store.message("m2")?.status)
        assertEquals(0L, count("outbox"))
    }

    @Test
    fun messageUpdatedForUnknownMessageIsIgnored() {
        val old = Make.message("ancient", "g", seq = 0, body = "")
        assertEquals(ApplyOutcome.APPLIED, apply(listOf(Make.event(11, EventPayload.MessageUpdated(old), "g"))))
        assertNull(store.message("ancient"))
        assertEquals(99L, store.cursor())
    }

    @Test
    fun messageUpdatedAddsThenRemovesTheLinkPreview() {
        val preview = LinkPreviewDto(
            url = "https://www.exemple.fr/article", siteName = "Exemple", title = "Titre", description = null,
            imageMediaId = "img", imageWidth = 1200, imageHeight = 630,
        )
        val withPreview = Make.message("m1", "g", seq = 1, body = "https://www.exemple.fr/article").copy(linkPreview = preview)
        apply(listOf(Make.event(11, EventPayload.MessageUpdated(withPreview), "g")))
        assertEquals(preview, store.message("m1")?.linkPreview)
        val without = withPreview.copy(body = "plus de lien", linkPreview = null)
        apply(listOf(Make.event(12, EventPayload.MessageUpdated(without), "g")))
        assertNull(store.message("m1")?.linkPreview)
    }

    @Test
    fun messageUpdatedTombstonesKnownMessage() {
        val deleted = Make.message("m1", "g", seq = 1, body = "", deletedAt = Make.t0)
        apply(listOf(Make.event(11, EventPayload.MessageUpdated(deleted), "g")))
        assertEquals(true, store.message("m1")?.isDeleted)
        assertEquals("", store.message("m1")?.body)
    }

    @Test
    fun eventForUnknownConversationAsksForFullResyncAndWritesNothing() {
        val events = listOf(
            Make.event(11, EventPayload.MessageNew(Make.message("m2", "g", seq = 2)), "g"),
            Make.event(12, EventPayload.MessageNew(Make.message("x1", "unknown", seq = 1)), "unknown"),
        )
        assertEquals(ApplyOutcome.NEEDS_FULL_RESYNC, apply(events))
        assertNull("the whole batch is rolled back", store.message("m2"))
        assertEquals("cursor untouched", 10L, store.cursor())
    }

    @Test
    fun eventsBeforeTheBundleOfAConversationIJoinedAreSkipped() {
        val bundle = ConversationBundle(
            conversation = Make.conversation("h", lastSeq = 1),
            members = listOf(Make.member("h", Make.ME), Make.member("h", "tom")),
            messages = listOf(Make.message("h1", "h", seq = 1)),
            reactions = emptyList(),
        )
        val events = listOf(
            Make.event(11, EventPayload.MessageNew(Make.message("h1", "h", seq = 1)), "h"),
            Make.event(12, EventPayload.MemberAdded(MemberAddedPayload("h", Make.member("h", Make.ME), Make.user(Make.ME, "Moi"))), "h"),
            Make.event(13, EventPayload.ConversationUpdated(bundle), "h"),
        )
        assertEquals(ApplyOutcome.APPLIED, apply(events))
        assertEquals(1L, store.message("h1")?.seq)
    }

    @Test
    fun memberRemovedForMeDeletesTheConversationLocally() {
        store.enqueueText("g", "trop tard", replyToId = null, authorId = Make.ME)
        apply(listOf(Make.event(11, EventPayload.MemberRemoved(MemberRemovedPayload("g", Make.ME)), "g")))
        assertEquals(0L, count("conversations"))
        assertEquals(0L, count("messages"))
        assertEquals(0L, count("members"))
        assertEquals(0L, count("outbox"))
    }

    /** « Marquer comme non lu » on another device comes as `member.updated`, set then cleared; a bundle carries it too. */
    @Test
    fun memberUpdatedSetsAndClearsMyMark() {
        fun marked() = store.db.read { Queries.conversationList(it, Make.ME) }.single().markedUnread
        val mine = Make.member("g", Make.ME, role = "admin").copy(markedUnread = true)
        apply(listOf(Make.event(11, EventPayload.MemberUpdated(MemberUpdatedPayload("g", mine)), "g")))
        assertTrue(marked())
        assertEquals("my read position does not move", 0L, store.lastReadSeq("g", Make.ME))
        apply(listOf(Make.event(12, EventPayload.MemberUpdated(MemberUpdatedPayload("g", mine.copy(markedUnread = false))), "g")))
        assertFalse(marked())
        val bundle = ConversationBundle(Make.conversation("g", lastSeq = 1), members = listOf(mine, Make.member("g", "tom")))
        apply(listOf(Make.event(13, EventPayload.ConversationUpdated(bundle), "g")))
        assertTrue(marked())
    }

    @Test
    fun readUpdatedNeverGoesBackwards() {
        apply(
            listOf(
                Make.event(11, EventPayload.ReadUpdated(ReadPayload("g", "tom", 5)), "g"),
                Make.event(12, EventPayload.ReadUpdated(ReadPayload("g", "tom", 3)), "g"),
            ),
        )
        assertEquals(5L, store.lastReadSeq("g", "tom"))
    }

    @Test
    fun reactionsSetAndUnset() {
        val payload = ReactionPayload("g", "m1", "tom", "❤️")
        apply(listOf(Make.event(11, EventPayload.ReactionSet(payload), "g"), Make.event(12, EventPayload.ReactionSet(payload), "g")))
        assertEquals(1L, count("reactions"))
        apply(listOf(Make.event(13, EventPayload.ReactionUnset(payload), "g")))
        assertEquals(0L, count("reactions"))
    }
}

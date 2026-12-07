package com.riento.bije.kit.store

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.SyncResponse
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import java.io.File

@RunWith(RobolectricTestRunner::class)
class StoreSnapshotTest {
    private val store = Store.inMemory()

    private fun count(table: String) = store.db.read { it.longOf("SELECT COUNT(*) FROM $table") }

    @Test
    fun fixtureSnapshotLandsInTables() {
        val snapshot = Fixture.decode<SyncResponse>("sync_snapshot").snapshot!!
        store.applySnapshot(snapshot, cursor = 57)
        assertEquals(57L, store.cursor())
        assertEquals(3L, count("users"))
        assertEquals(2L, count("conversations"))
        assertEquals(5L, count("members"))
        assertEquals("nobody marked a conversation unread", 0L, store.db.read { it.longOf("SELECT COUNT(*) FROM members WHERE markedUnread <> 0") })
        assertEquals(3L, count("messages"))
        assertEquals(1L, count("reactions"))
        val deleted = store.message("a0000000-0000-4000-8000-000000000003")!!
        assertTrue(deleted.isDeleted)
        assertEquals(DeliveryStatus.SENT, deleted.status)
    }

    @Test
    fun metaRoundTripAndDefaultCursor() {
        assertEquals(0L, store.cursor())
        store.setMeta(MetaKey.ME_USER_ID, "me")
        assertEquals("me", store.meta(MetaKey.ME_USER_ID))
        store.setMeta(MetaKey.ME_USER_ID, null)
        assertNull(store.meta(MetaKey.ME_USER_ID))
    }

    @Test
    fun secondSnapshotKeepsOlderCachedHistoryAndDropsLeftConversations() {
        val base = Make.snapshot(messages = (1L..3L).map { Make.message("m$it", "g", seq = it) })
        val first = base.copy(
            conversations = base.conversations + Make.conversation("old"),
            members = base.members + Make.member("old", Make.ME),
            messages = base.messages + Make.message("o1", "old", seq = 1),
        )
        store.applySnapshot(first, cursor = 10)
        // The server only serves the last 50; here it sends m3 only, and "old" is gone.
        store.applySnapshot(Make.snapshot(messages = listOf(Make.message("m3", "g", seq = 3, body = "edited"))), cursor = 20)
        assertEquals(listOf("m1", "m2", "m3"), store.db.read { it.strings("SELECT id FROM messages WHERE conversationId = 'g' ORDER BY seq") })
        assertEquals("edited", store.message("m3")?.body)
        assertNull(store.conversation("old"))
        assertEquals(0L, store.db.read { it.longOf("SELECT COUNT(*) FROM members WHERE conversationId = 'old'") })
        assertEquals(20L, store.cursor())
    }

    /**
     * Several AI personas answer one message with the same `client_id`: each row keeps its own
     * identity (duplicate LazyColumn keys crash the app).
     */
    @Test
    fun repliesSharingAClientIdKeepDistinctIdentities() {
        val replies = listOf(
            Make.message("r1", "g", seq = 2, author = "iada", clientId = "ai-reply-t1"),
            Make.message("r2", "g", seq = 3, author = "iavener", clientId = "ai-reply-t1"),
        )
        store.applySnapshot(Make.snapshot(messages = replies), cursor = 5)
        val ids = store.db.read { it.all("SELECT * FROM messages", map = MessageRecord::from) }.map { it.stableId }
        assertEquals(2, ids.toSet().size)
    }

    @Test
    fun purgeMirrorKeepsUnsentMessagesAndOutbox() {
        store.applySnapshot(Make.snapshot(messages = listOf(Make.message("m1", "g", seq = 1))), cursor = 5)
        store.setMeta(MetaKey.ME_USER_ID, Make.ME)
        val clientId = store.enqueueText("g", "pas encore parti", replyToId = null, authorId = Make.ME)
        store.purgeMirror()
        assertEquals(0L, store.cursor())
        assertEquals(Make.ME, store.meta(MetaKey.ME_USER_ID))
        assertEquals(0L, count("conversations"))
        assertEquals(listOf(clientId), store.db.read { it.strings("SELECT clientId FROM messages") })
        assertEquals(1L, count("outbox"))
    }

    @Test
    fun wipeAllKeepsOnlyServerUrl() {
        store.applySnapshot(Make.snapshot(messages = listOf(Make.message("m1", "g", seq = 1))), cursor = 5)
        store.setMeta(MetaKey.SERVER_URL, "https://bije.pariente.org")
        store.setMeta(MetaKey.ME_USER_ID, Make.ME)
        store.enqueueText("g", "x", replyToId = null, authorId = Make.ME)
        store.wipeAll()
        assertEquals("https://bije.pariente.org", store.meta(MetaKey.SERVER_URL))
        assertNull(store.meta(MetaKey.ME_USER_ID))
        assertEquals(0L, count("messages"))
        assertEquals(0L, count("outbox"))
        assertEquals(0L, count("users"))
    }

    @Test
    fun writesWithAStaleGenerationAreRefused() {
        val generation = store.generation
        store.wipeAll()
        try {
            store.applySnapshot(Make.snapshot(), cursor = 5, generation = generation)
            throw AssertionError("expected StoreWipedException")
        } catch (_: StoreWipedException) {
        }
        assertEquals(0L, count("conversations"))
    }

    @Test
    fun serverMessageReplacesPendingRowAndReadSeqNeverDecreases() {
        store.applySnapshot(Make.snapshot(), cursor = 1)
        val clientId = store.enqueueText("g", "yo", replyToId = null, authorId = Make.ME)
        assertEquals(clientId, store.nextPendingOutboxItem()?.clientId)
        store.completeOutbox(clientId, Make.message("s1", "g", seq = 1, author = Make.ME, body = "yo", clientId = clientId))
        val rows = store.db.read { it.all("SELECT * FROM messages", map = MessageRecord::from) }
        assertEquals(listOf("s1"), rows.map { it.id })
        assertEquals("${Make.ME}:$clientId", rows.first().stableId)
        assertEquals(DeliveryStatus.SENT, rows.first().status)
        assertEquals(0L, count("outbox"))
        assertEquals(1L, store.conversation("g")?.lastSeq)
        store.setRead("g", Make.ME, 5)
        store.setRead("g", Make.ME, 3)
        assertEquals(5L, store.lastReadSeq("g", Make.ME))
    }

    /** « Marquer comme non lu »: stored with the snapshot, set at once, cleared by my next read even when it moves nothing. */
    @Test
    fun markedUnreadComesWithTheSnapshotAndGoesWithMyNextRead() {
        val base = Make.snapshot(lastSeq = 4, myLastRead = 4)
        store.applySnapshot(base.copy(members = base.members.map { if (it.userId == Make.ME) it.copy(markedUnread = true) else it }), cursor = 1)
        fun marked(user: String = Make.ME) = store.db.read { it.longOf("SELECT markedUnread FROM members WHERE conversationId = 'g' AND userId = ?", user) } == 1L
        assertTrue(marked())
        assertFalse("tom's row keeps its own value", marked("tom"))
        store.setRead("g", Make.ME, 2)
        assertFalse(marked())
        assertEquals("the position never goes back", 4L, store.lastReadSeq("g", Make.ME))
        store.setMarkedUnread("g", Make.ME, true)
        assertTrue(marked())
        assertEquals(4L, store.lastReadSeq("g", Make.ME))
        store.setMarkedUnread("g", Make.ME, false)
        assertFalse(marked())
    }

    @Test
    fun uploadedPhotoKeepsBytesAndShowsMediaUntilAcknowledged() {
        store.applySnapshot(Make.snapshot(), cursor = 1)
        val jpeg = byteArrayOf(1, 2, 3)
        val clientId = store.enqueueImage("g", jpeg, caption = "", replyToId = null, authorId = Make.ME)
        store.setOutboxMedia(clientId, "media1")
        assertArrayEquals(jpeg, store.pendingImageData(clientId))
        val row = store.message(MessageRecord.localId(clientId))!!
        assertEquals("media1", row.mediaId)
        assertEquals(DeliveryStatus.PENDING, row.status)
        assertEquals("media1", store.outboxItem(clientId)?.mediaId)
        store.completeOutbox(clientId, Make.message("s1", "g", seq = 1, author = Make.ME, clientId = clientId))
        assertNull(store.pendingImageData(clientId))
        assertEquals(0L, count("outbox"))
    }

    @Test
    fun onDiskStoreSurvivesReopen() {
        val context = RuntimeEnvironment.getApplication()
        val name = "bije-test-${System.nanoTime()}.sqlite"
        Store.onDisk(context, name).setMeta(MetaKey.CURSOR, "42")
        assertEquals(42L, Store.onDisk(context, name).cursor())
        File(context.getDatabasePath(name).path).delete()
    }
}

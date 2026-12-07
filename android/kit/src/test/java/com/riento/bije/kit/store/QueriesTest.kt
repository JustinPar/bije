package com.riento.bije.kit.store

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BotUser
import com.riento.bije.kit.model.SystemUser
import com.riento.bije.kit.model.ConversationBundle
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.ReactionDto
import com.riento.bije.kit.model.ReadPayload
import com.riento.bije.kit.model.Visibility
import com.riento.bije.kit.presentation.ConversationKind
import com.riento.bije.kit.presentation.MessageText
import com.riento.bije.kit.presentation.ReadBy
import com.riento.bije.kit.presentation.ReadNotifications
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class QueriesTest {
    private val store = Store.inMemory()

    private fun page(limit: Int = 50) = store.db.read { Queries.messagePage(it, conversationId = "g", me = Make.ME, limit = limit) }

    @Test
    fun newestFirstIndexLocatesCachedMessagesInPageOrder() {
        store.applySnapshot(Make.snapshot(messages = (1L..120L).map { Make.message("m$it", "g", seq = it) }), cursor = 5)
        store.enqueueText("g", "en cours", replyToId = null, authorId = Make.ME)
        store.db.read { db ->
            assertEquals("the pending send comes first", 1, Queries.newestFirstIndex(db, "g", "m120"))
            assertEquals(120, Queries.newestFirstIndex(db, "g", "m1"))
            assertNull(Queries.newestFirstIndex(db, "g", "absent"))
            assertNull("a message of another conversation", Queries.newestFirstIndex(db, "other", "m1"))
        }
        val page = page(limit = 150)
        assertEquals("m1", page[120].message.id)
        assertEquals("m120", page[1].message.id)
    }

    /**
     * Review Focus 4: the device clock is wrong (an hour behind, or ahead); order must follow seq,
     * with unacknowledged sends after every server message, in the order they were typed.
     */
    @Test
    fun orderFollowsSeqAndLocalOrderNeverTheDeviceClock() {
        store.applySnapshot(
            Make.snapshot(messages = listOf(
                Make.message("s1", "g", seq = 1, createdAt = Make.t0),
                Make.message("s2", "g", seq = 2, createdAt = Make.t0.plusSeconds(60)),
            )),
            cursor = 5,
        )
        val early = store.enqueueText("g", "premier", replyToId = null, authorId = Make.ME, now = Make.t0.minusSeconds(3600)) // clock 1 h behind
        val late = store.enqueueText("g", "second", replyToId = null, authorId = Make.ME, now = Make.t0.minusSeconds(7200)) // and going backwards
        assertEquals(listOf("${Make.ME}:$late", "${Make.ME}:$early", "s2", "s1"), page().map { it.id })

        // Tom's message reaches the server first (seq 3), then mine is acknowledged (seq 4).
        store.applyEvents(
            listOf(Make.event(6, EventPayload.MessageNew(Make.message("s3", "g", seq = 3, createdAt = Make.t0.plusSeconds(9999))), "g")),
            cursor = 6, me = Make.ME,
        )
        assertEquals("pending stay at the bottom", listOf("${Make.ME}:$late", "${Make.ME}:$early", "s3", "s2", "s1"), page().map { it.id })
        store.completeOutbox(early, Make.message("s4", "g", seq = 4, author = Make.ME, body = "premier", clientId = early, createdAt = Make.t0))
        assertEquals(listOf("local:$late", "s4", "s3", "s2", "s1"), page().map { it.message.id })
        assertEquals("stable identity survives the acknowledgement", "${Make.ME}:$early", page()[1].id)
    }

    @Test
    fun pageLimitAndReplyAndReactions() {
        val messages = (1L..60L).map { Make.message("m$it", "g", seq = it) } +
            Make.message("r", "g", seq = 61, author = Make.ME, body = "oui", replyTo = "m60")
        val snapshot = Make.snapshot(messages = messages).copy(
            reactions = listOf(
                ReactionDto("r", "tom", "👍", Make.t0),
                ReactionDto("r", Make.ME, "👍", Make.t0.plusSeconds(1)),
                ReactionDto("r", "tom", "😂", Make.t0.plusSeconds(2)),
            ),
        )
        store.applySnapshot(snapshot, cursor = 5)
        val rows = page(limit = 50)
        assertEquals(50, rows.size)
        assertEquals("r", rows.first().id)
        assertTrue(rows.first().isMine)
        assertEquals(ReplyPreview("m60", "Tom", "hello"), rows.first().reply)
        val reactions = rows.first().reactions
        assertEquals(listOf("👍", "😂"), reactions.map { it.emoji })
        assertEquals(listOf(true, false), reactions.map { it.includesMe })
        assertEquals(listOf(Make.ME, "tom"), reactions[0].reactors.map { it.userId })
        assertEquals(listOf(Make.t0.plusSeconds(1), Make.t0), reactions[0].reactors.map { it.reactedAt })
        assertEquals("reactors resolved from the users table", listOf("Tom"), reactions[1].reactors.map { it.user?.displayName })
        assertEquals(61, page(limit = 100).size)
    }

    @Test
    fun readReceiptsCountOtherHumansOnly() {
        val base = Make.snapshot(messages = listOf(
            Make.message("a", "g", seq = 1, author = Make.ME),
            Make.message("b", "g", seq = 2, author = Make.ME),
            Make.message("c", "g", seq = 3),
        ))
        val snapshot = base.copy(
            users = base.users + Make.user("lea", "Léa"),
            members = base.members.mapIndexed { i, m -> if (i == 1) m.copy(lastReadSeq = 1) else m } + // tom
                listOf(Make.member("g", "lea", lastReadSeq = 2), Make.member("g", BotUser.ID, lastReadSeq = 0)),
        )
        store.applySnapshot(snapshot, cursor = 5)
        val receipts = page().associate { it.id to it.receipt }
        assertEquals("the bot does not count", ReadReceipt(2, 2), receipts["a"])
        assertEquals(true, receipts["a"]?.readByAll)
        assertEquals(ReadReceipt(1, 2), receipts["b"])
        assertTrue("no receipt on other people's messages", receipts.containsKey("c") && receipts["c"] == null)
    }

    /** « Qui a lu » rule: someone who joined after the message is neither a reader nor in its audience. */
    @Test
    fun readReceiptsLeaveOutMembersWhoJoinedAfterTheMessage() {
        val base = Make.snapshot(messages = listOf(
            Make.message("a", "g", seq = 1, author = Make.ME), // t0 + 1 min
            Make.message("b", "g", seq = 2, author = Make.ME), // t0 + 2 min
        ))
        // Léa joined between the two; the server started her at the end, past both.
        val snapshot = base.copy(
            users = base.users + Make.user("lea", "Léa"),
            members = base.members + Make.member("g", "lea", lastReadSeq = 2).copy(joinedAt = Make.t0.plusSeconds(90)),
        )
        store.applySnapshot(snapshot, cursor = 5)
        val receipts = page().associate { it.id to it.receipt }
        assertEquals("only Tom, who has not read it", ReadReceipt(0, 1), receipts["a"])
        assertEquals(ReadReceipt(1, 2), receipts["b"])
    }

    /** The « Qui a lu » sheet reads the members of the observed details: a read that arrives moves the reader. */
    @Test
    fun readByFollowsTheReadPositions() {
        store.applySnapshot(Make.snapshot(messages = listOf(Make.message("a", "g", seq = 1, author = Make.ME))), cursor = 5)
        fun readBy(): ReadBy {
            val message = page().single().message
            val members = store.db.read { Queries.conversationDetails(it, "g", Make.ME) }!!.members
            return ReadBy.of(members, message.authorId, message.seq!!, message.createdAt, Make.ME)
        }
        assertEquals(listOf("tom"), readBy().unread.map { it.id })
        assertTrue(readBy().read.isEmpty())
        store.applyEvents(listOf(Make.event(6, EventPayload.ReadUpdated(ReadPayload("g", "tom", 1)), "g")), cursor = 6, me = Make.ME)
        assertEquals(listOf("tom"), readBy().read.map { it.id })
        assertTrue(readBy().unread.isEmpty())
        assertEquals("the receipt agrees", ReadReceipt(1, 1), page().single().receipt)
    }

    /** #261: Tom's nickname names him in the bubbles, the replies and the list; someone who left keeps the real name. */
    @Test
    fun nicknamesNameCurrentMembersOnly() {
        val messages = listOf(
            Make.message("m1", "g", seq = 1),
            Make.message("m2", "g", seq = 2, author = "ana"),
            Make.message("m3", "g", seq = 3, author = Make.ME, replyTo = "m1"),
            Make.message("m4", "g", seq = 4),
        )
        val base = Make.snapshot(messages = messages)
        store.applySnapshot(
            base.copy(
                users = base.users + Make.user("ana", "Ana"),
                members = base.members.map { if (it.userId == "tom") it.copy(nickname = "Le Baron", title = "Mec incroyable") else it },
            ),
            cursor = 5,
        )
        val rows = page().associateBy { it.message.id }
        assertEquals("Le Baron @Tom", rows.getValue("m1").authorText)
        assertEquals("Mec incroyable", rows.getValue("m1").authorName?.title)
        assertEquals("Ana left: her real name alone", "Ana", rows.getValue("m2").authorText)
        assertNull(rows.getValue("m2").authorName)
        assertEquals("Le Baron @Tom", rows.getValue("m3").reply?.authorName)
        val item = store.db.read { Queries.conversationList(it, me = Make.ME, now = Make.t0) }.single()
        assertEquals("Le Baron @Tom", item.lastMessage?.authorName)
    }

    /** « Toi » (spec 2026-10-24-self-conversation-design): a direct conversation where I am alone, with my avatar. */
    @Test
    fun theConversationWithMyselfIsToiWithMyAvatar() {
        val base = Make.snapshot()
        val snapshot = base.copy(
            users = base.users.map { if (it.id == Make.ME) it.copy(avatarMediaId = "my-photo") else it },
            conversations = base.conversations + Make.conversation("self", kind = "direct"),
            members = base.members + Make.member("self", Make.ME),
        )
        store.applySnapshot(snapshot, cursor = 5)
        val item = store.db.read { Queries.conversationList(it, me = Make.ME) }.single { it.id == "self" }
        assertEquals("Toi", item.title)
        assertEquals("my-photo", item.avatarMediaId)
        val details = store.db.read { Queries.conversationDetails(it, "self", Make.ME) }!!
        assertEquals("Toi", details.title)
        assertTrue(details.isSelf)
        assertFalse("a group where I am not alone", store.db.read { Queries.conversationDetails(it, "g", Make.ME) }!!.isSelf)
    }

    @Test
    fun conversationListUnreadPreviewAndSorting() {
        val base = Make.snapshot(messages = listOf(Make.message("m1", "g", seq = 1), Make.message("m2", "g", seq = 2)), myLastRead = 1)
        val snapshot = base.copy(
            conversations = base.conversations + Make.conversation("d", kind = "direct", lastSeq = 0, createdAt = Make.t0.minusSeconds(10)),
            members = base.members + listOf(Make.member("d", Make.ME, mutedUntil = Make.t0.plusSeconds(10_000_000)), Make.member("d", "tom")),
        )
        store.applySnapshot(snapshot, cursor = 5)
        val items = store.db.read { Queries.conversationList(it, me = Make.ME, now = Make.t0) }
        assertEquals(listOf("g", "d"), items.map { it.id })
        assertEquals(1L, items[0].unreadCount)
        assertEquals("Groupe", items[0].title)
        assertEquals("hello", items[0].lastMessage?.text)
        assertEquals("Tom", items[0].lastMessage?.authorName)
        assertEquals("a direct conversation is named after the other person", "Tom", items[1].title)
        assertTrue(items[1].isMuted)
        assertNull(items[1].lastMessage)
        assertEquals(1, store.totalUnread(me = Make.ME))
        val positions = store.readPositions(me = Make.ME)
        assertEquals(ReadNotifications.Position(lastReadSeq = 1, lastSeq = 2), positions["g"])
        assertEquals(0L, positions["d"]?.lastSeq)
    }

    /** #15: the list and the details tell a direct message, a private group and a public group apart. */
    @Test
    fun conversationKindFollowsTheVisibility() {
        val base = Make.snapshot()
        val snapshot = base.copy(
            conversations = base.conversations + Make.conversation("p").copy(visibility = Visibility.PUBLIC) + Make.conversation("d", kind = "direct"),
            members = base.members + listOf(Make.member("p", Make.ME), Make.member("d", Make.ME), Make.member("d", "tom")),
        )
        store.applySnapshot(snapshot, cursor = 5)
        fun kinds() = store.db.read { Queries.conversationList(it, me = Make.ME) }.associate { it.id to it.kind }
        assertEquals(mapOf("g" to ConversationKind.PrivateGroup, "p" to ConversationKind.PublicGroup, "d" to ConversationKind.Direct), kinds())
        assertEquals(ConversationKind.PublicGroup, store.db.read { Queries.conversationDetails(it, conversationId = "p", me = Make.ME) }?.kind)

        // An admin makes it private again: `conversation.updated` carries the new visibility.
        store.applyEvents(listOf(Make.event(6, EventPayload.ConversationUpdated(ConversationBundle(Make.conversation("p"))), "p")), cursor = 6, me = Make.ME)
        assertEquals(Visibility.PRIVATE, store.conversation("p")?.visibility)
        assertEquals(ConversationKind.PrivateGroup, kinds()["p"])
    }

    /** « Marquer comme non lu »: the list item carries my own mark; the badge counts 1 for it only while nothing is unread. */
    @Test
    fun conversationListCarriesMyMarkAndTheBadgeCountsIt() {
        val base = Make.snapshot(messages = listOf(Make.message("m1", "g", seq = 1)), myLastRead = 1)
        fun mark(member: com.riento.bije.kit.model.MemberDto) = member.copy(markedUnread = true)
        val snapshot = base.copy(
            conversations = base.conversations + Make.conversation("h", lastSeq = 3) + Make.conversation("i", lastSeq = 2),
            // g: only tom marked it. h: marked, 2 unread. i: marked, all read.
            members = base.members.map { if (it.userId == "tom") mark(it) else it } +
                listOf(mark(Make.member("h", Make.ME, lastReadSeq = 1)), Make.member("h", "tom")) +
                listOf(mark(Make.member("i", Make.ME, lastReadSeq = 2)), Make.member("i", "tom")),
        )
        store.applySnapshot(snapshot, cursor = 5)
        fun items() = store.db.read { Queries.conversationList(it, me = Make.ME) }.associateBy { it.id }
        assertFalse("someone else's mark is not mine", items().getValue("g").markedUnread)
        assertTrue(items().getValue("h").markedUnread)
        assertEquals(2L, items().getValue("h").unreadCount)
        assertTrue(items().getValue("i").markedUnread)
        assertEquals(0L, items().getValue("i").unreadCount)
        assertEquals("2 unread in h, 1 for the mark of i", 3, store.totalUnread(me = Make.ME))
        store.setRead("i", Make.ME, 2)
        assertFalse(items().getValue("i").markedUnread)
        assertEquals(2, store.totalUnread(me = Make.ME))
    }

    @Test
    fun deletedAndPhotoPreviews() {
        assertEquals("Message supprimé", Queries.previewText(kind = "text", body = "", deleted = true))
        assertEquals("📷 Photo", Queries.previewText(kind = "image", body = "", deleted = false))
        assertEquals("📷 La plage", Queries.previewText(kind = "image", body = "La plage", deleted = false))
    }

    @Test
    fun detailsAndDirectory() {
        store.applySnapshot(Make.snapshot(lastSeq = 12, myLastRead = 2), cursor = 5)
        val details = store.db.read { Queries.conversationDetails(it, conversationId = "g", me = Make.ME) }!!
        assertTrue(details.amAdmin)
        assertEquals(10L, details.unreadCount)
        assertEquals("admins first", listOf("Moi", "Tom"), details.members.map { it.displayName })
        val directory = store.db.read { Queries.directory(it, me = Make.ME) }
        assertEquals(listOf("ia", "Tom"), directory.map { it.displayName })
        val unread = store.db.read { Queries.unreadCount(it, conversationId = "g", me = Make.ME) }
        assertEquals("same rule as the details", details.unreadCount, unread)
        assertNull(store.db.read { Queries.unreadCount(it, conversationId = "nope", me = Make.ME) })
    }

    /** The AI personas sit right after « ia », before people (spec 2026-10-12-ai-personas-design.md). */
    @Test
    fun directoryListsTheAiPersonasFirst() {
        val snapshot = Make.snapshot()
        val personas = listOf(Make.user("alice", "Alice"), Make.user("iavener-id", "iavener", kind = "bot"), Make.user("iada-id", "iada", kind = "bot"))
        store.applySnapshot(snapshot.copy(users = snapshot.users + personas), cursor = 5)
        val directory = store.db.read { Queries.directory(it, me = Make.ME) }
        assertEquals(listOf("ia", "iada", "iavener", "Alice", "Tom"), directory.map { it.displayName })
    }

    /** #213: the system account « bije_app » is never offered (pickers, people search), its messages keep their author. */
    @Test
    fun systemAccountLeavesTheDirectoryButKeepsItsMessages() {
        val snapshot = Make.snapshot(listOf(Make.message("m1", "g", 1, author = SystemUser.ID)))
        store.applySnapshot(snapshot.copy(users = snapshot.users + Make.user(SystemUser.ID, "bije_app", kind = "system")), cursor = 5)
        assertTrue(store.user(SystemUser.ID)!!.isSystem)
        assertFalse(store.user(SystemUser.ID)!!.isBot)
        assertEquals(listOf("ia", "Tom"), store.db.read { Queries.directory(it, me = Make.ME) }.map { it.displayName })
        assertEquals(listOf("ia", "Tom"), store.db.read { Queries.searchContext(it, me = Make.ME) }.directory.map { it.displayName })
        assertEquals("bije_app", page().single().author?.displayName)
    }

    /** #86: a deleted account is never offered (new conversation, add member, people search), its messages keep their author. */
    @Test
    fun deletedAccountsLeaveTheDirectoryButKeepTheirMessages() {
        store.applySnapshot(Make.snapshot(listOf(Make.message("m1", "g", 1, author = "tom"))), cursor = 5)
        val gone = Make.user("tom", "Compte supprimé").copy(deleted = true)
        store.applyEvents(listOf(Make.event(6, EventPayload.UserUpdated(gone), null)), cursor = 6, me = Make.ME)
        assertTrue(store.user("tom")!!.deleted)
        assertFalse(store.user(Make.ME)!!.deleted)
        assertEquals(listOf("ia"), store.db.read { Queries.directory(it, me = Make.ME) }.map { it.displayName })
        assertEquals(listOf("ia"), store.db.read { Queries.searchContext(it, me = Make.ME) }.directory.map { it.displayName })
        assertEquals("Compte supprimé", page().single().author?.displayName)
    }

    /** R4: a pending photo carries its local JPEG in the page, and loses it once acknowledged. */
    @Test
    fun pendingImageBytesComeWithThePage() {
        store.applySnapshot(Make.snapshot(messages = listOf(Make.message("s1", "g", seq = 1))), cursor = 5)
        val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0x01)
        val image = store.enqueueImage("g", jpeg, caption = "", replyToId = null, authorId = Make.ME)
        val text = store.enqueueText("g", "yo", replyToId = null, authorId = Make.ME)
        val rows = page()
        assertEquals(listOf("${Make.ME}:$text", "${Make.ME}:$image", "s1"), rows.map { it.id })
        assertNull(rows[0].pendingImage)
        assertArrayEquals(jpeg, rows[1].pendingImage)
        assertNull(rows[2].pendingImage)
        store.completeOutbox(image, Make.message("s2", "g", seq = 2, author = Make.ME, body = "", clientId = image))
        assertNull(page().first { it.id == "${Make.ME}:$image" }.pendingImage)
    }

    /** The page is served by the (conversationId, seq, localOrder) index, without a sort step. */
    @Test
    fun pageQueriesUseTheMessageIndex() {
        store.db.read { db ->
            for (sql in listOf(
                "SELECT * FROM messages WHERE conversationId = 'g' AND seq IS NULL ORDER BY localOrder DESC LIMIT 5",
                "SELECT * FROM messages WHERE conversationId = 'g' AND seq IS NOT NULL ORDER BY seq DESC LIMIT 5",
            )) {
                val plan = db.all("EXPLAIN QUERY PLAN $sql") { it.str("detail") }.joinToString(" | ")
                assertTrue(plan, plan.contains("messages_by_conversation"))
                assertFalse(plan, plan.contains("TEMP B-TREE"))
            }
        }
    }

    @Test
    fun systemLineInTheListHasNoAuthorPrefix() {
        val line = Make.message("s1", "g", seq = 2, author = Make.ME, body = "Moi a rejoint la conversation", kind = "system")
        store.applySnapshot(Make.snapshot(messages = listOf(Make.message("m1", "g", seq = 1), line)), cursor = 5)
        val item = store.db.read { Queries.conversationList(it, me = Make.ME) }.first()
        val preview = item.lastMessage!!
        assertFalse(preview.isMine)
        assertNull(preview.authorName)
        assertEquals("Moi a rejoint la conversation", MessageText.listPreview(preview, isGroup = true))
    }

    @Test
    fun latestSeqAndUser() {
        store.applySnapshot(Make.snapshot(messages = listOf(Make.message("m1", "g", seq = 1), Make.message("m2", "g", seq = 2))), cursor = 5)
        assertEquals(2L, store.db.read { Queries.latestSeq(it, "g") })
        assertNull(store.db.read { Queries.latestSeq(it, "nope") })
        assertEquals("Tom", store.db.read { Queries.user(it, "tom") }?.displayName)
    }

    /** Not in BijeKit (GRDB observations live in the views): the flows re-read after each write. */
    @Test
    fun flowsFollowTheStore() = runBlocking {
        store.applySnapshot(Make.snapshot(messages = listOf(Make.message("m1", "g", seq = 1))), cursor = 5)
        assertEquals(1, store.observeTotalUnread(Make.ME).first())
        assertEquals(listOf("m1"), store.observeMessagePage("g", Make.ME, limit = 50).first().map { it.id })
        store.applyEvents(listOf(Make.event(6, EventPayload.MessageNew(Make.message("m2", "g", seq = 2)), "g")), cursor = 6, me = Make.ME)
        assertEquals(2, store.observeTotalUnread(Make.ME).first())
        assertEquals(listOf("m2", "m1"), store.observeMessagePage("g", Make.ME, limit = 50).first().map { it.id })
        assertEquals(listOf("g"), store.observeConversationList(Make.ME).first().map { it.id })
        assertEquals("Groupe", store.observeConversationDetails("g", Make.ME).first()?.title)
        assertEquals("Tom", store.observeUser("tom").first()?.displayName)
        assertEquals(listOf("ia", "Tom"), store.observeDirectory(Make.ME).first().map { it.displayName })
        assertFalse(store.observeQuickReactionsSupported().first())
        assertEquals(6, store.observeQuickReactions("g").first().emojis.size)
    }
}

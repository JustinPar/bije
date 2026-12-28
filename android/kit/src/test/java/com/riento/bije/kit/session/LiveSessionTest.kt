package com.riento.bije.kit.session

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.Fixture
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.ConversationWithMembers
import com.riento.bije.kit.model.DevicesResponse
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.PublicConversationDto
import com.riento.bije.kit.model.PublicConversationsResponse
import com.riento.bije.kit.model.ReminderDto
import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.kit.model.SummaryResponse
import com.riento.bije.kit.model.SyncResponse
import com.riento.bije.kit.model.Visibility
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.SocketEvent
import com.riento.bije.kit.presentation.ConversationKind
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.waitUntil
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Duration
import java.time.Instant

@RunWith(RobolectricTestRunner::class)
class LiveSessionTest {
    private val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(lastSeq = 12, myLastRead = 0), cursor = 5) }
    private val api = FakeApiClient()
    private val socket = FakeSocketClient()
    private val network = Channel<Boolean>(Channel.UNLIMITED)
    private var live = makeLive()

    private fun makeLive(readInterval: Duration = Duration.ofSeconds(1)) =
        LiveSession(Make.ME, "http://localhost:8080", store, api, InMemoryTokenStore("tok"), socket,
            networkUpdates = network.receiveAsFlow(), readInterval = readInterval)

    @After
    fun tearDown() = live.stop()

    @Test
    fun aPhotoThatCannotBeQueuedIsReportedInsteadOfCrashing() {
        val failures = java.util.Collections.synchronizedList(mutableListOf<Throwable>())
        // Subscribed before the photo is sent: a failure emitted with no subscriber is dropped.
        val collecting = live.scope.launch(start = CoroutineStart.UNDISPATCHED) { live.failures.collect { failures += it } }
        // No outbox table: queueing the photo throws inside the session's coroutine (#288).
        store.db.read { it.execSQL("DROP TABLE outbox") }
        live.sendPhoto(byteArrayOf(1, 2, 3), "", "g", null)
        waitUntil("the failure is reported") { failures.isNotEmpty() }
        collecting.cancel()
        // The session keeps working after it.
        val stillRuns = java.util.concurrent.atomic.AtomicBoolean(false)
        live.scope.launch { stillRuns.set(true) }
        waitUntil("the session scope still runs") { stillRuns.get() }
    }

    /** Android offers in its share sheet the conversations I write to. */
    @Test
    fun anAcceptedSendReportsItsConversation() {
        api.sendHandler = { sent -> Make.message("s1", sent.conversationId, 13, Make.ME, sent.body ?: "", clientId = sent.clientId) }
        val sent = java.util.Collections.synchronizedList(mutableListOf<String>())
        val collecting = live.scope.launch(start = CoroutineStart.UNDISPATCHED) { live.sentTo.collect { sent += it } }
        live.sendText("Salut", "g", null)
        waitUntil("the send is reported") { sent.toList() == listOf("g") }
        collecting.cancel()
    }

    @Test
    fun pokeAndReconnectTriggerSync() {
        live.start()
        waitUntil("start sync") { api.syncSinces.size == 1 }
        socket.emit(SocketEvent.Poke)
        waitUntil("poke sync") { api.syncSinces.size == 2 }
        socket.emit(SocketEvent.Connected)
        waitUntil("reconnect sync") { api.syncSinces.size == 3 }
    }

    @Test
    fun networkComingBackReconnectsAndSyncsOnceDespiteRepeatedValues() {
        live.start()
        waitUntil("start sync") { api.syncSinces.size == 1 }
        listOf(true, true, false, false, true, true).forEach { network.trySend(it) }
        waitUntil("sync after the network came back") { api.syncSinces.size == 2 }
        Thread.sleep(100)
        assertEquals(2, api.syncSinces.size)
        assertEquals(listOf("start", "stop", "start"), socket.log.toList())
    }

    @Test
    fun backgroundClosesSocketAndForegroundReopensAndSyncs() {
        live.start()
        waitUntil("start sync") { api.syncSinces.size == 1 }
        live.enterBackground()
        assertEquals("stop", socket.log.last())
        live.enterForeground()
        assertEquals("start", socket.log.last())
        waitUntil("foreground sync") { api.syncSinces.size == 2 }
    }

    @Test
    fun startedInTheBackgroundOpensTheSocketOnlyOnForeground() {
        live.enterBackground()
        live.start()
        network.trySend(false)
        network.trySend(true)
        Thread.sleep(50)
        assertEquals(emptyList<String>(), socket.log.toList())
        live.enterForeground()
        assertEquals(listOf("start"), socket.log.toList())
    }

    /** A launch for a push (#309): the push syncs on its own, the start's network work waits for the foreground. */
    @Test
    fun startedInTheBackgroundLeavesTheNetworkWorkToTheForeground() {
        api.commandsResult = Result.success(listOf(SlashCommand("rappel", "", "", SlashCommand.SERVER, emptyList())))
        live.enterBackground()
        live.start()
        Thread.sleep(100)
        assertEquals("no start sync", 0, api.syncSinces.size)
        runBlocking { live.handleRemoteNotification() }
        Thread.sleep(50)
        assertEquals("the push's own sync only", 1, api.syncSinces.size)
        assertTrue("no « / » commands", live.commands.value.isEmpty())
        assertFalse("no Bijoux", api.calls.any { it.startsWith("bijoux:") || it == "suggestions" })
        live.enterForeground()
        waitUntil("the start's work in the foreground") {
            live.commands.value.isNotEmpty() && api.calls.contains("suggestions") && api.syncSinces.size >= 2
        }
    }

    /** #308: the one-second ticker (offline banner, typing) stops with the screen and comes back with it. */
    @Test
    fun theTickerRunsInTheForegroundOnly() {
        live.start()
        assertTrue(live.isTicking)
        live.enterBackground()
        assertFalse(live.isTicking)
        live.enterForeground()
        assertTrue(live.isTicking)
        live.stop()
        assertFalse(live.isTicking)
    }

    @Test
    fun startedInTheBackgroundTicksOnlyOnForeground() {
        live.enterBackground()
        live.start()
        assertFalse(live.isTicking)
        live.enterForeground()
        assertTrue(live.isTicking)
    }

    @Test
    fun sendTextQueuesAndFlushes() {
        api.sendHandler = { Make.message("s1", it.conversationId, 13, author = Make.ME, body = it.body ?: "", clientId = it.clientId) }
        live.sendText("  Salut  ", "g", null)
        live.sendText("   ", "g", null)
        waitUntil("sent") { api.sent.size == 1 }
        assertEquals("Salut", api.sent.first().body)
    }

    @Test
    fun sendAndSyncShareTheOutboxSoNothingIsSentTwice() = runBlocking<Unit> {
        api.sendHandler = {
            Thread.sleep(200)
            Make.message("s1", it.conversationId, 13, author = Make.ME, body = it.body ?: "", clientId = it.clientId)
        }
        live.sendText("Salut", "g", null)
        live.syncNow()
        waitUntil("acknowledged") { store.nextPendingOutboxItem() == null }
        Thread.sleep(300)
        assertEquals(1, api.sent.size)
    }

    @Test
    fun summaryOutcomes() = runBlocking<Unit> {
        api.summaryResult = Result.failure(ApiError.Http(400, "bad_request", "nothing to summarize"))
        assertEquals(SummaryOutcome.NothingToSummarize, live.summarize("g"))
        api.summaryResult = Result.failure(ApiError.Http(503, "ai_unavailable", ""))
        assertEquals(SummaryOutcome.AiOffline, live.summarize("g"))
        api.summaryResult = Result.failure(ApiError.Http(504, "ai_timeout", ""))
        assertEquals(SummaryOutcome.TimedOut, live.summarize("g"))
        api.summaryResult = Result.failure(ApiError.Transport("timeout"))
        assertEquals(SummaryOutcome.TimedOut, live.summarize("g"))
        val response = SummaryResponse("Rien de grave.", 1, 12, "m", 12)
        api.summaryResult = Result.success(response)
        assertEquals(SummaryOutcome.Summary(response), live.summarize("g"))
    }

    @Test
    fun revokingThisDeviceEndsTheSession() = runBlocking<Unit> {
        var ended = false
        live.onUnauthorized = { ended = true }
        val devices = Fixture.decode<DevicesResponse>("devices").devices
        live.revoke(devices[1])
        assertFalse(ended)
        live.revoke(devices[0])
        assertTrue(ended)
    }

    @Test
    fun typingFramesAreThrottled() {
        live.userIsTyping("g")
        live.userIsTyping("g")
        assertEquals(listOf("typing:g"), socket.log.filter { it.startsWith("typing") })
    }

    @Test
    fun clockDrivesOfflineBannerAndTypingExpiry() {
        live.start()
        live.connectivity.report(false, Instant.now().minusSeconds(10))
        live.realtime.handle(SocketEvent.Typing("g", "tom"), Instant.now().minusSeconds(10))
        assertFalse(live.realtime.typing.value.isEmpty())
        waitUntil("ticked", timeoutMs = 3000) { live.connectivity.isOffline.value && live.realtime.typing.value.isEmpty() }
        socket.emit(SocketEvent.Connected)
        waitUntil("back online") { !live.connectivity.isOffline.value }
    }

    @Test
    fun failedReadIsReofferedOnForegroundAndReconnect() {
        live = makeLive(Duration.ofMillis(50))
        var failuresLeft = 2
        api.readHandler = { _, seq ->
            if (failuresLeft > 0) {
                failuresLeft -= 1
                throw ApiError.Transport("lost")
            }
            seq
        }
        live.start()
        live.openConversationId = "g"
        live.markSeen("g", 12)
        waitUntil("first attempt") { api.reads.size == 1 }
        live.enterForeground()
        waitUntil("re-offered on foreground") { api.reads.size == 2 }
        socket.emit(SocketEvent.Connected)
        waitUntil("re-offered on reconnect") { api.reads.size == 3 }
        assertEquals(listOf(12L, 12L, 12L), api.reads.map { it.second })
        waitUntil("stored") { store.lastReadSeq("g", Make.ME) == 12L }
    }

    @Test
    fun readsSeenInTheBackgroundAreAllSentBackInTheForeground() {
        live.start()
        live.enterBackground()
        live.openConversationId = "a"
        live.markSeen("a", 7)
        live.openConversationId = "g"
        live.markSeen("g", 12)
        Thread.sleep(80)
        assertTrue("nothing is read in the background", api.reads.isEmpty())
        live.enterForeground()
        waitUntil("both sent back in the foreground") { api.reads.any { it == "a" to 7L } && api.reads.any { it == "g" to 12L } }
    }

    @Test
    fun closedConversationIsNotReoffered() {
        api.readHandler = { _, _ -> throw ApiError.Transport("lost") }
        live.start()
        live.markSeen("g", 12)
        waitUntil("first attempt") { api.reads.size == 1 }
        socket.emit(SocketEvent.Connected)
        waitUntil("reconnect sync") { api.syncSinces.size == 2 }
        Thread.sleep(50)
        assertEquals(1, api.reads.size)
    }

    @Test
    fun stopCancelsPendingReadSends() {
        live = makeLive(Duration.ofMillis(200))
        live.start()
        live.markSeen("g", 5)
        waitUntil("immediate send") { api.reads.size == 1 }
        live.markSeen("g", 6)
        Thread.sleep(20)
        live.stop()
        Thread.sleep(400)
        assertEquals(listOf(5L), api.reads.map { it.second })
    }

    private fun marked() = store.db.read { Queries.conversationList(it, Make.ME) }.single { it.id == "g" }.markedUnread

    /** « Non lu » shows at once without moving the read position; « Lu » sends `PUT …/read` even with nothing new, which clears it. */
    @Test
    fun markUnreadAndReadFromTheList() = runBlocking<Unit> {
        live.markRead("g")
        assertEquals("up to the conversation's last message", listOf("g" to 12L), api.reads)
        assertEquals(12L, store.lastReadSeq("g", Make.ME))
        live.markUnread("g")
        assertTrue(api.calls.contains("unread:g"))
        assertTrue(marked())
        assertEquals("the others still see what I read", 12L, store.lastReadSeq("g", Make.ME))
        live.markRead("g")
        assertEquals("sent although nothing new is read", listOf("g" to 12L, "g" to 12L), api.reads)
        assertFalse(marked())
    }

    @Test
    fun aRefusedMarkChangesNothingAndAnOldServerIsReported() = runBlocking<Unit> {
        api.unreadResult = Result.failure(ApiError.Http(404, "not_found", ""))
        try {
            live.markUnread("g")
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.MarkUnread, e)
        }
        api.unreadResult = Result.failure(ApiError.Http(403, "not_member", ""))
        try {
            live.markUnread("g")
            throw AssertionError("expected the server's refusal")
        } catch (e: ApiError) {
            assertEquals(403, e.status)
        }
        assertFalse(marked())
        store.setMarkedUnread("g", Make.ME, true)
        api.readHandler = { _, _ -> throw ApiError.Transport("lost") }
        try {
            live.markRead("g")
            throw AssertionError("expected a transport error")
        } catch (_: ApiError.Transport) {
        }
        assertTrue(marked())
    }

    /** Every `PUT …/read` clears the mark on the server: the store follows at once. */
    @Test
    fun aReadOfNewMessagesClearsTheMark() {
        store.setMarkedUnread("g", Make.ME, true)
        live.markSeen("g", 12)
        waitUntil("read and unmarked") { store.lastReadSeq("g", Make.ME) == 12L && !marked() }
    }

    /** Opened marked « non lu »: `PUT …/read` with nothing new to read, one call at a time, offered again after a failure, never in the background. */
    @Test
    fun clearingTheMarkOfTheOpenConversation() {
        store.setRead("g", Make.ME, 12)
        store.setMarkedUnread("g", Make.ME, true)
        val release = java.util.concurrent.CountDownLatch(1)
        api.readHandler = { _, seq -> release.await(); seq }
        live.clearUnreadMark("g", 12)
        waitUntil("sent although nothing new is read") { api.reads.size == 1 }
        live.clearUnreadMark("g", 12)
        Thread.sleep(30)
        assertEquals("one call at a time", 1, api.reads.size)
        release.countDown()
        waitUntil("unmarked") { !marked() }
        assertEquals(listOf("g" to 12L), api.reads)

        store.setMarkedUnread("g", Make.ME, true)
        api.readHandler = { _, _ -> throw ApiError.Transport("lost") }
        live.clearUnreadMark("g", 12)
        waitUntil("attempted") { api.reads.size == 2 }
        assertTrue("a failure keeps the mark", marked())
        api.readHandler = null
        // Offered again until one call goes out, never after: a late call would be counted below (#300).
        val attempted = api.reads.size
        waitUntil("offered again") { if (api.reads.size == attempted) live.clearUnreadMark("g", 12); !marked() }

        live.enterBackground()
        store.setMarkedUnread("g", Make.ME, true)
        val sent = api.reads.size
        live.clearUnreadMark("g", 12)
        Thread.sleep(30)
        assertEquals("nothing is read in the background", sent, api.reads.size)
    }

    @Test
    fun stoppedSessionNoLongerSyncs() = runBlocking<Unit> {
        live.stop()
        live.syncNow()
        assertTrue(api.syncSinces.isEmpty())
    }

    @Test
    fun olderHistoryIsStored() = runBlocking<Unit> {
        api.historyResult = Result.success(com.riento.bije.kit.model.MessagesPage(listOf(Make.message("old", "g", 1))))
        assertEquals(1, live.loadOlder("g", 2))
        assertEquals(listOf("g" to 2L), api.historyCalls)
        assertEquals(1L, store.message("old")?.seq)
    }
}

@RunWith(RobolectricTestRunner::class)
class LiveSessionSettingsTest {
    private val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 5) }
    private val api = FakeApiClient()
    private val live = LiveSession(Make.ME, "http://localhost:8080", store, api, InMemoryTokenStore("tok"), FakeSocketClient())

    @After
    fun tearDown() = live.stop()

    @Test
    fun groupAboutIsTrimmedBlankClearsAndAnOldServerIsReported() = runBlocking<Unit> {
        api.conversationHandler = { id, body ->
            Make.conversation(id).copy(
                description = body["description"]?.jsonPrimitive?.contentOrNull,
                aiInstructions = body["ai_instructions"]?.jsonPrimitive?.contentOrNull,
            )
        }
        live.setGroupAbout("g", "  Famille \n", " \n ", wasDescription = null, wasAiInstructions = "Sois bref")
        val sent = api.conversationBodies.last().second
        assertEquals(JsonPrimitive("Famille"), sent["description"])
        assertEquals(JsonNull, sent["ai_instructions"])

        api.conversationHandler = null
        try {
            live.setGroupAbout("g", "Famille", "", wasDescription = null, wasAiInstructions = null)
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.GroupAbout, e)
        }
    }

    /** Two admins editing at once: the field this one did not touch is not sent, so the other's change stays. */
    @Test
    fun onlyTheChangedGroupAboutFieldIsSent() = runBlocking<Unit> {
        api.conversationHandler = { id, body ->
            Make.conversation(id).copy(description = body["description"]?.jsonPrimitive?.contentOrNull)
        }
        live.setGroupAbout("g", "Nouvelle", "Sois bref ", wasDescription = "Ancienne", wasAiInstructions = "Sois bref")
        val sent = api.conversationBodies.last().second
        assertEquals(JsonPrimitive("Nouvelle"), sent["description"])
        assertEquals(false, sent.containsKey("ai_instructions"))
        // Nothing changed: no request at all.
        val count = api.conversationBodies.size
        live.setGroupAbout("g", "", "Sois bref", wasDescription = null, wasAiInstructions = "Sois bref")
        assertEquals(count, api.conversationBodies.size)
    }

    /** Group emoji: sent alone; « Retirer » clears the photo and the emoji; a server older than the field is reported. */
    @Test
    fun groupEmojiIsSentRemovalClearsBothAndAnOldServerIsReported() = runBlocking<Unit> {
        api.conversationHandler = { id, body -> Make.conversation(id).copy(avatarEmoji = body["avatar_emoji"]?.jsonPrimitive?.contentOrNull) }
        live.setGroupEmoji("g", "🏡")
        assertEquals(mapOf("avatar_emoji" to JsonPrimitive("🏡")), api.conversationBodies.last().second.toMap())

        live.removeGroupPicture("g")
        assertEquals(mapOf("avatar_media_id" to JsonNull, "avatar_emoji" to JsonNull), api.conversationBodies.last().second.toMap())

        api.conversationHandler = null
        try {
            live.setGroupEmoji("g", "🏡")
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.GroupEmoji, e)
        }
    }

    /** #15: an admin makes a group public; a server older than the feature answers without the field. */
    @Test
    fun visibilityIsSentAndAnOldServerIsReported() = runBlocking<Unit> {
        api.conversationHandler = { id, body -> Make.conversation(id).copy(visibility = body["visibility"]!!.jsonPrimitive.content) }
        live.setVisibility("g", Visibility.PUBLIC)
        assertEquals(JsonPrimitive("public"), api.conversationBodies.last().second["visibility"])

        api.conversationHandler = null
        live.setVisibility("g", Visibility.PRIVATE) // an old server's answer reads as private: nothing to report
        try {
            live.setVisibility("g", Visibility.PUBLIC)
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.GroupVisibility, e)
        }
    }

    /** A public group may start with nobody else; the field goes for groups only. */
    @Test
    fun publicGroupCreationSendsTheVisibilityAndAnOldServerIsReported() = runBlocking<Unit> {
        val created = Fixture.decode<ConversationWithMembers>("conversation_with_members")
        api.createResult = Result.success(created)
        assertEquals(created.conversation.id, live.createConversation("group", "Voisins", emptyList(), Visibility.PUBLIC))
        assertEquals(JsonPrimitive("public"), api.createBodies.last()["visibility"])
        assertEquals(ConversationKind.PublicGroup, store.conversation(created.conversation.id)?.conversationKind)

        api.createResult = Result.success(created.copy(conversation = created.conversation.copy(visibility = Visibility.PRIVATE)))
        try {
            live.createConversation("group", "Voisins", emptyList(), Visibility.PUBLIC)
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.GroupVisibility, e)
        }

        live.createConversation("direct", null, listOf("tom"))
        assertFalse(api.createBodies.last().containsKey("visibility"))
    }

    @Test
    fun joiningAPublicGroupSavesItThenSyncs() = runBlocking<Unit> {
        api.publicConversationsResult = Result.success(Fixture.decode<PublicConversationsResponse>("public_conversations").conversations)
        val group = live.publicGroups().conversations.single()
        assertEquals("Voisins", group.title)

        val joined = Fixture.decode<ConversationWithMembers>("conversation_with_members")
        api.joinResult = Result.success(joined)
        assertEquals(joined.conversation.id, live.joinPublicGroup(group.id))
        assertEquals("Voisins", store.conversation(joined.conversation.id)?.title)
        val join = api.calls.indexOf("join:${group.id}")
        assertTrue("synced after joining", join >= 0 && api.calls.drop(join + 1).any { it.startsWith("sync:") })
    }

    private fun publicGroup(id: String, isNew: Boolean) = PublicConversationDto(id, "Voisins", isNew = isNew)

    private fun publicGroupReads() = api.calls.count { it == "publicConversations" }

    private fun publicGroupsChanged(id: Long) {
        api.syncResults += Result.success(SyncResponse(listOf(Make.event(id, EventPayload.PublicGroupsChanged, null)), cursor = id))
    }

    /** The dot of « Groupes publics » is read once the session has synced, then again on each `public_groups.changed` only. */
    @Test
    fun theNewPublicGroupsDotIsReadAfterStartAndOnEachChange() {
        api.publicConversationsResult = Result.success(listOf(publicGroup("a", isNew = false), publicGroup("b", isNew = true)))
        assertFalse(live.hasNewPublicGroups.value)
        live.start()
        waitUntil("the dot after the first sync") { live.hasNewPublicGroups.value }
        assertEquals(1, publicGroupReads())

        api.publicConversationsResult = Result.success(listOf(publicGroup("a", isNew = false)))
        runBlocking { live.syncNow() }
        Thread.sleep(100)
        assertEquals("not read again without the event", 1, publicGroupReads())

        publicGroupsChanged(6)
        runBlocking { live.syncNow() }
        waitUntil("the dot read again") { !live.hasNewPublicGroups.value }
        assertEquals(2, publicGroupReads())
    }

    /** A push in the background does not read the dot: the next sync in the foreground does. */
    @Test
    fun theDotIsReadInTheForegroundOnly() {
        api.publicConversationsResult = Result.success(listOf(publicGroup("b", isNew = true)))
        live.enterBackground()
        live.start()
        runBlocking { live.handleRemoteNotification() }
        Thread.sleep(50)
        assertEquals(0, publicGroupReads())
        live.enterForeground()
        waitUntil("the dot in the foreground") { live.hasNewPublicGroups.value }
        assertEquals(1, publicGroupReads())
    }

    /** The list loaded: the dot goes off at once and the visit goes to the server; its failure (an older server) is silent. */
    @Test
    fun aVisitTurnsTheDotOffAtOnceAndIsRecorded() {
        api.publicConversationsResult = Result.success(listOf(publicGroup("b", isNew = true)))
        api.publicGroupsSeenResult = Result.failure(ApiError.Http(405, "http_405", ""))
        live.start()
        waitUntil("the dot") { live.hasNewPublicGroups.value }
        live.markPublicGroupsSeen()
        assertFalse(live.hasNewPublicGroups.value)
        waitUntil("the visit recorded") { api.calls.contains("publicGroupsSeen") }
        Thread.sleep(50)
        assertFalse(live.hasNewPublicGroups.value)
    }

    /** The visit is recorded as of the list seen: a group made public meanwhile stays new on the server. */
    @Test
    fun aVisitIsRecordedAsOfTheListSeen() {
        api.publicConversationsResult = Result.success(listOf(publicGroup("b", isNew = true)))
        api.publicListedAt = "2026-10-20T09:15:02.123456Z"
        val page = runBlocking { live.publicGroups() }
        live.markPublicGroupsSeen(page.listedAt)
        waitUntil("the visit recorded") { api.calls.contains("publicGroupsSeen") }
        assertEquals(listOf<String?>("2026-10-20T09:15:02.123456Z"), api.publicGroupsSeenAt)
    }

    /** A read sent before a visit and answered after it does not bring back the dot the visit turned off. */
    @Test
    fun aReadInFlightDuringAVisitKeepsTheDotOff() {
        api.publicConversationsResult = Result.success(listOf(publicGroup("b", isNew = true)))
        api.publicConversationsInFlight = { live.markPublicGroupsSeen() }
        live.start()
        waitUntil("the visit recorded") { api.calls.contains("publicGroupsSeen") }
        Thread.sleep(100)
        assertEquals(1, publicGroupReads())
        assertFalse(live.hasNewPublicGroups.value)
    }

    @Test
    fun aFailedReadKeepsTheDotAndOfflineTheNextSyncReadsItAgain() {
        api.publicConversationsResult = Result.success(listOf(publicGroup("b", isNew = true)))
        live.start()
        waitUntil("the dot") { live.hasNewPublicGroups.value }

        api.publicConversationsResults += Result.failure(ApiError.Http(500, "internal", ""))
        publicGroupsChanged(6)
        runBlocking { live.syncNow() }
        waitUntil("read again") { publicGroupReads() == 2 }
        Thread.sleep(50)
        assertTrue("a failed read keeps the dot", live.hasNewPublicGroups.value)

        api.publicConversationsResults += Result.failure(ApiError.Transport("offline"))
        api.publicConversationsResult = Result.success(listOf(publicGroup("b", isNew = false)))
        publicGroupsChanged(7)
        runBlocking { live.syncNow() }
        waitUntil("read again, offline") { publicGroupReads() == 3 }
        Thread.sleep(50)
        assertTrue("offline, the dot stays", live.hasNewPublicGroups.value)
        // The next successful sync, whenever it comes, reads it again (once).
        waitUntil("read after the network came back") {
            runBlocking { live.syncNow() }
            !live.hasNewPublicGroups.value
        }
        assertEquals(4, publicGroupReads())
    }

    private suspend fun assertGroupRolesUnavailable(block: suspend () -> Unit) {
        try {
            block()
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.GroupRoles, e)
        }
    }

    private fun roleCalls() = api.calls.filter { it.startsWith("role:") || it.startsWith("owner:") || it.startsWith("remove:") }

    @Test
    fun rolesAndOwnerCallTheServerThenSync() = runBlocking<Unit> {
        val syncs = api.syncSinces.size
        live.setMemberRole("g", "tom", "admin")
        live.setMemberRole("g", Make.ME, "member")
        live.transferOwner("g", "tom")
        assertEquals(listOf("role:tom:admin", "role:me:member", "owner:tom"), roleCalls())
        assertEquals(syncs + 3, api.syncSinces.size)
    }

    /** The server refuses that the owner leaves while someone else remains: hand the group over, then leave. */
    @Test
    fun leavingAsOwnerHandsTheGroupOverFirst() = runBlocking<Unit> {
        live.leaveAsOwner("g", "tom")
        assertEquals(listOf("owner:tom", "remove:me"), roleCalls())
    }

    @Test
    fun newMemberRoleIsSentAndAnOldServerIsReported() = runBlocking<Unit> {
        api.conversationHandler = { id, body -> Make.conversation(id).copy(newMemberRole = body["new_member_role"]?.jsonPrimitive?.contentOrNull) }
        live.setNewMemberRole("g", "member")
        assertEquals(JsonPrimitive("member"), api.conversationBodies.last().second["new_member_role"])

        api.conversationHandler = null
        assertGroupRolesUnavailable { live.setNewMemberRole("g", "admin") }
    }

    @Test
    fun anOldServerHasNeitherRolesNorOwners() = runBlocking<Unit> {
        // No PATCH on the member path (405), no owner route (404).
        api.rolesResult = Result.failure(ApiError.Http(405, "http_405", ""))
        assertGroupRolesUnavailable { live.setMemberRole("g", "tom", "admin") }
        api.rolesResult = Result.failure(ApiError.Http(404, "not_found", "no route"))
        assertGroupRolesUnavailable { live.transferOwner("g", "tom") }
        assertGroupRolesUnavailable { live.leaveAsOwner("g", "tom") }
        assertFalse("never leaves without an owner named", api.calls.contains("remove:me"))
    }

    @Test
    fun aRefusedRoleChangeStaysARefusal() = runBlocking<Unit> {
        api.rolesResult = Result.failure(ApiError.Http(403, "forbidden", "the owner stays admin"))
        try {
            live.setMemberRole("g", "tom", "member")
            throw AssertionError("expected the 403")
        } catch (e: ApiError) {
            assertEquals("forbidden", e.code)
            assertEquals("Tu n'as pas le droit de faire ça.", UserFacingError.message(e))
        }
    }

    @Test
    fun lengthCountsCodePointsAfterTrimming() {
        assertEquals(2, GroupAbout.length("  é😀 \n"))
        assertEquals(500, GroupAbout.length("é".repeat(500)))
    }

    @Test
    fun messageStyleIsSentAndStored() = runBlocking<Unit> {
        api.profileHandler = { body ->
            val style = body["message_style"] as kotlinx.serialization.json.JsonObject
            fun s(k: String) = (style[k] as kotlinx.serialization.json.JsonPrimitive).content
            Make.user(Make.ME, "Moi").copy(bubbleColor = s("bubble_color"), textColor = s("text_color"), font = s("font"))
        }
        val style = com.riento.bije.kit.presentation.MessageStyle.presets[1]
        live.setMessageStyle(style)
        assertEquals(style.bubble.hex, store.user(Make.ME)?.bubbleColor)
    }

    @Test
    fun resetSendsNullAndAnOldServerIsReported() = runBlocking<Unit> {
        live.setMessageStyle(null)
        assertEquals(kotlinx.serialization.json.JsonNull, api.profileBodies.last()["message_style"])
        try {
            live.setMessageStyle(com.riento.bije.kit.presentation.MessageStyle.presets[0])
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.MessageStyle, e)
        }
    }

    @Test
    fun myQuickReactionsAreStoredAtOnceAndRestoredOnFailure() = runBlocking<Unit> {
        // The sync after the change reads my lists back, as the server stored them.
        repeat(3) { api.quickReactionsResults += Result.success(com.riento.bije.kit.model.QuickReactionsResponse(global = listOf("🎉"))) }
        live.setQuickReactions(listOf("🎉", "🎉", "x"), com.riento.bije.kit.presentation.QuickReactions.Scope.Mine)
        assertTrue(api.calls.contains("setQuickReactions:[🎉]"))
        assertEquals(listOf("🎉"), store.quickReactionPrefs().global)
        api.voidResult = Result.failure(ApiError.Http(404, "not_found", ""))
        try {
            live.setQuickReactions(listOf("🔥"), com.riento.bije.kit.presentation.QuickReactions.Scope.Mine)
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.QuickReactions, e)
        }
        assertEquals(listOf("🎉"), store.quickReactionPrefs().global)
    }

    /** The AI memory: the switch with its backfill, an older server, and the reload counter. */
    @Test
    fun aiMemorySwitchOlderServerAndReloads() = runBlocking<Unit> {
        api.conversationHandler = { id, body -> Make.conversation(id).copy(aiMemoryEnabled = body["ai_memory_enabled"]!!.jsonPrimitive.boolean) }
        live.setAiMemory("g", enabled = true, backfill = true)
        assertEquals(JsonPrimitive(true), api.conversationBodies.last().second["ai_memory_backfill"])
        live.setAiMemory("g", enabled = false, backfill = true)
        assertEquals(false, api.conversationBodies.last().second.containsKey("ai_memory_backfill"))

        api.conversationHandler = null
        try {
            live.setAiMemory("g", enabled = true, backfill = false)
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.AiMemory, e)
        }
        api.aiMemoryResult = Result.failure(ApiError.Http(404, "not_found", "no route"))
        try {
            live.aiMemory("g")
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.AiMemory, e)
        }

        live.aiMemoryChanged(listOf("g", "g", "h"))
        assertEquals(mapOf("g" to 2, "h" to 1), live.aiMemoryRevisions.value)
    }

    /** The external agents switch (#224): the field sent, and an older server. */
    @Test
    fun agentsSwitchAndOlderServer() = runBlocking<Unit> {
        api.conversationHandler = { id, body -> Make.conversation(id).copy(agentsBlocked = body["agents_blocked"]!!.jsonPrimitive.boolean) }
        live.setAgentsBlocked("g", blocked = true)
        assertEquals(JsonPrimitive(true), api.conversationBodies.last().second["agents_blocked"])
        api.conversationHandler = null
        try {
            live.setAgentsBlocked("g", blocked = false)
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.AgentsBlock, e)
        }
    }

    private val remind = SlashCommand("rappel", "<délai> <texte>", "Fait revenir ce message dans la conversation plus tard", SlashCommand.SERVER, listOf("remind"))

    /** « / » commands (#267): read after the first sync, kept for the session; an older server (404) leaves none. */
    @Test
    fun commandsAreReadAfterTheFirstSync() {
        api.commandsResult = Result.success(listOf(remind))
        live.start()
        waitUntil("commands read") { live.commands.value == listOf(remind) }
    }

    @Test
    fun aRefusedCommandIsReportedWithItsUsage() = runBlocking<Unit> {
        api.commandsResult = Result.success(listOf(remind))
        live.start()
        waitUntil("commands read") { live.commands.value.isNotEmpty() }
        val errors = mutableListOf<com.riento.bije.kit.session.CommandError>()
        val job = live.scope.launch { live.commandErrors.collect { errors += it } }
        Thread.sleep(50)
        api.sendHandler = { throw ApiError.Http(400, "bad_request", "usage") }
        live.sendText("/remind 2h", "g", null)
        live.sendText("/etc 2h", "g", null)
        waitUntil("both failed") { api.sent.size == 2 && store.nextPendingOutboxItem() == null }
        waitUntil("reported") { errors.size == 1 }
        assertEquals("/remind 2h", errors.single().text)
        assertEquals("Commande incomplète : /rappel <délai> <texte>", errors.single().message)
        job.cancel()
    }

    /** `/traduire` (2026-11-04): the AI's 503 or 504 and an unknown language have their own alerts, the text kept. */
    @Test
    fun aRefusedTranslationHasItsOwnAlert() = runBlocking<Unit> {
        val translate = SlashCommand("traduire", "<langue> [texte]", "Traduit ton message, ou le message cité", SlashCommand.SERVER, listOf("translate"))
        api.commandsResult = Result.success(listOf(translate))
        live.start()
        waitUntil("commands read") { live.commands.value.isNotEmpty() }
        val errors = mutableListOf<CommandError>()
        val job = live.scope.launch { live.commandErrors.collect { errors += it } }
        Thread.sleep(50)
        api.sendHandler = {
            when (it.body) {
                "/traduire anglais Salut" -> throw ApiError.Http(503, "ai_unavailable", "")
                "/translate klingon Salut" -> throw ApiError.Http(400, "bad_request", "unknown language")
                else -> throw ApiError.Http(400, "bad_request", "usage")
            }
        }
        live.sendText("/traduire anglais Salut", "g", null)
        live.sendText("/translate klingon Salut", "g", null)
        live.sendText("/traduire", "g", null)
        waitUntil("reported") { errors.size == 3 }
        // Each `sendText` enqueues from its own coroutine: the three may reach the queue in any order.
        assertEquals(
            mapOf(
                "/traduire anglais Salut" to "Traduction impossible pour l'instant, réessaie plus tard",
                "/translate klingon Salut" to "Langue inconnue. Exemple : /traduire anglais <texte>",
                "/traduire" to "Commande incomplète : /traduire <langue> [texte]",
            ),
            errors.associate { it.text to it.message },
        )
        job.cancel()
    }

    /** A `/traduire` in reply refused by the AI's 503 comes back with the message it quoted, so it can be sent again. */
    @Test
    fun aRefusedTranslationInReplyKeepsItsQuote() = runBlocking<Unit> {
        live.start()
        val errors = mutableListOf<CommandError>()
        val job = live.scope.launch { live.commandErrors.collect { errors += it } }
        Thread.sleep(50)
        api.sendHandler = { throw ApiError.Http(503, "ai_unavailable", "") }
        live.sendText("/traduire", "g", "m1")
        waitUntil("reported") { errors.size == 1 }
        assertEquals("/traduire", errors.single().text)
        assertEquals("m1", errors.single().replyToId)
        assertEquals("Traduction impossible pour l'instant, réessaie plus tard", errors.single().message)
        job.cancel()
    }

    /** « Traduire » (2026-11-07): the translation is kept on this device, the device's locale sent along. */
    @Test
    fun aTranslationIsKeptOnTheDevice() = runBlocking<Unit> {
        store.insertMessage(Make.message("m1", "g", 1, body = "See you Saturday?"))
        val answer = com.riento.bije.kit.model.PrivateTranslationDto("m1", "fr", "en", "🌐 Traduit de l'anglais", "On se voit samedi ?")
        api.translateHandler = { _, _, _ -> answer }
        live.translate("m1", null)
        live.translate("m1", "es")
        assertEquals(answer, store.privateTranslation("m1"))
        val locale = java.util.Locale.getDefault().toLanguageTag()
        assertEquals(listOf("translate:m1:device:$locale", "translate:m1:es:$locale"), api.calls.filter { it.startsWith("translate:") })
        assertTrue(live.translating.value.isEmpty())
        live.hideTranslation("m1")
        assertEquals(null, store.privateTranslation("m1"))
    }

    /** While the server translates, the message is « en cours »; a second tap meanwhile sends nothing. */
    @Test
    fun aTranslationOnItsWayIsShownAndNotAskedTwice() = runBlocking<Unit> {
        store.insertMessage(Make.message("m1", "g", 1, body = "See you Saturday?"))
        val gate = kotlinx.coroutines.CompletableDeferred<Unit>()
        api.translateHandler = { id, _, _ ->
            gate.await()
            com.riento.bije.kit.model.PrivateTranslationDto(id, "fr", "en", "🌐 Traduit de l'anglais", "On se voit samedi ?")
        }
        val first = launch(kotlinx.coroutines.Dispatchers.IO) { live.translate("m1", null) }
        waitUntil("on its way") { "m1" in live.translating.value }
        live.translate("m1", null)
        assertEquals(1, api.calls.count { it.startsWith("translate:") })
        gate.complete(Unit)
        first.join()
        assertTrue(live.translating.value.isEmpty())
        assertEquals("On se voit samedi ?", store.privateTranslation("m1")?.text)
    }

    /** A refusal has its own alert and keeps nothing; the language's name comes from the list, read once. */
    @Test
    fun aRefusedPrivateTranslationHasItsOwnAlert() = runBlocking<Unit> {
        store.insertMessage(Make.message("m1", "g", 1, body = "See you Saturday?"))
        api.translationLanguagesResult = Result.success(listOf(
            com.riento.bije.kit.model.TranslationLanguage("fr", "français"), com.riento.bije.kit.model.TranslationLanguage("en", "anglais"),
        ))
        suspend fun refusal(error: ApiError, lang: String? = null): String? {
            api.translateHandler = { _, _, _ -> throw error }
            return try {
                live.translate("m1", lang)
                null
            } catch (e: TranslationRefusal) {
                e.text
            } catch (e: ApiError) {
                "other: ${e.code}"
            }
        }
        assertEquals("Traduction impossible pour l'instant, réessaie plus tard", refusal(ApiError.Http(503, "ai_unavailable", "")))
        assertEquals("Traduction impossible pour l'instant, réessaie plus tard", refusal(ApiError.Http(504, "ai_timeout", "")))
        assertEquals("Rien à traduire dans ce message", refusal(ApiError.Http(400, "bad_request", "nothing to translate in this message")))
        assertEquals("Ce message est déjà en anglais", refusal(ApiError.Http(400, "bad_request", "this message is already in en"), "en"))
        assertEquals("Ce message est déjà en français", refusal(ApiError.Http(400, "bad_request", "this message is already in fr")))
        assertEquals("Langue inconnue", refusal(ApiError.Http(400, "bad_request", "unknown language"), "xx"))
        assertEquals("other: not_member", refusal(ApiError.Http(403, "not_member", "")))
        assertEquals(1, api.calls.count { it == "translationLanguages" })
        assertEquals(null, store.privateTranslation("m1"))
        assertTrue(live.translating.value.isEmpty())
    }

    /** Without the list (an error), « déjà en … » has no name. */
    @Test
    fun alreadyInALanguageWithoutTheList() = runBlocking<Unit> {
        store.insertMessage(Make.message("m1", "g", 1, body = "Salut"))
        api.translateHandler = { _, _, _ -> throw ApiError.Http(400, "bad_request", "this message is already in fr") }
        val text = try {
            live.translate("m1", null)
            null
        } catch (e: TranslationRefusal) {
            e.text
        }
        assertEquals("Ce message est déjà dans cette langue", text)
    }

    @Test
    fun theLanguagesAreReadOncePerSession() = runBlocking<Unit> {
        api.translationLanguagesResult = Result.success(listOf(com.riento.bije.kit.model.TranslationLanguage("fr", "français")))
        assertEquals("français", live.translationLanguages().single().name)
        assertEquals("français", live.translationLanguages().single().name)
        assertEquals(1, api.calls.count { it == "translationLanguages" })
    }

    @Test
    fun tooManyRemindersHasItsOwnAlert() = runBlocking<Unit> {
        api.commandsResult = Result.success(listOf(remind))
        live.start()
        waitUntil("commands read") { live.commands.value.isNotEmpty() }
        val errors = mutableListOf<CommandError>()
        val job = live.scope.launch { live.commandErrors.collect { errors += it } }
        Thread.sleep(50)
        api.sendHandler = { throw ApiError.Http(400, "bad_request", "too many pending reminders") }
        live.sendText("/remind 2h Appeler Léa", "g", null)
        waitUntil("reported") { errors.size == 1 }
        assertEquals("Tu as déjà 50 rappels en attente.", errors.single().message)
        job.cancel()
    }

    /** `/rappel` and `/rappelperso` (#285): the text as typed and the quoted message go to `POST …/reminders`. */
    @Test
    fun aReminderIsSentAsTyped() = runBlocking<Unit> {
        val reminder = Fixture.decode<ReminderDto>("reminder")
        val clientIds = mutableListOf<String>()
        api.reminderHandler = { _, clientId, _, _ -> clientIds += clientId; reminder }
        assertEquals(reminder, live.scheduleReminder("g", "/rappel 2h Acheter le gâteau", "m1"))
        live.scheduleReminder("g", "/rappelperso demain x", null)
        assertEquals(listOf("reminder:g:/rappel 2h Acheter le gâteau:m1", "reminder:g:/rappelperso demain x:null"), api.calls.filter { it.startsWith("reminder:") })
        // A new client id each time: two reminders, never one retried.
        assertEquals(2, clientIds.toSet().size)
    }

    @Test
    fun aRefusedReminderThrowsForTheField() = runBlocking<Unit> {
        api.reminderHandler = { _, _, _, _ -> throw ApiError.Http(400, "bad_request", "too many pending reminders") }
        try {
            live.scheduleReminder("g", "/rappel 2h x", null)
            throw AssertionError("expected a refusal")
        } catch (e: ApiError.Http) {
            assertEquals("Tu as déjà 50 rappels en attente.", com.riento.bije.kit.presentation.Reminders.refusal(e, "rappel", emptyList()))
        }
        assertTrue("never queued", store.nextPendingOutboxItem() == null)
    }

    @Test
    fun myRemindersAndDeletion() = runBlocking<Unit> {
        val list = Fixture.decode<List<ReminderDto>>("reminders")
        api.myRemindersResult = Result.success(list)
        assertEquals(list, live.myReminders())
        live.deleteReminder(list[2].id)
        assertTrue(api.calls.contains("deleteReminder:${list[2].id}"))
    }

    @Test
    fun invitesAreCreatedListedAndRevoked() = runBlocking<Unit> {
        val list = Fixture.decode<com.riento.bije.kit.model.InvitesResponse>("invite_list").invites
        api.createInviteHandler = { uses -> list[0].copy(usesLeft = uses) }
        assertEquals(10, live.createInvite(com.riento.bije.kit.presentation.Invites.Choice.SEVERAL).usesLeft)
        assertEquals(1, live.createInvite(com.riento.bije.kit.presentation.Invites.Choice.ONE).usesLeft)
        api.invitesResult = Result.success(list)
        assertEquals(list, live.invites())
        live.revokeInvite(list[1].code)
        assertTrue(api.calls.containsAll(listOf("createInvite:10:default", "createInvite:1:default", "invites", "revokeInvite:${list[1].code}")))
    }
}

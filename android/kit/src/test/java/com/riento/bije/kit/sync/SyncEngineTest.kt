package com.riento.bije.kit.sync

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.ConversationSettingsDto
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.SyncResponse
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.StoreWipedException
import com.riento.bije.kit.store.strings
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class SyncEngineTest {
    private val store = Store.inMemory()
    private val api = FakeApiClient()
    private val engine = SyncEngine(api, store, Make.ME, Outbox(api, store))

    private fun messageIds() = store.db.read { it.strings("SELECT id FROM messages ORDER BY seq") }

    @Test
    fun firstSyncUsesSinceZeroAndStoresTheSnapshotCursor() = runBlocking<Unit> {
        api.syncResults += Result.success(SyncResponse(snapshot = Make.snapshot(listOf(Make.message("m1", "g", 1))), cursor = 40))
        engine.sync()
        assertEquals(listOf(0L), api.syncSinces)
        assertEquals(40L, store.cursor())
        assertEquals(listOf("m1"), messageIds())
    }

    @Test
    fun hasMoreKeepsPullingAndPersistsEachBatchCursor() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        api.syncResults += Result.success(SyncResponse(listOf(Make.event(11, EventPayload.MessageNew(Make.message("m1", "g", 1)), "g")), cursor = 510, hasMore = true))
        api.syncResults += Result.success(SyncResponse(listOf(Make.event(511, EventPayload.MessageNew(Make.message("m2", "g", 2)), "g")), cursor = 1010, hasMore = true))
        api.syncResults += Result.success(SyncResponse(cursor = 1015, hasMore = false))
        engine.sync()
        assertEquals(listOf(10L, 510L, 1010L), api.syncSinces)
        assertEquals(1015L, store.cursor())
        assertEquals(listOf("m1", "m2"), messageIds())
    }

    @Test
    fun interruptedHasMoreResumesFromLastAppliedBatch() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        api.syncResults += Result.success(SyncResponse(listOf(Make.event(11, EventPayload.MessageNew(Make.message("m1", "g", 1)), "g")), cursor = 510, hasMore = true))
        api.syncResults += Result.failure(ApiError.Transport("lost"))
        try {
            engine.sync(); fail("expected the transport error")
        } catch (_: ApiError) {
        }
        assertEquals("the first batch is committed", 510L, store.cursor())
        api.syncResults += Result.success(SyncResponse(cursor = 520))
        engine.sync()
        assertEquals(510L, api.syncSinces.last())
    }

    @Test
    fun syncResetPurgesAndRestartsFromZero() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(listOf(Make.message("stale", "g", 1))), cursor = 10)
        val clientId = store.enqueueText("g", "en attente", null, Make.ME)
        api.sendHandler = { Make.message("sent", "g", 2, author = Make.ME, clientId = it.clientId) }
        api.syncResults += Result.failure(ApiError.Http(409, "sync_reset", ""))
        api.syncResults += Result.success(SyncResponse(snapshot = Make.snapshot(listOf(Make.message("fresh", "g", 1))), cursor = 900))
        engine.sync()
        assertEquals(listOf(10L, 0L), api.syncSinces)
        assertEquals(900L, store.cursor())
        assertEquals("stale history purged, the pending send survived and went out", listOf("fresh", "sent"), messageIds())
        assertEquals(listOf(clientId), api.sent.map { it.clientId })
    }

    @Test
    fun unknownConversationTriggersFullResyncWithoutPurge() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(listOf(Make.message("m1", "g", 1))), cursor = 10)
        val base = Make.snapshot(listOf(Make.message("m1", "g", 1)))
        val withNew = base.copy(
            conversations = base.conversations + Make.conversation("new", lastSeq = 1),
            members = base.members + Make.member("new", Make.ME),
            messages = base.messages + Make.message("n1", "new", 1),
        )
        api.syncResults += Result.success(SyncResponse(listOf(Make.event(11, EventPayload.MessageNew(Make.message("n1", "new", 1)), "new")), cursor = 11))
        api.syncResults += Result.success(SyncResponse(snapshot = withNew, cursor = 11))
        engine.sync()
        assertEquals(listOf(10L, 0L), api.syncSinces)
        assertEquals(listOf("m1", "n1"), messageIds().sorted())
    }

    @Test
    fun endlessResetsStopWithAnError() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        repeat(5) { api.syncResults += Result.failure(ApiError.Http(409, "sync_reset", "")) }
        try {
            engine.sync(); fail("expected resyncLoop")
        } catch (e: SyncException) {
            assertEquals(SyncException.Reason.RESYNC_LOOP, e.reason)
        }
    }

    @Test
    fun concurrentSyncCallsCoalesce() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        // A slow server, so the three calls surely overlap the first pass (a fast machine or a slow one).
        api.syncInFlight = { Thread.sleep(200) }
        (1..3).map { async { engine.sync() } }.awaitAll()
        assertTrue("one pass plus at most one rerun", api.syncSinces.size <= 2)
    }

    /**
     * A sync() that arrives after the pass is launched but before its first turn (a reconnection right
     * after start) still gets a pass of its own. The test dispatcher runs the pass only once both calls
     * are in (BijeKit `takeRerun`).
     */
    @Test
    fun aSyncRequestedBeforeThePassStartsIsNotLost() = runTest {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        val engine = SyncEngine(api, store, Make.ME, Outbox(api, store), scope = backgroundScope)
        listOf(async { engine.sync() }, async { engine.sync() }).awaitAll()
        assertEquals(listOf(10L, 10L), api.syncSinces.toList())
    }

    @Test
    fun driftedPayloadSurfacesAsAnErrorWithoutRetryLoop() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        api.syncResults += Result.failure(ApiError.Decoding("message.new: missing key"))
        try {
            engine.sync(); fail("expected the decoding error")
        } catch (e: ApiError) {
            assertEquals(ApiError.Decoding("message.new: missing key"), e)
        }
        assertEquals("no automatic retry", listOf(10L), api.syncSinces)
        assertEquals(10L, store.cursor())
        api.syncResults += Result.success(SyncResponse(cursor = 12))
        engine.sync()
        assertEquals("the next trigger starts a fresh pass", listOf(10L, 10L), api.syncSinces)
    }

    @Test
    fun hasMoreWithoutCursorProgressThrowsInsteadOfLooping() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        repeat(20) { api.syncResults += Result.success(SyncResponse(cursor = 10, hasMore = true)) }
        try {
            engine.sync(); fail("expected cursorDidNotAdvance")
        } catch (e: SyncException) {
            assertEquals(SyncException.Reason.CURSOR_DID_NOT_ADVANCE, e.reason)
        }
        assertEquals(listOf(10L), api.syncSinces)
    }

    @Test
    fun syncAfterCompletionStartsANewPass() = runBlocking<Unit> {
        engine.sync()
        engine.sync()
        assertEquals("running was cleared when the first pass ended", 2, api.syncSinces.size)
    }

    @Test
    fun wipeDuringAPassKeepsTheRestOfThePassOffDisk() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        api.syncResults += Result.success(SyncResponse(listOf(Make.event(11, EventPayload.MessageNew(Make.message("m1", "g", 1)), "g")), cursor = 510, hasMore = true))
        api.syncResults += Result.success(SyncResponse(listOf(Make.event(511, EventPayload.MessageNew(Make.message("old", "g", 2)), "g")), cursor = 1010))
        api.syncInFlight = { since -> if (since == 510L) store.wipeAll() }
        try {
            engine.sync(); fail("expected StoreWipedException")
        } catch (_: StoreWipedException) {
        }
        assertEquals(listOf(10L, 510L), api.syncSinces)
        assertEquals("nothing from the old pass lands after the wipe", emptyList<String>(), messageIds())
        assertEquals(0L, store.cursor())
    }

    @Test
    fun wipeDuringASnapshotRequestKeepsTheSnapshotOffDisk() = runBlocking<Unit> {
        api.syncResults += Result.success(SyncResponse(snapshot = Make.snapshot(listOf(Make.message("old", "g", 1))), cursor = 40))
        api.syncInFlight = { store.wipeAll() }
        try {
            engine.sync(); fail("expected StoreWipedException")
        } catch (_: StoreWipedException) {
        }
        assertEquals(emptyList<String>(), messageIds())
        api.syncInFlight = null
        api.syncResults += Result.success(SyncResponse(snapshot = Make.snapshot(listOf(Make.message("new", "g", 1))), cursor = 50))
        SyncEngine(api, store, Make.ME, Outbox(api, store)).sync()
        assertEquals(listOf("new"), messageIds())
    }

    @Test
    fun incomingMessagesFromOthersAreReported() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        val seen = mutableListOf<String>()
        engine.onIncoming = { messages -> seen += messages.map { it.id } }
        api.syncResults += Result.success(
            SyncResponse(
                listOf(
                    Make.event(11, EventPayload.MessageNew(Make.message("theirs", "g", 1)), "g"),
                    Make.event(12, EventPayload.MessageNew(Make.message("mine", "g", 2, author = Make.ME)), "g"),
                ),
                cursor = 12,
            ),
        )
        engine.sync()
        assertEquals(listOf("theirs"), seen)
    }

    @Test
    fun quickReactionsAreFetchedAfterASnapshot() = runBlocking<Unit> {
        api.syncResults += Result.success(SyncResponse(snapshot = Make.snapshot(), cursor = 5))
        engine.sync()
        assertTrue(api.calls.contains("quickReactions"))
        assertEquals("1", store.meta(com.riento.bije.kit.store.MetaKey.QUICK_REACTIONS_SUPPORTED))
    }

    @Test
    fun settingsAreFetchedOnceThenAfterSettingsChanged() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        val answers = mutableListOf<SettingsDto>()
        engine.onSettings = { answers += it }
        api.serverSettings = SettingsDto(showOthersStyles = true)
        engine.sync()
        assertEquals(SettingsDto(showOthersStyles = true), store.settings())
        engine.sync()
        assertEquals("not asked again without an event", 1, api.calls.count { it == "settings" })
        // A choice for one conversation, made on another device, comes the same way.
        val changed = SettingsDto(showOthersStyles = true, conversations = listOf(ConversationSettingsDto("g", false)))
        api.serverSettings = changed
        api.syncResults += Result.success(SyncResponse(listOf(Make.event(11, EventPayload.SettingsChanged, null)), cursor = 11))
        engine.sync()
        assertEquals(2, api.calls.count { it == "settings" })
        assertEquals(changed, store.settings())
        assertEquals(listOf(SettingsDto(showOthersStyles = true), changed), answers)
    }

    /** The dot of « Groupes publics » is read again after `public_groups.changed`, and after a snapshot (it skips events). */
    @Test
    fun publicGroupsChangedAndSnapshotsAskForTheDotAgain() = runBlocking<Unit> {
        var changes = 0
        engine.onPublicGroupsChanged = { changes++ }
        api.syncResults += Result.success(SyncResponse(snapshot = Make.snapshot(), cursor = 10))
        engine.sync()
        assertEquals("after a snapshot", 1, changes)
        api.syncResults += Result.success(SyncResponse(listOf(Make.event(11, EventPayload.MessageNew(Make.message("m1", "g", 1)), "g")), cursor = 11))
        engine.sync()
        assertEquals("not for other events", 1, changes)
        api.syncResults += Result.success(SyncResponse(listOf(Make.event(12, EventPayload.PublicGroupsChanged, null)), cursor = 12))
        engine.sync()
        assertEquals(2, changes)
        assertEquals("nothing to store", 12L, store.cursor())
    }

    @Test
    fun aFailedSettingsFetchIsRetriedAndA404LeavesTheDefaults() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 10)
        store.replaceSettings(SettingsDto(showOthersStyles = true))
        var answers = 0
        engine.onSettings = { answers++ }
        api.settingsResults += Result.failure(ApiError.Http(500, "internal", ""))
        engine.sync()
        assertEquals("a failure keeps what was stored", SettingsDto(showOthersStyles = true), store.settings())
        api.settingsResults += Result.failure(ApiError.Http(404, "not_found", ""))
        engine.sync()
        assertNull("an older server: the defaults apply", store.settings())
        engine.sync()
        assertEquals("not asked again in this session", 2, api.calls.count { it == "settings" })
        assertEquals("only answers reach the session", 0, answers)
    }
}

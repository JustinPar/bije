package com.riento.bije.kit.session

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.store.Store
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** #3: accepting the terms, blocking and unblocking, reporting a message. */
@RunWith(RobolectricTestRunner::class)
class ReportBlockSessionTest {
    private val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(listOf(Make.message("m1", "g", 1))), cursor = 5) }
    private val api = FakeApiClient()
    private val live = LiveSession(Make.ME, "http://localhost:8080", store, api, InMemoryTokenStore("tok"), FakeSocketClient())

    @After
    fun tearDown() = live.stop()

    @Test
    fun acceptingTheTermsIsStoredOnceTheServerAgreed() = runBlocking {
        store.replaceSettings(SettingsDto(termsAccepted = false))
        live.acceptTerms()
        assertTrue("acceptTerms" in api.calls)
        assertEquals(true, store.settings()?.termsAccepted)
    }

    @Test
    fun aRefusedAcceptanceKeepsAsking() = runBlocking {
        store.replaceSettings(SettingsDto(termsAccepted = false))
        api.voidResult = Result.failure(ApiError.Transport("offline"))
        try {
            live.acceptTerms()
            fail("expected the failure")
        } catch (_: ApiError) {
        }
        assertEquals(false, store.settings()?.termsAccepted)
    }

    @Test
    fun blockingShowsAtOnceAndUnblockingTakesItBack() = runBlocking {
        store.replaceSettings(SettingsDto())
        live.block("tom")
        assertTrue("block:tom" in api.calls)
        assertEquals(listOf("tom"), store.settings()?.blockedUserIds)
        live.block("tom")
        assertEquals("once", listOf("tom"), store.settings()?.blockedUserIds)
        live.unblock("tom")
        assertTrue("unblock:tom" in api.calls)
        assertEquals(emptyList<String>(), store.settings()?.blockedUserIds)
    }

    @Test
    fun aRefusedBlockIsUndone() = runBlocking {
        store.replaceSettings(SettingsDto(blockedUserIds = listOf("lea")))
        api.voidResult = Result.failure(ApiError.Http(400, "bad_request", "not a person"))
        try {
            live.block("tom")
            fail("expected the failure")
        } catch (_: ApiError) {
        }
        assertEquals(listOf("lea"), store.settings()?.blockedUserIds)
    }

    /** Only the person goes back: what a sync stored meanwhile stays. */
    @Test
    fun aRefusedBlockOnlyUndoesThatPerson() = runBlocking {
        store.replaceSettings(SettingsDto(blockedUserIds = listOf("lea")))
        api.blockHook = { store.replaceSettings(SettingsDto(autoSavePhotos = true, blockedUserIds = listOf("lea", "eve", "tom"))) }
        api.voidResult = Result.failure(ApiError.Transport("offline"))
        try {
            live.block("tom")
            fail("expected the failure")
        } catch (_: ApiError) {
        }
        assertEquals(listOf("lea", "eve"), store.settings()?.blockedUserIds)
        assertEquals(true, store.settings()?.autoSavePhotos)
    }

    @Test
    fun aRefusedUnblockBlocksAgain() = runBlocking {
        store.replaceSettings(SettingsDto(blockedUserIds = listOf("tom")))
        api.voidResult = Result.failure(ApiError.Transport("offline"))
        try {
            live.unblock("tom")
            fail("expected the failure")
        } catch (_: ApiError) {
        }
        assertEquals(listOf("tom"), store.settings()?.blockedUserIds)
    }

    @Test
    fun anOlderServerSaysBlocksAreUnavailable() = runBlocking {
        store.replaceSettings(SettingsDto(blockedUserIds = emptyList()))
        api.voidResult = Result.failure(ApiError.Http(404, "not_found", "no route"))
        for (action in listOf<suspend () -> Unit>({ live.block("tom") }, { live.report("m1", null, null) })) {
            try {
                action()
                fail("expected the failure")
            } catch (e: FeatureUnavailable) {
                assertEquals(FeatureUnavailable.Blocks, e)
                assertEquals("Ton serveur ne propose pas encore le signalement ni le blocage.", UserFacingError.message(e))
            }
        }
        assertEquals(emptyList<String>(), store.settings()?.blockedUserIds)
    }

    @Test
    fun aSendRefusedAsBlockedSaysSoUntilTheNextSuccessfulSend() = runBlocking {
        store.replaceSettings(SettingsDto(blockedUserIds = listOf("lea")))
        store.enqueueText("g", "coucou", null, Make.ME)
        api.sendHandler = { throw ApiError.Http(403, "blocked", "blocked") }
        live.outbox.flush()
        assertEquals("kept for when the conversation opens", mapOf("g" to setOf("lea")), live.cannotWrite.value)
        store.enqueueText("g", "re", null, Make.ME)
        api.sendHandler = { sent ->
            MessageDto(id = "s2", conversationId = sent.conversationId, seq = 2, authorId = Make.ME, kind = sent.kind,
                body = sent.body ?: "", clientId = sent.clientId, createdAt = Make.t0)
        }
        live.outbox.flush()
        assertEquals(emptyMap<String, Set<String>>(), live.cannotWrite.value)
    }

    @Test
    fun aReactionRefusedAsBlockedDoesNotThrowAndSaysSo() = runBlocking {
        store.replaceSettings(SettingsDto())
        api.voidResult = Result.failure(ApiError.Http(403, "blocked", "blocked"))
        live.toggleReaction("m1", "👍", isMine = false)
        assertEquals(mapOf("g" to emptySet<String>()), live.cannotWrite.value)
        // Blocking someone is a new list: the notice goes.
        api.voidResult = Result.success(Unit)
        live.block("tom")
        assertEquals(emptyMap<String, Set<String>>(), live.cannotWrite.value)
    }

    @Test
    fun reportingSendsTheReasonAndMayBlockTheAuthor() = runBlocking {
        store.replaceSettings(SettingsDto())
        live.report("m1", "  Insultes ", blockUserId = "tom")
        assertEquals(listOf("report:m1", "block:tom"), api.calls.filter { it.startsWith("report") || it.startsWith("block") })
        assertEquals(listOf<String?>("  Insultes "), api.reportReasons)
        assertEquals(listOf("tom"), store.settings()?.blockedUserIds)
    }

    @Test
    fun reportingAloneBlocksNobody() = runBlocking {
        live.report("m1", null, blockUserId = null)
        assertEquals(listOf("report:m1"), api.calls.filter { it.startsWith("report") || it.startsWith("block") })
    }
}

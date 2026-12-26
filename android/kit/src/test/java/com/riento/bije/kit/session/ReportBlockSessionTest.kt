package com.riento.bije.kit.session

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.Make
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
    private val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 5) }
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

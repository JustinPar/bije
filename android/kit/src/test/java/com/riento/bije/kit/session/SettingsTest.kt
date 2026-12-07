package com.riento.bije.kit.session

import android.content.Context
import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.ConversationSettingsDto
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.store.MetaKey
import com.riento.bije.kit.store.MySettings
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.observeSettings
import com.riento.bije.kit.waitUntil
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/**
 * My settings, the same on all my devices: store, `PATCH /settings`, my choices per conversation
 * (`PATCH /conversations/{id}/settings`), and the move of the old local value.
 */
@RunWith(RobolectricTestRunner::class)
class SettingsTest {
    private val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 5) }
    private val api = FakeApiClient()
    private val legacy = FakeLegacySettings(null)
    private val live = LiveSession(Make.ME, "http://localhost:8080", store, api, InMemoryTokenStore("tok"), FakeSocketClient(), legacySettings = legacy)

    private class FakeLegacySettings(@Volatile var value: Boolean?) : LegacySettingsSource {
        override fun showOthersStyles() = value
        override fun forget() { value = null }
    }

    private fun patches() = api.settingsBodies.map { it.toString() }

    @After
    fun tearDown() = live.stop()

    // Store

    @Test
    fun theDefaultsApplyAndTheTogglesAreHiddenUntilTheServerAnswered() = runBlocking {
        assertEquals("others' styles off by default", MySettings(SettingsDto(showOthersStyles = false), supported = false), store.observeSettings().first())
        store.replaceSettings(SettingsDto(showOthersStyles = true))
        assertEquals(MySettings(SettingsDto(showOthersStyles = true), supported = true), store.observeSettings().first())
        store.markSettingsUnsupported()
        assertEquals(MySettings(), store.observeSettings().first())
    }

    @Test
    fun logoutForgetsMySettings() {
        store.replaceSettings(SettingsDto(showOthersStyles = false))
        store.wipeAll()
        assertNull(store.settings())
    }

    @Test
    fun anUnreadableMirrorFallsBackToTheDefaults() = runBlocking {
        store.setMeta(MetaKey.SETTINGS, "not json")
        assertEquals(MySettings(), store.observeSettings().first())
    }

    // Changes from this device

    @Test
    fun aChangeSendsOnlyItsFieldAndStoresTheAnswer() = runBlocking<Unit> {
        store.replaceSettings(SettingsDto())
        live.updateSettings(showOthersStyles = true)
        assertEquals(listOf("""{"show_others_styles":true}"""), patches())
        assertEquals("the server's answer", SettingsDto(showOthersStyles = true), store.settings())
        live.updateSettings(showOthersStyles = true)
        assertEquals("no change, no request", 1, patches().size)
    }

    @Test
    fun aRefusedChangeIsUndoneAndAnOlderServerIsReported() = runBlocking<Unit> {
        store.replaceSettings(SettingsDto())
        api.updateSettingsResult = Result.failure(ApiError.Transport("offline"))
        try {
            live.updateSettings(showOthersStyles = true)
            fail("expected the transport error")
        } catch (_: ApiError.Transport) {
        }
        assertEquals(SettingsDto(), store.settings())
        api.updateSettingsResult = Result.failure(ApiError.Http(404, "not_found", ""))
        try {
            live.updateSettings(showOthersStyles = true)
            fail("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.Settings, e)
        }
        assertEquals(SettingsDto(), store.settings())
    }

    // My choice for one conversation

    private fun conversationPatches() = api.conversationSettingsBodies.map { (id, body) -> "$id $body" }

    @Test
    fun aConversationChoiceIsSentThenRemovedWithAnExplicitNull() = runBlocking<Unit> {
        store.replaceSettings(SettingsDto())
        live.setOthersStyles("g", true)
        assertEquals("the server's answer", SettingsDto(conversations = listOf(ConversationSettingsDto("g", true))), store.settings())
        assertTrue(store.settings()!!.showOthersStyles("g"))
        assertFalse("the general setting elsewhere", store.settings()!!.showOthersStyles("d"))
        live.setOthersStyles("g", true)
        assertEquals("no change, no request", 1, conversationPatches().size)
        live.setOthersStyles("g", null)
        assertEquals(listOf("""g {"show_others_styles":true}""", """g {"show_others_styles":null}"""), conversationPatches())
        assertEquals(SettingsDto(conversations = emptyList()), store.settings())
        assertTrue("the general settings route is not used", patches().isEmpty())
    }

    @Test
    fun aRefusedConversationChoiceIsUndoneAndAnOlderServerIsReported() = runBlocking<Unit> {
        val before = SettingsDto(showOthersStyles = true, conversations = listOf(ConversationSettingsDto("g", false)))
        store.replaceSettings(before)
        api.updateSettingsResult = Result.failure(ApiError.Transport("offline"))
        try {
            live.setOthersStyles("g", null)
            fail("expected the transport error")
        } catch (_: ApiError.Transport) {
        }
        assertEquals("back to the server's settings", before, store.settings())
        api.updateSettingsResult = Result.failure(ApiError.Http(404, "not_found", ""))
        try {
            live.setOthersStyles("g", true)
            fail("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.Settings, e)
        }
        assertEquals(before, store.settings())
    }

    @Test
    fun aConversationChoiceShowsBeforeTheServerAnswers() = runBlocking<Unit> {
        store.replaceSettings(SettingsDto())
        val answer = CompletableDeferred<Unit>()
        api.conversationSettingsGate = answer
        val change = launch(Dispatchers.IO) { live.setOthersStyles("g", true) }
        waitUntil("shown at once") { store.settings()?.othersStylesChoice("g") == true }
        answer.complete(Unit)
        change.join()
        assertEquals(SettingsDto(conversations = listOf(ConversationSettingsDto("g", true))), store.settings())
    }

    // The old local value

    @Test
    fun thePreferenceIsReadFromTheAppsOldKeyThenForgotten() {
        val prefs = RuntimeEnvironment.getApplication().getSharedPreferences(LegacySettings.PREFS_NAME, Context.MODE_PRIVATE)
        assertEquals("bije.prefs", LegacySettings.PREFS_NAME)
        val source = SharedPreferencesLegacySettings(prefs)
        assertNull(source.showOthersStyles())
        prefs.edit().putBoolean("showOthersMessageStyles", false).commit()
        assertEquals(false, source.showOthersStyles())
        source.forget()
        assertNull(source.showOthersStyles())
    }

    /** Since the server's 2026-10-20 reset, its « affichés » is a choice made on some device: it stays. */
    @Test
    fun theLocalValueIsForgottenWithoutRequestOnceTheServerAnswered() = runBlocking<Unit> {
        legacy.value = false
        api.serverSettings = SettingsDto(showOthersStyles = true)
        assertTrue(live.syncNow())
        waitUntil("local value forgotten") { legacy.value == null }
        assertTrue(patches().isEmpty())
        assertEquals(SettingsDto(showOthersStyles = true), store.settings())
    }

    @Test
    fun anOlderServerKeepsTheLocalValueForLater() = runBlocking<Unit> {
        legacy.value = false
        api.settingsResults += Result.failure(ApiError.Http(404, "not_found", ""))
        assertTrue(live.syncNow())
        Thread.sleep(100)
        assertEquals(false, legacy.value)
        assertTrue(patches().isEmpty())
        assertNull(store.settings())
    }
}

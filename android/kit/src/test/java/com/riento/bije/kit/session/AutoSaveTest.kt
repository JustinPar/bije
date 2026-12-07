package com.riento.bije.kit.session

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.AutoSaveOverride
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.SharedPage
import com.riento.bije.kit.model.SharedTab
import com.riento.bije.kit.model.SyncResponse
import com.riento.bije.kit.model.VideoDto
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.presentation.AutoSavePhoto
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.waitUntil
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** « Enregistrer les photos reçues »: the settings it reads and changes, and the photos the session offers to save. */
@RunWith(RobolectricTestRunner::class)
class AutoSaveTest {
    private val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 5) }
    private val api = FakeApiClient()
    @Volatile private var wifi = true
    private val live = LiveSession(
        Make.ME, "http://localhost:8080", store, api, InMemoryTokenStore("tok"), FakeSocketClient(), isUnmetered = { wifi },
    )
    private val offered = CopyOnWriteArrayList<AutoSavePhoto>()
    private val collecting = CoroutineScope(Dispatchers.IO)
    private var nextEvent = 6L

    init {
        collecting.launch { live.autoSaves.collect { offered += it } }
    }

    @After
    fun tearDown() {
        collecting.cancel()
        live.stop()
    }

    private fun photo(id: String, author: String = "tom", animated: Boolean = false) =
        Make.message(id, "g", nextEvent, author = author, body = "", kind = "image").copy(
            mediaId = "media-$id", image = ImageDto(if (animated) "image/gif" else "image/jpeg", 10, 10, animated),
        )

    private fun video(id: String, author: String = "tom") =
        Make.message(id, "g", nextEvent, author = author, body = "", kind = "video").copy(
            mediaId = "media-$id", video = VideoDto(42_000, 720, 1280, 1000, "video/mp4", poster = true),
        )

    /** One sync that receives [messages] as `message.new` events. */
    private fun receive(vararg messages: MessageDto) {
        val events = messages.map { Make.event(nextEvent++, EventPayload.MessageNew(it), it.conversationId) }
        api.syncResults += Result.success(SyncResponse(events, cursor = nextEvent - 1))
        runBlocking { assertTrue(live.syncNow()) }
    }

    private fun accountOn(on: Boolean = true) {
        store.replaceSettings(SettingsDto(autoSavePhotos = on))
        api.serverSettings = SettingsDto(autoSavePhotos = on)
    }

    private fun videosOn() {
        store.replaceSettings(SettingsDto(autoSavePhotos = true, autoSaveVideos = true))
        api.serverSettings = SettingsDto(autoSavePhotos = true, autoSaveVideos = true)
    }

    // What the sync offers

    @Test
    fun aReceivedPhotoIsOfferedOnceEvenIfTwoSyncsBringIt() {
        accountOn()
        val p1 = photo("p1")
        receive(p1)
        waitUntil("the photo is offered") { offered.size == 1 }
        assertEquals(AutoSavePhoto("media-p1", "g", p1.createdAt, "image/jpeg"), offered.single())
        receive(p1.copy(editedAt = Make.t0))
        Thread.sleep(100)
        assertEquals(1, offered.size)
    }

    @Test
    fun offByDefault() {
        receive(photo("p1"))
        Thread.sleep(100)
        assertTrue(offered.isEmpty())
    }

    @Test
    fun neitherMineNorAGifNorAnAlreadySavedPhoto() {
        accountOn()
        store.markSaved("media-saved")
        receive(photo("mine", author = Make.ME), photo("gif", animated = true), photo("saved"), photo("still"))
        waitUntil("the still photo is offered") { offered.isNotEmpty() }
        Thread.sleep(100)
        assertEquals(listOf("media-still"), offered.map { it.mediaId })
    }

    @Test
    fun theConversationsChoiceWins() {
        store.replaceSettings(SettingsDto(autoSavePhotos = false, autoSavePhotosOverrides = listOf(AutoSaveOverride("g", true))))
        api.serverSettings = store.settings()!!
        receive(photo("p1"))
        waitUntil("the photo is offered") { offered.size == 1 }
    }

    @Test
    fun aSnapshotIsHistoryAndOffersNothing() {
        accountOn()
        api.syncResults += Result.success(SyncResponse(snapshot = Make.snapshot(listOf(photo("old"))), cursor = 20))
        runBlocking { assertTrue(live.syncNow()) }
        Thread.sleep(100)
        assertTrue(offered.isEmpty())
    }

    @Test
    fun aReceivedVideoIsOfferedOnTheWiFiWithTheVideosSwitch() {
        videosOn()
        val v1 = video("v1")
        receive(v1, video("mine", author = Make.ME))
        waitUntil("the video is offered") { offered.size == 1 }
        Thread.sleep(100)
        assertEquals(listOf(AutoSavePhoto("media-v1", "g", v1.createdAt, "video/mp4", isVideo = true)), offered.toList())
    }

    @Test
    fun aVideoIsNotOfferedOnMobileDataNorLaterOnTheWiFi() {
        videosOn()
        wifi = false
        val v1 = video("v1")
        receive(v1, photo("p1"))
        waitUntil("the photo is offered") { offered.isNotEmpty() }
        wifi = true
        receive(photo("p2"))
        waitUntil("the second photo is offered") { offered.size == 2 }
        Thread.sleep(100)
        assertEquals("no queue for later", listOf("media-p1", "media-p2"), offered.map { it.mediaId })
    }

    @Test
    fun withoutTheVideosSwitchOnlyPhotos() {
        accountOn()
        receive(video("v1"), photo("p1"))
        waitUntil("the photo is offered") { offered.isNotEmpty() }
        Thread.sleep(100)
        assertEquals(listOf("media-p1"), offered.map { it.mediaId })
    }

    // Settings

    @Test
    fun theVideosSwitchSendsOnlyItsFieldAndAnOlderServerIsReported() = runBlocking<Unit> {
        store.replaceSettings(SettingsDto())
        live.updateSettings(autoSaveVideos = true)
        assertEquals(listOf("""{"auto_save_videos":true}"""), api.settingsBodies.map { it.toString() })
        assertEquals(SettingsDto(autoSaveVideos = true), store.settings())
        store.replaceSettings(SettingsDto())
        api.serverSettings = SettingsDto()
        api.settingsPatchIgnores = setOf("auto_save_videos")
        try {
            live.updateSettings(autoSaveVideos = true)
            fail("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.Settings, e)
        }
    }

    @Test
    fun theAccountSwitchSendsOnlyItsField() = runBlocking<Unit> {
        store.replaceSettings(SettingsDto())
        live.updateSettings(autoSavePhotos = true)
        assertEquals(listOf("""{"auto_save_photos":true}"""), api.settingsBodies.map { it.toString() })
        assertEquals(SettingsDto(autoSavePhotos = true), store.settings())
    }

    @Test
    fun aServerThatIgnoresTheSwitchIsReported() = runBlocking<Unit> {
        store.replaceSettings(SettingsDto())
        api.settingsPatchIgnores = setOf("auto_save_photos")
        try {
            live.updateSettings(autoSavePhotos = true)
            fail("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.Settings, e)
        }
        assertEquals("the server's answer", SettingsDto(), store.settings())
    }

    @Test
    fun theConversationsChoiceIsStoredAtOnceThenSent() = runBlocking<Unit> {
        store.replaceSettings(SettingsDto(autoSavePhotosOverrides = listOf(AutoSaveOverride("z", false))))
        live.setConversationAutoSave("g", true)
        assertEquals(listOf(AutoSaveOverride("g", true), AutoSaveOverride("z", false)), store.settings()!!.autoSavePhotosOverrides)
        live.setConversationAutoSave("g", true)
        assertEquals("no change, no request", listOf("g" to true), api.autoSaveCalls.toList())
        live.setConversationAutoSave("g", null)
        assertEquals(listOf(AutoSaveOverride("z", false)), store.settings()!!.autoSavePhotosOverrides)
        assertEquals(listOf("g" to true, "g" to null), api.autoSaveCalls.toList())
    }

    @Test
    fun aRefusedChoiceIsUndoneAndAnOlderServerIsReported() = runBlocking<Unit> {
        store.replaceSettings(SettingsDto())
        api.autoSaveResult = Result.failure(ApiError.Transport("offline"))
        try {
            live.setConversationAutoSave("g", false)
            fail("expected the transport error")
        } catch (_: ApiError.Transport) {
        }
        assertEquals(SettingsDto(), store.settings())
        api.autoSaveResult = Result.failure(ApiError.Http(404, "not_found", ""))
        try {
            live.setConversationAutoSave("g", false)
            fail("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.Settings, e)
        }
        assertEquals(SettingsDto(), store.settings())
    }

    // The tabs

    @Test
    fun aTabsPageComesFromTheServerAndAnOlderServerIsReported() = runBlocking<Unit> {
        api.sharedPages["media:newest"] = Result.success(SharedPage(listOf(photo("p1"))))
        assertEquals(listOf("p1"), live.shared("g", SharedTab.MEDIA, null).messages.map { it.id })
        api.sharedPages["files:12"] = Result.failure(ApiError.Http(404, "not_found", ""))
        try {
            live.shared("g", SharedTab.FILES, 12)
            fail("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.SharedMedia, e)
        }
        assertEquals("Ton serveur ne propose pas encore « Médias, liens et fichiers ».", UserFacingError.message(FeatureUnavailable.SharedMedia))
    }
}

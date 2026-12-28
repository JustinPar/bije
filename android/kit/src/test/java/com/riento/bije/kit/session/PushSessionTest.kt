package com.riento.bije.kit.session

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.ReadPayload
import com.riento.bije.kit.model.SessionResponse
import com.riento.bije.kit.model.SyncResponse
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.presentation.ReadNotifications
import com.riento.bije.kit.store.MetaKey
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.waitUntil
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** The FCM token at each session start and on renewal, and the sync of a push (#74). */
@RunWith(RobolectricTestRunner::class)
class PushSessionTest {
    private val store = Store.inMemory()
    private val tokens = InMemoryTokenStore()
    private val api = FakeApiClient()

    @Volatile
    private var deviceToken: String? = "fcm-1"
    private val controller = SessionController(
        store, tokens,
        SessionDependencies(
            makeApi = { _, _, _ -> api },
            makeSocket = { _, _ -> FakeSocketClient() },
            pushTokens = object : PushTokenSource {
                override suspend fun token() = deviceToken
            },
        ),
    )
    private var other: LiveSession? = null

    init {
        api.sessionResult = Result.success(SessionResponse("a".repeat(64), Make.user(Make.ME, "Moi"), "dev1"))
        // The address of an earlier login: the app has no built-in server (#5).
        store.setMeta(MetaKey.SERVER_URL, "http://localhost:8080")
    }

    @After
    fun tearDown() {
        controller.live.value?.stop()
        other?.stop()
    }

    private fun pushTokenCalls() = api.calls.filter { it.startsWith("pushToken:") }

    @Test
    fun signingInPostsTheToken() = runBlocking<Unit> {
        controller.login(controller.serverUrl, "Moi", "12345678", null)
        waitUntil("token posted") { pushTokenCalls().isNotEmpty() }
        assertEquals(listOf("pushToken:fcm-1"), pushTokenCalls())
    }

    /** The push relay (#13): the account's key goes with the token; a key gained since an older post posts again. */
    @Test
    fun theAccountsPushKeyGoesWithTheToken() {
        val keyed = SessionController(
            store, tokens,
            SessionDependencies(
                makeApi = { _, _, _ -> api }, makeSocket = { _, _ -> FakeSocketClient() },
                pushTokens = object : PushTokenSource { override suspend fun token() = deviceToken },
                pushKey = com.riento.bije.kit.push.PushKey("cHVi", "key-1"),
            ),
        )
        tokens.save("tok")
        store.setMeta(MetaKey.ME_USER_ID, Make.ME)
        store.setMeta(MetaKey.PUSH_TOKEN_POSTED, "fcm-1") // posted by the app before the relay
        keyed.appIsActive = false
        keyed.restore()
        other = keyed.live.value
        waitUntil("posted again with the key") { pushTokenCalls() == listOf("pushToken:fcm-1:key-1") }
        waitUntil("marker") { store.meta(MetaKey.PUSH_TOKEN_POSTED) == "fcm-1|key-1" }
    }

    @Test
    fun everyLaunchWithAStoredSessionPostsItAgain() {
        tokens.save("tok")
        store.setMeta(MetaKey.ME_USER_ID, Make.ME)
        controller.restore()
        waitUntil("token posted") { pushTokenCalls() == listOf("pushToken:fcm-1") }
    }

    /**
     * A launch by a push (#309): the server that pushed has the token, and a renewal comes through `onNewToken`.
     * It is posted at the first foreground of the process, once.
     */
    @Test
    fun aLaunchInTheBackgroundPostsItAtTheFirstForeground() {
        tokens.save("tok")
        store.setMeta(MetaKey.ME_USER_ID, Make.ME)
        store.setMeta(MetaKey.PUSH_TOKEN_POSTED, "fcm-1")
        controller.appIsActive = false
        controller.restore()
        Thread.sleep(100)
        assertTrue("nothing in the background", pushTokenCalls().isEmpty())
        controller.appIsActive = true
        waitUntil("token posted") { pushTokenCalls() == listOf("pushToken:fcm-1") }
        controller.appIsActive = false
        controller.appIsActive = true
        Thread.sleep(100)
        assertEquals(listOf("pushToken:fcm-1"), pushTokenCalls())
    }

    /** The token changed since it was last posted: the server would push to a dead token, so it goes out in the background too. */
    @Test
    fun aLaunchInTheBackgroundPostsAChangedToken() {
        tokens.save("tok")
        store.setMeta(MetaKey.ME_USER_ID, Make.ME)
        store.setMeta(MetaKey.PUSH_TOKEN_POSTED, "fcm-0")
        controller.appIsActive = false
        controller.restore()
        waitUntil("token posted in the background") { pushTokenCalls() == listOf("pushToken:fcm-1") }
        waitUntil("remembered") { store.meta(MetaKey.PUSH_TOKEN_POSTED) == "fcm-1" }
    }

    @Test
    fun aPostedTokenIsRemembered() = runBlocking<Unit> {
        controller.login(controller.serverUrl, "Moi", "12345678", null)
        waitUntil("remembered") { store.meta(MetaKey.PUSH_TOKEN_POSTED) == "fcm-1" }
    }

    @Test
    fun noTokenNothingPosted() = runBlocking<Unit> {
        deviceToken = null
        controller.login(controller.serverUrl, "Moi", "12345678", null)
        waitUntil("start sync") { api.syncSinces.isNotEmpty() }
        Thread.sleep(100)
        assertTrue(pushTokenCalls().isEmpty())
    }

    @Test
    fun aRenewedTokenIsPostedAndAFailureStaysQuiet() = runBlocking<Unit> {
        controller.login(controller.serverUrl, "Moi", "12345678", null)
        val live = controller.live.value!!
        waitUntil("first token") { pushTokenCalls().size == 1 }
        live.registerPushToken("fcm-2")
        assertEquals("pushToken:fcm-2", pushTokenCalls().last())
        api.voidResult = Result.failure(ApiError.Transport("offline"))
        live.registerPushToken("fcm-3") // does not throw
        assertEquals(3, pushTokenCalls().size)
    }

    @Test
    fun pushSyncsThenGivesTheReadPositions() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(lastSeq = 12, myLastRead = 2), cursor = 5)
        api.syncResults += Result.success(
            SyncResponse(events = listOf(Make.event(6, EventPayload.ReadUpdated(ReadPayload("g", Make.ME, 9)), "g")), cursor = 6),
        )
        val live = LiveSession(Make.ME, "http://localhost:8080", store, api, InMemoryTokenStore("tok"), FakeSocketClient())
        other = live
        val outcome = live.handleRemoteNotification()
        assertTrue(outcome.synced)
        assertEquals("read on another device", ReadNotifications.Position(lastReadSeq = 9, lastSeq = 12), outcome.positions["g"])
    }

    @Test
    fun aFailedPushSyncStillGivesThePositions() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(lastSeq = 12, myLastRead = 2), cursor = 5)
        api.syncResults += Result.failure(ApiError.Transport("offline"))
        val live = LiveSession(Make.ME, "http://localhost:8080", store, api, InMemoryTokenStore("tok"), FakeSocketClient())
        other = live
        val outcome = live.handleRemoteNotification()
        assertFalse(outcome.synced)
        assertEquals(2L, outcome.positions["g"]?.lastReadSeq)
    }
}

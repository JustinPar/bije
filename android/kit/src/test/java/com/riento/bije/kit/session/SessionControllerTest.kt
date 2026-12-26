package com.riento.bije.kit.session

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.SessionResponse
import com.riento.bije.kit.model.SyncResponse
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.ApiHooks
import com.riento.bije.kit.store.MetaKey
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.longOf
import com.riento.bije.kit.waitUntil
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class SessionControllerTest {
    private val tokenA = "a".repeat(64)
    private val tokenB = "b".repeat(64)
    private val store = Store.inMemory()
    private val tokens = InMemoryTokenStore()
    private val api = FakeApiClient()
    private val sockets = mutableListOf<FakeSocketClient>()
    private val hooks = mutableListOf<ApiHooks>()
    private val apiUrls = mutableListOf<String>()
    private val socketUrls = mutableListOf<String>()
    private val controller = SessionController(
        store, tokens,
        SessionDependencies(
            makeApi = { url, _, h -> apiUrls += url; hooks += h; api },
            makeSocket = { url, _ -> socketUrls += url; FakeSocketClient().also { sockets += it } },
        ),
    )

    init {
        api.sessionResult = Result.success(SessionResponse(tokenA, Make.user(Make.ME, "Moi"), "dev1"))
        // The address of an earlier login: the app has no built-in server (#5).
        store.setMeta(MetaKey.SERVER_URL, "http://localhost:8080")
    }

    @After
    fun tearDown() {
        controller.live.value?.stop()
    }

    private fun registerDefault() = runBlocking {
        controller.register(controller.serverUrl, "9f86d081884c7d65", "Moi", "12345678", null)
    }

    @Test
    fun registerWithAFullLinkStoresTokenAndMetaAndStartsTheSession() = runBlocking<Unit> {
        controller.register("https://bije.example.org/", "Rejoins : https://bije.example.org/invite/9f86d081884c7d65 !", " Moi ", "12345678", "Pixel")
        assertEquals(SessionController.Phase.ACTIVE, controller.phase.value)
        assertEquals(tokenA, tokens.token())
        assertEquals(Make.ME, store.meta(MetaKey.ME_USER_ID))
        assertEquals("dev1", store.meta(MetaKey.DEVICE_ID))
        assertEquals("https://bije.example.org", store.meta(MetaKey.SERVER_URL))
        assertEquals("9f86d081884c7d65", api.registerBodies.first()["invite_code"]!!.jsonPrimitive.content)
        assertEquals("Moi", api.registerBodies.first()["display_name"]!!.jsonPrimitive.content)
        assertEquals(listOf("https://bije.example.org", "https://bije.example.org"), apiUrls)
        assertEquals(listOf("wss://bije.example.org/ws"), socketUrls)
        assertEquals(listOf("start"), sockets.last().log.toList())
    }

    @Test
    fun unusableServerOrBadInviteNeverReachTheServer() = runBlocking<Unit> {
        try {
            controller.register("ftp://x", "9f86d081884c7d65", "Moi", "12345678", null); fail()
        } catch (e: OnboardingError) {
            assertEquals(OnboardingError.InvalidServerUrl, e)
        }
        try {
            controller.register(controller.serverUrl, "pas un code", "Moi", "12345678", null); fail()
        } catch (e: OnboardingError) {
            assertEquals(OnboardingError.InvalidInvite, e)
        }
        assertTrue(api.calls.isEmpty())
    }

    /** #5: no built-in server; the field names it, else (sign-up only) the invite link. */
    @Test
    fun theServerComesFromTheInviteLinkOrTheField() = runBlocking<Unit> {
        store.setMeta(MetaKey.SERVER_URL, null)
        assertNull(controller.serverUrl)
        for (blank in listOf(null, " ")) {
            try {
                controller.register(blank, "9f86d081884c7d65", "Moi", "12345678", null); fail()
            } catch (e: OnboardingError) {
                assertEquals(OnboardingError.MissingServerUrl, e)
            }
            try {
                controller.login(blank, "Moi", "12345678", null); fail()
            } catch (e: OnboardingError) {
                assertEquals(OnboardingError.MissingServerUrl, e)
            }
        }
        assertTrue(api.calls.isEmpty())
        controller.register(null, "https://bije.example.org/invite/9f86d081884c7d65", "Moi", "12345678", null)
        assertEquals("https://bije.example.org", store.meta(MetaKey.SERVER_URL))
        controller.logout()
        assertEquals("the last address is offered after a logout", "https://bije.example.org", controller.serverUrl)
        controller.register("bije.example.net", "bije.example.org/invite/9f86d081884c7d65", "Moi", "12345678", null)
        assertEquals("the visible field wins over the link", "https://bije.example.net", store.meta(MetaKey.SERVER_URL))
    }

    /** #5: an unusable field is refused even beside a full link, before any request. */
    @Test
    fun anUnusableFieldIsRefusedEvenBesideALink() = runBlocking<Unit> {
        for (bad in listOf("https://a.b@evil.example", "https://evil.example/https://bije.example.org")) {
            try {
                controller.register(bad, "https://bije.example.org/invite/9f86d081884c7d65", "Moi", "12345678", null); fail()
            } catch (e: OnboardingError) {
                assertEquals(OnboardingError.InvalidServerUrl, e)
            }
        }
        assertTrue(api.calls.isEmpty())
    }

    @Test
    fun restoreWithoutAServerStaysOnboardingAndForgetsTheToken() {
        store.setMeta(MetaKey.SERVER_URL, null)
        tokens.save("tok")
        store.setMeta(MetaKey.ME_USER_ID, Make.ME)
        controller.restore()
        assertEquals(SessionController.Phase.ONBOARDING, controller.phase.value)
        assertNull("a token without its server is useless", tokens.token())
    }

    @Test
    fun restoreResumesWithoutNetwork() {
        tokens.save("tok")
        store.setMeta(MetaKey.ME_USER_ID, Make.ME)
        controller.restore()
        assertEquals(SessionController.Phase.ACTIVE, controller.phase.value)
        assertEquals(Make.ME, controller.live.value?.me)
        assertFalse(api.calls.any { it == "login" || it == "register" })
    }

    @Test
    fun backgroundLaunchKeepsTheSocketClosedUntilTheAppIsActive() {
        tokens.save("tok")
        store.setMeta(MetaKey.ME_USER_ID, Make.ME)
        controller.appIsActive = false
        controller.restore()
        val socket = sockets.last()
        Thread.sleep(50)
        // No sync of its own either: a push syncs for itself (#309).
        assertEquals(0, api.syncSinces.size)
        assertFalse(socket.log.contains("start"))
        controller.appIsActive = true
        assertEquals(listOf("start"), socket.log.toList())
        waitUntil("foreground sync") { api.syncSinces.size == 1 }
        controller.appIsActive = false
        assertEquals(listOf("start", "stop"), socket.log.toList())
    }

    @Test
    fun revokedTokenSendsBackToOnboardingAndWipesEverything() = runBlocking<Unit> {
        registerDefault()
        val live = controller.live.value!!
        val socket = sockets.last()
        waitUntil("initial sync") { api.syncSinces.size == 1 }
        store.applySnapshot(Make.snapshot(listOf(Make.message("m1", "g", 1))), cursor = 3)
        api.syncResults += Result.failure(ApiError.Http(401, "invalid_credentials", "invalid or missing token"))
        live.syncNow()
        assertEquals(SessionController.Phase.ONBOARDING, controller.phase.value)
        assertNull(controller.live.value)
        assertNull(tokens.token())
        assertNull(store.meta(MetaKey.ME_USER_ID))
        assertEquals(0L, store.db.read { it.longOf("SELECT COUNT(*) FROM messages") })
        assertTrue(socket.log.contains("stop"))
    }

    @Test
    fun unauthorizedHookForTheCurrentTokenEndsTheSessionOnce() {
        registerDefault()
        var ended = 0
        controller.onSessionEnded = { ended += 1 }
        hooks.last().onUnauthorized(tokenA)
        hooks.last().onUnauthorized(tokenA)
        assertEquals(SessionController.Phase.ONBOARDING, controller.phase.value)
        assertEquals(1, ended)
        assertNull(tokens.token())
        controller.endSession()
        assertEquals("endSession is idempotent", 1, ended)
    }

    @Test
    fun unauthorizedHookForAnotherTokenIsIgnored() {
        registerDefault()
        hooks.last().onUnauthorized("stale")
        assertEquals(SessionController.Phase.ACTIVE, controller.phase.value)
        assertEquals(tokenA, tokens.token())
    }

    @Test
    fun late401FromAnEndedSessionLeavesTheNewSessionAlone() = runBlocking<Unit> {
        registerDefault()
        val first = controller.live.value!!
        val firstHooks = hooks.last()
        controller.logout()
        api.sessionResult = Result.success(SessionResponse(tokenB, Make.user(Make.ME, "Moi"), "dev2"))
        registerDefault()
        val second = controller.live.value
        firstHooks.onUnauthorized(tokenA)
        first.onUnauthorized()
        assertEquals(SessionController.Phase.ACTIVE, controller.phase.value)
        assertSame(second, controller.live.value)
        assertEquals(tokenB, tokens.token())
    }

    @Test
    fun loginRejectedWith401NeverWipes() = runBlocking<Unit> {
        store.setMeta(MetaKey.SERVER_URL, "https://bije.example.org")
        store.saveUsers(listOf(Make.user("tom", "Tom")))
        var ended = false
        controller.onSessionEnded = { ended = true }
        val rejected = ApiError.Http(401, "invalid_credentials", "")
        api.sessionResult = Result.failure(rejected)
        try {
            controller.login(controller.serverUrl, "Moi", "12345678", null); fail("expected invalid_credentials")
        } catch (e: ApiError) {
            assertEquals(rejected, e)
        }
        hooks.last().onUnauthorized("anything")
        assertEquals(SessionController.Phase.ONBOARDING, controller.phase.value)
        assertFalse(ended)
        assertEquals("https://bije.example.org", store.meta(MetaKey.SERVER_URL))
        assertEquals(1L, store.db.read { it.longOf("SELECT COUNT(*) FROM users") })
    }

    @Test
    fun logoutCallsServerThenWipes() = runBlocking<Unit> {
        registerDefault()
        var ended = false
        controller.onSessionEnded = { ended = true }
        controller.logout()
        assertTrue(api.calls.contains("logout"))
        assertEquals(SessionController.Phase.ONBOARDING, controller.phase.value)
        assertNull(tokens.token())
        assertTrue(ended)
    }

    /** #288: leaving Settings cancels its scope while the server is slow; the local logout still happens. */
    @Test
    fun logoutCancelledDuringTheServerCallStillEndsTheSession() = runBlocking<Unit> {
        registerDefault()
        api.logoutGate = CompletableDeferred()
        val job = launch(start = CoroutineStart.UNDISPATCHED) { controller.logout() }
        assertTrue(api.calls.contains("logout"))
        job.cancelAndJoin()
        assertEquals(SessionController.Phase.ONBOARDING, controller.phase.value)
        assertNull(tokens.token())
        assertNull(controller.live.value)
    }

    /** #86: deletion confirmed by the password, then the same cleanup as a logout. */
    @Test
    fun deleteAccountSendsThePasswordThenWipes() = runBlocking<Unit> {
        registerDefault()
        store.saveUsers(listOf(Make.user("tom", "Tom")))
        var ended = false
        controller.onSessionEnded = { ended = true }
        controller.deleteAccount("12345678")
        assertEquals(listOf("12345678"), api.deleteMePasswords)
        assertEquals(SessionController.Phase.ONBOARDING, controller.phase.value)
        assertNull(controller.live.value)
        assertNull(tokens.token())
        assertNull(store.meta(MetaKey.ME_USER_ID))
        assertEquals(0L, store.db.read { it.longOf("SELECT COUNT(*) FROM users") })
        assertTrue(ended)
    }

    /** A wrong password is an answer to the form: the session and the cache stay. */
    @Test
    fun deleteAccountWithAWrongPasswordKeepsTheSession() = runBlocking<Unit> {
        registerDefault()
        val live = controller.live.value
        val rejected = ApiError.Http(401, "invalid_credentials", "invalid password")
        api.deleteMeResult = Result.failure(rejected)
        try {
            controller.deleteAccount("nope"); fail("expected invalid_credentials")
        } catch (e: ApiError) {
            assertEquals(rejected, e)
        }
        hooks.last().onUnauthorized(tokenA)
        assertEquals(SessionController.Phase.ACTIVE, controller.phase.value)
        assertSame(live, controller.live.value)
        assertEquals(tokenA, tokens.token())
        assertEquals(Make.ME, store.meta(MetaKey.ME_USER_ID))
    }

    @Test
    fun syncResultIsIgnoredOnceTheSessionEnded() = runBlocking<Unit> {
        api.syncResults += Result.success(SyncResponse(cursor = 1))
        registerDefault()
        controller.endSession()
        assertFalse(controller.live.value != null)
    }
}

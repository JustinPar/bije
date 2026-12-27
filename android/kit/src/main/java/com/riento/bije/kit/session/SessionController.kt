package com.riento.bije.kit.session

import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.Requests
import com.riento.bije.kit.model.SessionResponse
import com.riento.bije.kit.net.ApiClient
import com.riento.bije.kit.net.ApiHooks
import com.riento.bije.kit.net.SocketClient
import com.riento.bije.kit.realtime.ConnectivityMonitor
import com.riento.bije.kit.store.MetaKey
import com.riento.bije.kit.store.Store
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.emptyFlow

/** How a session builds its network clients: real ones in the app, fakes in tests. */
data class SessionDependencies(
    val makeApi: (baseUrl: String, tokens: TokenStore, hooks: ApiHooks) -> ApiClient,
    val makeSocket: (webSocketUrl: String, tokens: TokenStore) -> SocketClient,
    val networkUpdates: () -> Flow<Boolean> = { emptyFlow() },
    /** null: no push (tests, or a build without Firebase). */
    val pushTokens: PushTokenSource? = null,
    /** The settings this phone kept before they moved to the server; null in tests. */
    val legacySettings: LegacySettingsSource? = null,
    /** Whether the phone is on an unmetered network now (#358); false in tests. */
    val isUnmetered: () -> Boolean = { false },
    /** This account's push relay key (#13); null in tests. */
    val pushKey: com.riento.bije.kit.push.PushKey? = null,
    /** « Notifications de ce serveur » (multi-server): off, the FCM token is not posted to this server. */
    val pushEnabled: () -> Boolean = { true },
)

/** Onboarding ⇄ logged in (BijeKit `SessionController`). Owns the token and the [LiveSession]. */
class SessionController(
    private val store: Store,
    private val tokens: TokenStore,
    private val dependencies: SessionDependencies,
) {
    enum class Phase { ONBOARDING, ACTIVE }

    private val _phase = MutableStateFlow(Phase.ONBOARDING)
    val phase: StateFlow<Phase> = _phase
    private val _live = MutableStateFlow<LiveSession?>(null)
    val live: StateFlow<LiveSession?> = _live

    /** Called when a session ends (logout, revoked device, any 401). */
    var onSessionEnded: () -> Unit = {}

    /** Whether the app is in the foreground; forwarded to the live session. */
    var appIsActive: Boolean = true
        set(value) {
            if (field == value) return
            field = value
            val live = _live.value ?: return
            if (value) live.enterForeground() else live.enterBackground()
        }

    /**
     * The server of the last login (or saved on the onboarding screen), kept across logouts so the next login
     * offers it; null on a fresh install: the app has no built-in server (#5).
     */
    val serverUrl: String? get() = store.meta(MetaKey.SERVER_URL)?.let(AppConfig::normalizedServerUrl)

    /** Saves the « Serveur » field before signing in, so the next launch shows it. */
    fun rememberServerUrl(raw: String) {
        val url = AppConfig.normalizedServerUrl(raw) ?: throw OnboardingError.InvalidServerUrl
        store.setMeta(MetaKey.SERVER_URL, url)
    }

    /** App launch: resume the stored session, if any, without any network round trip. */
    @Synchronized
    fun restore() {
        if (_live.value != null || tokens.token() == null) return
        val me = store.meta(MetaKey.ME_USER_ID) ?: return
        // A token without its server can never be used: forget it (#5).
        val server = serverUrl ?: return tokens.clear()
        activate(me, server)
    }

    /**
     * The visible « Adresse du serveur » field ([serverUrl]) names the server; when it is blank, the invite link's
     * server; with neither, [OnboardingError.MissingServerUrl] before any request (#5).
     */
    suspend fun register(serverUrl: String?, invite: String, displayName: String, password: String, deviceName: String?) {
        val link = InviteLink.parse(invite) ?: throw OnboardingError.InvalidInvite
        val code = link.code
        val server = if (serverUrl.isNullOrBlank()) link.server ?: throw OnboardingError.MissingServerUrl
        else resolvedServer(serverUrl)
        // No hooks: a 401 here is a wrong answer to this form, never a dead session.
        val api = dependencies.makeApi(server, tokens, ApiHooks())
        // The form only signs up once « J'accepte les conditions d'utilisation » is ticked (#3).
        val session = api.register(Requests.register(code, displayName.trim(), password, deviceName, acceptedTerms = true))
        begin(session, server)
    }

    suspend fun login(serverUrl: String?, displayName: String, password: String, deviceName: String?) {
        val server = resolvedServer(serverUrl)
        val api = dependencies.makeApi(server, tokens, ApiHooks())
        val session = api.login(Requests.login(displayName.trim(), password, deviceName))
        begin(session, server)
    }

    private fun resolvedServer(raw: String?): String {
        if (raw.isNullOrBlank()) throw OnboardingError.MissingServerUrl
        return AppConfig.normalizedServerUrl(raw) ?: throw OnboardingError.InvalidServerUrl
    }

    /**
     * Tells the server, then always ends the session locally, even when the caller's scope is cancelled
     * during the server call (leaving Settings while the network is slow, #288).
     */
    suspend fun logout() {
        try {
            _live.value?.let { suspendRunCatching { it.api.logout() } }
        } finally {
            endSession()
        }
    }

    /**
     * `DELETE /users/me` (#86), then the same local cleanup as a logout. A wrong password throws
     * 401 `invalid_credentials` and leaves the session as it was.
     */
    suspend fun deleteAccount(password: String) {
        val live = _live.value ?: return
        // No hooks: a 401 here is a wrong password, never a dead session.
        dependencies.makeApi(live.serverUrl, tokens, ApiHooks()).deleteMe(password)
        endSession()
    }

    /** Logout, revoked device or any 401: token and local data go, back to onboarding. Idempotent. */
    @Synchronized
    fun endSession() {
        if (_phase.value != Phase.ACTIVE) return
        _live.value?.stop()
        _live.value = null
        tokens.clear()
        runCatching { store.wipeAll() }
        _phase.value = Phase.ONBOARDING
        onSessionEnded()
    }

    /** The HTTP client saw a 401 for a request sent with [token]. A late answer to an ended session is ignored. */
    @Synchronized
    internal fun handleUnauthorized(token: String) {
        if (_phase.value != Phase.ACTIVE) return
        if (tokens.token() != token) return
        endSession()
    }

    @Synchronized
    private fun begin(session: SessionResponse, serverUrl: String) {
        store.wipeAll() // never mix two accounts' caches
        tokens.save(session.token)
        store.setMeta(MetaKey.SERVER_URL, serverUrl)
        store.setMeta(MetaKey.ME_USER_ID, session.user.id)
        store.setMeta(MetaKey.DEVICE_ID, session.deviceId)
        store.saveUsers(listOf(session.user))
        activate(session.user.id, serverUrl)
    }

    private fun activate(me: String, serverUrl: String) {
        val connectivity = ConnectivityMonitor()
        val hooks = ApiHooks(
            onNetworkResult = { connectivity.report(it) },
            onUnauthorized = { handleUnauthorized(it) },
        )
        val api = dependencies.makeApi(serverUrl, tokens, hooks)
        val socket = dependencies.makeSocket(AppConfig.webSocketUrl(serverUrl), tokens)
        val live = LiveSession(
            me, serverUrl, store, api, tokens, socket, connectivity, dependencies.networkUpdates(),
            pushTokens = dependencies.pushTokens, legacySettings = dependencies.legacySettings, isUnmetered = dependencies.isUnmetered,
            pushKey = dependencies.pushKey, pushEnabled = dependencies.pushEnabled,
        )
        // Only the current session may end the session: a stopped one finishing a request late is ignored.
        live.onUnauthorized = {
            synchronized(this) { if (_live.value === live) endSession() }
        }
        if (!appIsActive) live.enterBackground() // before start(): the socket never opens
        _live.value = live
        _phase.value = Phase.ACTIVE
        live.start()
    }
}

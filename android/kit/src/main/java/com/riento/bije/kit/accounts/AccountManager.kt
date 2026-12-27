package com.riento.bije.kit.accounts

import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.SessionController
import com.riento.bije.kit.session.SessionDependencies
import com.riento.bije.kit.session.TokenStore
import com.riento.bije.kit.store.MetaKey
import com.riento.bije.kit.store.Store
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** What one account needs on this device, by its id: the app's files and Keystore, memory in tests. */
interface AccountEnvironment {
    fun store(accountId: String): Store
    fun tokens(accountId: String): TokenStore
    fun dependencies(accountId: String): SessionDependencies

    /** The account is gone (logout, deletion, refused): its database file, push key and local image go too. */
    fun forget(accountId: String)
}

/** « Rejoindre »: `GET /auth/invite/{code}` says the invitation can no longer be used (rule 11). */
class InvalidInviteException : Exception("invalid invite") {
    companion object {
        const val TEXT = "Ce lien d'invitation n'est plus valable."
    }
}

/** The server already has an account of mine on this device (« Tu as déjà un compte sur … »). */
class AlreadyAddedException(val account: Account) : Exception("already added")

/**
 * The account manager (multi-server): the accounts of [registry], and one [SessionController] each, all running at
 * once (sync, WebSocket, outbox). Adding an account never logs out the others; a session that ends (logout, revoked
 * device, deleted account) removes its account and its files only.
 */
class AccountManager(
    val registry: AccountRegistry,
    private val environment: AccountEnvironment,
    private val scope: CoroutineScope,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val controllers = LinkedHashMap<String, SessionController>()
    private val _lives = MutableStateFlow<Map<String, LiveSession>>(emptyMap())

    /** The running sessions, by account id, in the accounts' order. */
    val lives: StateFlow<Map<String, LiveSession>> = _lives

    val accounts: StateFlow<List<Account>> get() = registry.accounts

    /** After an account was removed (its notifications, push token…). */
    var onAccountRemoved: (Account) -> Unit = {}

    /** Whether the app is on screen; given to every session. */
    var appIsActive: Boolean = true
        set(value) {
            field = value
            synchronized(this) { controllers.values.toList() }.forEach { it.appIsActive = value }
        }

    fun live(accountId: String): LiveSession? = _lives.value[accountId]

    fun controller(accountId: String): SessionController? = synchronized(this) { controllers[accountId] }

    /**
     * App launch: each stored account's session, without any network round trip. Never deletes a file (rule 2): an
     * account whose token is truly absent leaves the list (its files go with the next launch's sweep of orphans); one
     * whose token cannot be read now, or whose database does not open, stays, inactive, tried again at the next launch.
     */
    @Synchronized
    fun restore() {
        for (account in registry.accounts.value) {
            if (controllers.containsKey(account.id)) continue
            val tokens = environment.tokens(account.id)
            val controller = try {
                if (!tokens.hasStoredToken()) {
                    registry.remove(account.id)
                    continue
                }
                repair(account)
                makeController(account.id).also { it.restore() }
            } catch (e: Exception) {
                log("account ${account.id} cannot be restored now", e)
                continue
            }
            if (controller.live.value == null) continue
            controllers[account.id] = controller
            watch(account.id, controller)
        }
        publish()
    }

    /**
     * A database that lost the server or the user the list knows for its account (an interrupted write): put back, so
     * the session resumes instead of staying out.
     */
    private fun repair(account: Account) {
        val store = environment.store(account.id)
        if (store.meta(MetaKey.SERVER_URL) == null) store.setMeta(MetaKey.SERVER_URL, account.serverUrl)
        if (store.meta(MetaKey.ME_USER_ID) == null) store.setMeta(MetaKey.ME_USER_ID, account.userId)
    }

    private fun log(message: String, e: Throwable) {
        runCatching { android.util.Log.w("Bije", message, e) }
    }

    /** The account a link or invitation of [server] belongs to, if I already have one there. */
    fun accountFor(server: String?): Account? = Accounts.forServer(registry.accounts.value, server)

    /** A new account by an invitation; throws [AlreadyAddedException] for a server I already have an account on. */
    suspend fun register(serverUrl: String?, invite: String, displayName: String, password: String, deviceName: String?): Account {
        val link = com.riento.bije.kit.session.InviteLink.parse(invite)
        val server = serverUrl?.takeIf { it.isNotBlank() }?.let(com.riento.bije.kit.session.AppConfig::normalizedServerUrl) ?: link?.server
        accountFor(server)?.let { throw AlreadyAddedException(it) }
        return add { it.register(serverUrl, invite, displayName, password, deviceName) }
    }

    /** A new account by a sign-in; a server I already have an account on throws [AlreadyAddedException] before any request. */
    suspend fun login(serverUrl: String?, displayName: String, password: String, deviceName: String?): Account {
        val server = serverUrl?.takeIf { it.isNotBlank() }?.let(com.riento.bije.kit.session.AppConfig::normalizedServerUrl)
        accountFor(server)?.let { throw AlreadyAddedException(it) }
        return add { it.login(serverUrl, displayName, password, deviceName) }
    }

    private suspend fun add(signIn: suspend (SessionController) -> Unit): Account {
        if (registry.accounts.value.size >= Accounts.LIMIT) throw AccountLimitException()
        val id = registry.newId()
        val controller = makeController(id)
        try {
            signIn(controller)
        } catch (e: Throwable) {
            environment.forget(id)
            throw e
        }
        val live = controller.live.value ?: run {
            environment.forget(id)
            throw IllegalStateException("no session after sign-in")
        }
        val me = live.store.user(live.me)
        val account = Account(id, live.serverUrl, live.me, addedAt = now(), myName = me?.displayName)
        try {
            registry.add(account)
        } catch (e: Exception) {
            // A server I already have an account on (rule 1, its address only known once signed in), or the limit
            // reached meanwhile: this new device session goes, the old one stays.
            suspendRunCatching { live.api.logout() }
            controller.endSession()
            environment.forget(id)
            if (e is DuplicateAccountException) throw AlreadyAddedException(e.account)
            throw e
        }
        registry.lastServerUrl = live.serverUrl
        synchronized(this) {
            controllers[id] = controller
            watch(id, controller)
        }
        publish()
        scope.launch { refresh(id) }
        return account
    }

    /** « Se déconnecter de <nom> »: this account only. */
    suspend fun logout(accountId: String) {
        controller(accountId)?.logout()
    }

    /** « Supprimer mon compte » of this account; a wrong password throws and keeps it. */
    suspend fun deleteAccount(accountId: String, password: String) {
        controller(accountId)?.deleteAccount(password)
    }

    /**
     * `GET /server/info` and `GET /users/me` of an account: its cached appearance, my admin right and name. A server
     * older than the multi-server (404) keeps no appearance (its host stands in). Failures keep what was cached.
     */
    suspend fun refresh(accountId: String) {
        val live = live(accountId) ?: return
        suspendRunCatching { live.api.serverInfo() }
            .onSuccess { info -> registry.update(accountId) { it.copy(server = info) } }
            .onFailure { e -> if (e is ApiError.Http && e.status == 404) registry.update(accountId) { it.copy(server = null) } }
        suspendRunCatching { live.api.me() }.onSuccess { me ->
            registry.update(accountId) { it.copy(serverAdmin = me.serverAdmin, myName = me.displayName) }
        }
    }

    /** « Mon serveur » (administrator): name, short name and colour (null: none), for every member. */
    suspend fun updateServerInfo(accountId: String, name: String, shortName: String, color: String?) {
        val live = live(accountId) ?: return
        val body = com.riento.bije.kit.model.Requests.serverInfo(
            name, shortName, color?.let { com.riento.bije.kit.model.Change.Set(it) } ?: com.riento.bije.kit.model.Change.Remove,
        )
        val info = live.api.updateServerInfo(body)
        registry.update(accountId) { it.copy(server = info) }
    }

    /** The server's logo (administrator): the square JPEG sent as an avatar (`POST /media`), then `PUT /server/icon`. */
    suspend fun setServerLogo(accountId: String, jpeg: ByteArray) {
        val live = live(accountId) ?: return
        val upload = live.api.uploadMedia(jpeg, com.riento.bije.kit.net.MediaPurpose.AVATAR)
        val info = live.api.setServerIcon(upload.id)
        registry.update(accountId) { it.copy(server = info) }
    }

    suspend fun removeServerLogo(accountId: String) {
        val live = live(accountId) ?: return
        val info = live.api.deleteServerIcon()
        registry.update(accountId) { it.copy(server = info) }
    }

    /** « Sur cet appareil »: my short name, colour (one of the palette, else none) or image for this server, never sent. */
    fun setLocalAppearance(accountId: String, change: (LocalAppearance) -> LocalAppearance) =
        registry.update(accountId) { account ->
            val local = change(account.local)
            account.copy(local = local.copy(color = ServerPalette.normalized(local.color)))
        }

    /**
     * « Notifications de ce serveur » (rule 10): off, nothing of this server is shown and `DELETE /devices/push-token`
     * stops its pushes; on, the token is posted again.
     */
    suspend fun setNotifications(accountId: String, on: Boolean) {
        registry.update(accountId) { it.copy(notifications = on) }
        live(accountId)?.applyPushEnabled()
    }

    /** Remembers the account a conversation, group or Bijou was just created in (« DERNIER UTILISÉ »). */
    fun markUsed(accountId: String) = registry.update(accountId) { it.copy(lastUsedAt = now()) }

    private fun makeController(id: String): SessionController =
        SessionController(
            environment.store(id), environment.tokens(id),
            // « Notifications de ce serveur » off: its token is not posted again.
            environment.dependencies(id).copy(pushEnabled = { registry.account(id)?.notifications != false }),
        ).also { it.appIsActive = appIsActive }

    private fun watch(id: String, controller: SessionController) {
        controller.onSessionEnded = { ended(id) }
        controller.live.value?.onServerUpdated = { scope.launch { refresh(id) } }
    }

    private fun ended(id: String) {
        val account = registry.account(id)
        synchronized(this) { controllers.remove(id) }
        registry.remove(id)
        environment.forget(id)
        publish()
        account?.let(onAccountRemoved)
    }

    private fun publish() {
        val order = registry.accounts.value.map { it.id }
        val map = LinkedHashMap<String, LiveSession>()
        synchronized(this) {
            for (id in order) controllers[id]?.live?.value?.let { map[id] = it }
        }
        _lives.value = map
    }
}

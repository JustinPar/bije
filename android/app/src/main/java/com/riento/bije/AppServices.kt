package com.riento.bije

import android.content.Context
import com.riento.bije.kit.accounts.AccountEnvironment
import com.riento.bije.kit.accounts.AccountFiles
import com.riento.bije.kit.accounts.AccountManager
import com.riento.bije.kit.accounts.AccountMigration
import com.riento.bije.kit.accounts.AccountRegistry
import com.riento.bije.kit.accounts.Accounts
import com.riento.bije.kit.accounts.PreferencesAccountStorage
import com.riento.bije.kit.accounts.ServerBadge
import com.riento.bije.kit.accounts.ServerBadges
import com.riento.bije.kit.push.IncomingPush
import com.riento.bije.kit.push.PushKeyStore
import com.riento.bije.kit.session.KeystoreCipher
import com.riento.bije.kit.session.TokenStore
import com.riento.bije.kit.store.MetaKey
import com.riento.bije.ui.components.ServerImages
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.SystemClock
import android.util.Log
import com.riento.bije.kit.net.HttpApiClient
import com.riento.bije.kit.net.WebSocketClient
import com.riento.bije.kit.presentation.AutoSavePhoto
import com.riento.bije.kit.presentation.PushBudget
import com.riento.bije.kit.presentation.PushPayload
import com.riento.bije.kit.presentation.ReadNotifications
import com.riento.bije.kit.session.KeystoreTokenStore
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.SessionDependencies
import com.riento.bije.kit.session.SharedPreferencesLegacySettings
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.observeReadPositions
import com.riento.bije.kit.store.readPositions
import com.riento.bije.push.FirebasePushTokens
import com.riento.bije.push.MessageNotifications
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import coil3.ImageLoader
import com.riento.bije.ui.conversation.FileOpener
import com.riento.bije.ui.conversation.PhotoSaver
import coil3.gif.AnimatedImageDecoder
import coil3.gif.GifDecoder
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import com.riento.bije.kit.net.MediaAuth
import com.riento.bije.kit.presentation.SavedPhoto
import com.riento.bije.kit.presentation.SavedPhotoError
import java.io.File
import java.io.IOException
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request

/** The app's single objects, built once (no dependency-injection framework), like the iPhone's `AppServices`. */
class AppServices(context: Context) {
    private val appContext = context.applicationContext
    val http = OkHttpClient()
    private val socketScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    val notifications = MessageNotifications(context)

    /** The Bijoux 📅 put in the calendar follow them (#255). */
    val calendar = com.riento.bije.calendar.CalendarFollower(context)
    private val pushTokens = FirebasePushTokens(context)

    /** One X25519 pair per account for the push relay (#13), its secret sealed by the Keystore. */
    val pushKeys = PushKeyStore(context)
    private val tokenPrefs = context.getSharedPreferences("bije.session", Context.MODE_PRIVATE)
    private val tokenCipher = KeystoreCipher()
    private val stores = mutableMapOf<String, Store>()
    private val tokenStores = mutableMapOf<String, KeystoreTokenStore>()

    /** Each account's files (multi-server): its database, its token, its push key; account 1 keeps the old ones. */
    private val environment = object : AccountEnvironment {
        override fun store(accountId: String): Store = synchronized(stores) {
            stores.getOrPut(accountId) { Store.onDisk(appContext, AccountFiles.databaseName(accountId)) }
        }

        override fun tokens(accountId: String): TokenStore = synchronized(tokenStores) {
            tokenStores.getOrPut(accountId) { KeystoreTokenStore(tokenPrefs, tokenCipher, AccountFiles.tokenKey(accountId)) }
        }

        override fun dependencies(accountId: String) = SessionDependencies(
            makeApi = { baseUrl, tokens, hooks -> HttpApiClient({ baseUrl }, { tokens.token() }, http, hooks) },
            makeSocket = { url, tokens -> WebSocketClient({ url }, { tokens.token() }, http, socketScope) },
            networkUpdates = { networkUpdates() },
            pushTokens = pushTokens,
            // The settings kept on the phone before they moved to the server were the single account's.
            legacySettings = if (accountId == AccountFiles.LEGACY_ID) SharedPreferencesLegacySettings(appContext) else null,
            isUnmetered = ::isUnmetered,
            pushKey = runCatching { pushKeys.keyFor(accountId).publicKey }.getOrNull(),
        )

        override fun forget(accountId: String) {
            synchronized(stores) { stores.remove(accountId) }
            synchronized(tokenStores) { tokenStores.remove(accountId) }?.clear()
            pushKeys.remove(accountId)
            ServerImages.remove(appContext, accountId)
            // Account 1's file name is reused by no other account: it can go as well.
            appContext.deleteDatabase(AccountFiles.databaseName(accountId))
        }
    }

    val registry = AccountRegistry(PreferencesAccountStorage(context))

    /** The accounts and their sessions (multi-server), all running at once. */
    val accounts: AccountManager

    init {
        // The single-account app's database, token and server become account n° 1, nothing downloaded again.
        AccountMigration.run(
            registry,
            legacyServer = { legacyStore()?.meta(MetaKey.SERVER_URL) },
            legacyUser = { legacyStore()?.meta(MetaKey.ME_USER_ID) },
            hasLegacyToken = { environment.tokens(AccountFiles.LEGACY_ID).token() != null },
            now = System.currentTimeMillis(),
        )
        accounts = AccountManager(registry, environment, appScope)
    }

    /** The old database, only when its file exists (opening it would create it). */
    private fun legacyStore(): Store? =
        if (appContext.getDatabasePath(AccountFiles.LEGACY_DATABASE).exists()) environment.store(AccountFiles.LEGACY_ID) else null

    /** Every account's badge, in the order of addition. */
    val badges: StateFlow<Map<String, ServerBadge>> = registry.accounts
        .map { ServerBadges.resolve(it) }
        .stateIn(appScope, SharingStarted.Eagerly, ServerBadges.resolve(registry.accounts.value))

    init {
        calendar.run(appScope, accounts.lives)
        // Previews of a removed account must not stay in the notification shade (nor be tapped). With no account
        // left, the FCM token goes too: the next account on this phone gets a new one.
        accounts.onAccountRemoved = { account ->
            notifications.removeAccount(account.id)
            if (registry.accounts.value.isEmpty()) {
                notifications.removeAll()
                pushTokens.forget()
                FileOpener.clearCache(appContext)
            }
        }
        // While the process lives, every sync and every local read that moves a read position removes the
        // notifications of the messages read (#82), for each account.
        appScope.launch {
            accounts.lives.collectLatest { lives ->
                coroutineScope {
                    for (live in lives.values) launch { live.store.observeReadPositions(live.me).collect { notifications.removeRead(it) } }
                }
            }
        }
        // « Enregistrer les photos reçues »: what each sync receives, also in the background after a push.
        appScope.launch {
            accounts.lives.collectLatest { lives ->
                coroutineScope {
                    for (live in lives.values) launch { live.autoSaves.collect { autoSave(live, it) } }
                }
            }
        }
        // Each account's server appearance and my admin right, at each start of the process and each new account.
        appScope.launch {
            accounts.lives.map { it.keys }.distinctUntilChanged().collect { ids ->
                ids.forEach { id -> launch { accounts.refresh(id) } }
            }
        }
    }

    /** The session of the account on this server (the screen's `LocalMediaBaseUrl`), if any. */
    fun liveFor(serverUrl: String): LiveSession? = accounts.lives.value.values.firstOrNull { it.serverUrl == serverUrl }

    /** The account a conversation belongs to: the one whose store knows it. */
    fun accountOfConversation(conversationId: String): String? = accounts.lives.value.entries.firstOrNull { (_, live) ->
        runCatching { live.store.readPositions(live.me).containsKey(conversationId) }.getOrDefault(false)
    }?.key

    /**
     * One photo the session offered (spec 2026-10-20-media-links-files-design.md) goes to the gallery like
     * « Enregistrer la photo », then is marked saved. It never asks for a permission: on Android 9 and older
     * without the storage one, nothing happens. Photos come one at a time and one marked meanwhile (saved by
     * hand) is skipped, so none is saved twice. A failure is only logged: the photo keeps its « Enregistrer ».
     */
    private suspend fun autoSave(live: LiveSession, photo: AutoSavePhoto) {
        if (PhotoSaver.needsPermission(appContext)) return
        val generation = live.store.generation
        try {
            if (withContext(Dispatchers.IO) { live.store.isSaved(photo.mediaId) }) return
            val name = SavedPhoto.fileName(photo.createdAt, mime = photo.mime)
            if (photo.isVideo) {
                // « Enregistrer aussi les vidéos (en Wi-Fi) » (#358): downloaded to the cache, then into `Movies/Bije`.
                val local = File(appContext.cacheDir, "auto-save/${photo.mediaId.filter { it.isLetterOrDigit() || it == '-' }}.mp4")
                try {
                    downloadMedia(live.serverUrl, photo.mediaId, local)
                    withContext(Dispatchers.IO) { PhotoSaver.insertVideo(appContext, local, name, photo.mime) }
                } finally {
                    withContext(NonCancellable + Dispatchers.IO) { local.delete() }
                }
                withContext(Dispatchers.IO) { live.store.markSaved(photo.mediaId, generation = generation) }
                return
            }
            val bytes = mediaBytes(live.serverUrl, photo.mediaId)
            withContext(Dispatchers.IO) {
                PhotoSaver.insert(appContext, bytes, name, photo.mime)
                live.store.markSaved(photo.mediaId, generation = generation)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "auto-save of ${photo.mediaId} failed", e)
        }
    }

    /**
     * An FCM push (#74), on Firebase's background thread; returns once done, as Android may stop the process right
     * after. Through the relay (#13) it is sealed for one account's key (`key_id`); a plain one names its account by
     * `server` (or there is one account). The server already applied mute, mentions and the socket activity, so a
     * message is shown unless its conversation is on screen, is not one of this account's, the store has it read
     * already, or I turned this server's notifications off. A box that does not open: « Nouveau message sur Bije ».
     */
    fun handlePush(data: Map<String, String>) {
        val incoming = IncomingPush.decode(data) { pushKeys.byKeyId(it) }
        val all = registry.accounts.value
        val account = when (incoming) {
            is IncomingPush.Sealed -> incoming.accountId?.let(registry::account)
            is IncomingPush.Plain -> Accounts.forPush(all, incoming.fields["server"])
        }
        val fields = incoming.fields
        if (fields == null) {
            // Sealed for this device but unreadable (key lost, altered): a plain notice, unless it was a silent one.
            if ((incoming as IncomingPush.Sealed).kind == "message" && account?.notifications != false) notifications.showFallback()
            account?.let { a -> accounts.live(a.id)?.let { live -> runBlocking { withTimeoutOrNull(8_000) { live.handleRemoteNotification() } } } }
            return
        }
        val live = account?.let { accounts.live(it.id) } ?: return
        val push = PushPayload.parse(fields) ?: return
        val badge = badges.value[account.id]
        val title: (String) -> String = { Accounts.notificationTitle(it, badge?.shortName ?: ServerBadges.shortName(account), all.size) }
        val show = account.notifications
        // FCM gives a push about 10 s: the sync and the calendar share one deadline from now (#309).
        val budget = PushBudget(startedAtMs = SystemClock.elapsedRealtime())
        runBlocking {
            // Sync first: a new conversation is then known, and the push is checked against this
            // account's own conversations. Past the deadline, the local positions decide and the
            // removal waits for the next sync.
            val syncTimeout = budget.syncTimeoutMs(SystemClock.elapsedRealtime(), keepForCalendar = push is PushPayload.Bijou)
            val outcome = withTimeoutOrNull(syncTimeout) { live.handleRemoteNotification() }
            val positions = outcome?.positions
                ?: runCatching { live.store.readPositions(live.me) }.getOrDefault(emptyMap())
            val active = accounts.appIsActive
            when (push) {
                is PushPayload.Message -> {
                    val onScreen = active && live.openConversationId == push.conversationId
                    if (show && !onScreen && ReadNotifications.shouldShow(push.conversationId, push.seq, positions)) {
                        notifications.show(account.id, push.copy(title = title(push.title)), unreadTotal())
                    }
                }
                // Bijou notices follow no mute rule (the server decided); never removed by a read.
                is PushPayload.Bijou -> {
                    if (show) notifications.showBijou(account.id, push.copy(title = title(push.title)))
                    // Its event in the calendar is rewritten now: the app may stay closed until the Bijou.
                    // With what the sync left of the budget; past it, the next foreground's pass does it.
                    withTimeoutOrNull(budget.remainingMs(SystemClock.elapsedRealtime())) { calendar.afterBijouPush(live, push.bijouId) }
                }
                is PushPayload.BijouSuggestion -> {
                    val onScreen = active && live.openConversationId == push.conversationId
                    if (show && !onScreen && positions.containsKey(push.conversationId)) {
                        notifications.showSuggestion(account.id, push.copy(title = title(push.title)))
                    }
                }
                PushPayload.Read -> Unit
            }
            if (outcome != null) notifications.removeRead(outcome.positions)
        }
    }

    /** The icon's count (multi-server): unread messages of every account, computed here, never set by a server. */
    private fun unreadTotal(): Int = accounts.lives.value.values.sumOf { live ->
        runCatching { live.store.readPositions(live.me).values.sumOf { (it.lastSeq - it.lastReadSeq).coerceAtLeast(0) } }.getOrDefault(0L)
    }.coerceIn(0, Int.MAX_VALUE.toLong()).toInt()

    /**
     * Images of `GET /media/…` need the Bearer header (the server has no other auth for them). It is
     * added only for `/media/` on an account's server host and port, with that account's token, so a token never
     * leaks elsewhere.
     */
    private val mediaHttp: OkHttpClient by lazy {
        http.newBuilder().addInterceptor { chain ->
            val request = chain.request()
            // The account whose server this is (multi-server): its own token, never another's.
            val live = accounts.lives.value.values.firstOrNull { MediaAuth.shouldAuthorize(request.url.toString(), it.serverUrl) }
            val token = live?.tokens?.token()
            if (live != null && token != null) {
                chain.proceed(request.newBuilder().header("Authorization", "Bearer $token").build())
            } else {
                chain.proceed(request)
            }
        }.build()
    }

    /** Animated GIF and WebP (#13): `AnimatedImageDecoder` from Android 9, `GifDecoder` before (an animated WebP
     * then stays still on Android 8: accepted by the spec). */
    val imageLoader: ImageLoader = ImageLoader.Builder(context)
        .components {
            add(OkHttpNetworkFetcherFactory(callFactory = { mediaHttp }))
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) add(AnimatedImageDecoder.Factory()) else add(GifDecoder.Factory())
        }
        .build()

    /** The full photo's bytes (`GET /media/{id}`, a JPEG as stored), for « Enregistrer la photo » (#93). */
    suspend fun mediaBytes(baseUrl: String, mediaId: String): ByteArray = withContext(Dispatchers.IO) {
        val request = Request.Builder().url(MediaAuth.url(baseUrl, mediaId, thumbnail = false)).build()
        try {
            mediaHttp.newCall(request).execute().use { response ->
                if (!response.isSuccessful) throw SavedPhotoError.Download
                response.body.bytes()
            }
        } catch (e: IOException) {
            throw SavedPhotoError.Download
        }
    }

    /**
     * A file message's file (`GET /media/{id}`), written to [target] as it arrives: files go up to 25 MB. A
     * failed download leaves no [target] behind. Throws [IOException].
     */
    suspend fun downloadMedia(baseUrl: String, mediaId: String, target: File) = withContext(Dispatchers.IO) {
        val request = Request.Builder().url(MediaAuth.url(baseUrl, mediaId, thumbnail = false)).build()
        val partial = File(target.path + ".part")
        target.parentFile?.mkdirs()
        try {
            mediaHttp.newCall(request).execute().use { response ->
                if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
                response.body.byteStream().use { input -> partial.outputStream().use { input.copyTo(it) } }
            }
            if (!partial.renameTo(target)) throw IOException("cannot keep the download")
        } finally {
            partial.delete()
        }
    }

    /** `GET /server/info` of a server I have no account on yet (« Rejoindre »); null when it does not answer (or is older). */
    suspend fun serverInfo(serverUrl: String): com.riento.bije.kit.model.ServerInfoDto? = withContext(Dispatchers.IO) {
        com.riento.bije.kit.coroutines.suspendRunCatching { HttpApiClient({ serverUrl }, { null }, http).serverInfo() }.getOrNull()
    }

    /** Shown in « Appareils connectés » on the user's other devices. */
    val deviceName: String = listOf(Build.MANUFACTURER.replaceFirstChar { it.uppercase() }, Build.MODEL)
        .distinct().joinToString(" ").ifBlank { "Android" }

    private companion object {
        const val TAG = "Bije"
    }

    /**
     * Whether the network in use now is not charged by use (Wi-Fi, most Ethernet): received videos save themselves
     * only then (#358). No network: false.
     */
    private fun isUnmetered(): Boolean {
        val network = connectivity.activeNetwork ?: return false
        val capabilities = connectivity.getNetworkCapabilities(network) ?: return false
        return capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    /** true/false each time the device gains or loses a usable network. */
    private fun networkUpdates(): Flow<Boolean> = callbackFlow {
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) { trySend(true) }
            override fun onLost(network: Network) { trySend(connectivity.activeNetwork != null) }
        }
        val request = NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).build()
        connectivity.registerNetworkCallback(request, callback)
        awaitClose { connectivity.unregisterNetworkCallback(callback) }
    }
}

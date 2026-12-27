package com.riento.bije

import android.content.Context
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
import com.riento.bije.kit.session.SessionController
import com.riento.bije.kit.session.SessionDependencies
import com.riento.bije.kit.session.SharedPreferencesLegacySettings
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.observeReadPositions
import com.riento.bije.kit.store.readPositions
import com.riento.bije.push.FirebasePushTokens
import com.riento.bije.push.MessageNotifications
import com.riento.bije.share.ShareShortcuts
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
    val store = Store.onDisk(context)
    val tokens = KeystoreTokenStore(context)
    private val socketScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    val notifications = MessageNotifications(context)

    /** The Bijoux 📅 put in the calendar follow them (#255). */
    val calendar = com.riento.bije.calendar.CalendarFollower(context)
    private val pushTokens = FirebasePushTokens(context)

    val session = SessionController(
        store, tokens,
        SessionDependencies(
            makeApi = { baseUrl, tokens, hooks -> HttpApiClient({ baseUrl }, { tokens.token() }, http, hooks) },
            makeSocket = { url, tokens -> WebSocketClient({ url }, { tokens.token() }, http, socketScope) },
            networkUpdates = { networkUpdates() },
            pushTokens = pushTokens,
            legacySettings = SharedPreferencesLegacySettings(context),
            isUnmetered = ::isUnmetered,
        ),
    )

    /** The conversations offered straight in the system's share sheet. */
    private val shortcuts = ShareShortcuts(appContext, session.live) { imageLoader }

    init {
        calendar.run(appScope, session.live)
        shortcuts.run(appScope)
        // Previews of the wiped account must not stay in the notification shade (nor be tapped).
        // The FCM token goes too: the next account on this phone gets a new one, so a push still
        // addressed to this account's old device row can never reach it.
        session.onSessionEnded = {
            notifications.removeAll()
            // Nor its conversations in the system's share sheet.
            shortcuts.forgetAll()
            pushTokens.forget()
            FileOpener.clearCache(appContext)
        }
        // While the process lives, every sync and every local read that moves a read position
        // removes the notifications of the messages read (#82), as the iPhone does after each sync.
        appScope.launch {
            session.live.collectLatest { live ->
                if (live == null) return@collectLatest
                live.store.observeReadPositions(live.me).collect { notifications.removeRead(it) }
            }
        }
        // « Enregistrer les photos reçues »: what each sync receives, also in the background after a push.
        appScope.launch {
            session.live.collectLatest { live ->
                if (live == null) return@collectLatest
                live.autoSaves.collect { autoSave(live, it) }
            }
        }
    }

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
     * An FCM push (#74), on Firebase's background thread; returns once done, as Android may stop
     * the process right after. The server already applied mute, mentions and the socket activity,
     * so a message is shown unless its conversation is on screen, is not one of this account's, or
     * the store has it read already.
     * Without a session (a push for a device logged out since) it is ignored.
     */
    fun handlePush(data: Map<String, String>) {
        val live = session.live.value ?: return
        val push = PushPayload.parse(data) ?: return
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
            when (push) {
                is PushPayload.Message -> {
                    val onScreen = session.appIsActive && live.openConversationId == push.conversationId
                    if (!onScreen && ReadNotifications.shouldShow(push.conversationId, push.seq, positions)) notifications.show(push)
                }
                // Bijou notices follow no mute rule (the server decided); never removed by a read.
                is PushPayload.Bijou -> {
                    notifications.showBijou(push)
                    // Its event in the calendar is rewritten now: the app may stay closed until the Bijou.
                    // With what the sync left of the budget; past it, the next foreground's pass does it.
                    withTimeoutOrNull(budget.remainingMs(SystemClock.elapsedRealtime())) { calendar.afterBijouPush(live, push.bijouId) }
                }
                is PushPayload.BijouSuggestion -> {
                    val onScreen = session.appIsActive && live.openConversationId == push.conversationId
                    if (!onScreen && positions.containsKey(push.conversationId)) notifications.showSuggestion(push)
                }
                PushPayload.Read -> Unit
            }
            if (outcome != null) notifications.removeRead(outcome.positions)
        }
    }

    /**
     * Images of `GET /media/…` need the Bearer header (the server has no other auth for them). It is
     * added only for `/media/` on the current server's host and port, so the token never leaks elsewhere.
     */
    private val mediaHttp: OkHttpClient by lazy {
        http.newBuilder().addInterceptor { chain ->
            val request = chain.request()
            val server = session.live.value?.serverUrl
            val token = tokens.token()
            if (server != null && token != null && MediaAuth.shouldAuthorize(request.url.toString(), server)) {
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

    /** The app leaves the screen: the system's share sheet gets the conversations as they are now. */
    fun offerConversations() {
        val live = session.live.value ?: return
        appScope.launch { shortcuts.publish(live) }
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

package com.riento.bije.kit.session

import android.util.Log
import com.riento.bije.kit.coroutines.collectReporting
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.AiMemoryResponse
import com.riento.bije.kit.model.Change
import com.riento.bije.kit.model.ConversationDto
import com.riento.bije.kit.media.AnimatedImageInfo
import com.riento.bije.kit.model.DeviceDto
import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.GifPage
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.VideoDto
import com.riento.bije.kit.model.LeaderboardResponse
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.MyStatsResponse
import com.riento.bije.kit.model.TranslationLanguage
import com.riento.bije.kit.model.BijouDraftDto
import com.riento.bije.kit.model.PublicConversationsResponse
import com.riento.bije.kit.model.ReminderDto
import com.riento.bije.kit.model.Requests
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.SharedPage
import com.riento.bije.kit.model.SharedTab
import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.kit.model.StatsPeriod
import com.riento.bije.kit.model.SummaryResponse
import com.riento.bije.kit.model.Visibility
import com.riento.bije.kit.net.ApiClient
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.SocketClient
import com.riento.bije.kit.net.SocketEvent
import com.riento.bije.kit.presentation.AskAi
import com.riento.bije.kit.presentation.AutoSavePhoto
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.presentation.PrivateTranslation
import com.riento.bije.kit.presentation.ReadNotifications
import com.riento.bije.kit.presentation.SavePhotos
import com.riento.bije.kit.presentation.SlashCommands
import com.riento.bije.kit.presentation.UploadProgress
import com.riento.bije.kit.realtime.ConnectivityMonitor
import com.riento.bije.kit.realtime.ReadMarker
import com.riento.bije.kit.realtime.RealtimeState
import com.riento.bije.kit.realtime.TypingThrottle
import com.riento.bije.kit.store.MetaKey
import com.riento.bije.kit.store.OutboxRecord
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.StoreWipedException
import com.riento.bije.kit.store.readPositions
import com.riento.bije.kit.sync.Outbox
import com.riento.bije.kit.sync.SyncEngine
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Duration
import java.time.Instant
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

sealed interface SummaryOutcome {
    data class Summary(val response: SummaryResponse) : SummaryOutcome

    /** 400: no unread message. */
    data object NothingToSummarize : SummaryOutcome

    /** 503 `ai_unavailable`: « L'IA est hors ligne ». */
    data object AiOffline : SummaryOutcome

    /** 504 `ai_timeout` or client timeout: offer to retry. */
    data object TimedOut : SummaryOutcome
    data class Failed(val message: String) : SummaryOutcome
}

/**
 * A « / » command refused by the server (#267): the failed message, its text, the alert to show, and the message it
 * quoted ([replyToId]), put back with the text (a `/traduire` in reply needs it).
 */
data class CommandError(
    val conversationId: String,
    val clientId: String,
    val text: String,
    val message: String,
    val replyToId: String? = null,
)

/** « Traduire » refused (2026-11-07): [text] is its alert ([PrivateTranslation.refusal]); the bubble stays as it was. */
class TranslationRefusal(val text: String) : Exception(text)

/**
 * One logged-in session (BijeKit `LiveSession`): wires the store, the sync engine, the single
 * outbox, the read marker, the socket and the ephemeral state together, and exposes the actions
 * screens call. Screens never touch [api] directly.
 *
 * Sync triggers: start, every `poke`, every (re)connect, foreground, network back. The socket is
 * open only while the app is in the foreground. A stopped session is finished: the owner builds a
 * new one rather than restarting it.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class LiveSession(
    val me: String,
    val serverUrl: String,
    val store: Store,
    val api: ApiClient,
    val tokens: TokenStore,
    private val socket: SocketClient,
    val connectivity: ConnectivityMonitor = ConnectivityMonitor(),
    private val networkUpdates: Flow<Boolean> = emptyFlow(),
    readInterval: Duration = Duration.ofSeconds(1),
    private val pushTokens: PushTokenSource? = null,
    /** The settings this phone kept before they moved to the server; null: none to move (tests). */
    private val legacySettings: LegacySettingsSource? = null,
    /** The clock of the Bijoux (tests pin it). */
    clock: () -> Instant = Instant::now,
    /** Whether the phone is on an unmetered network (Wi-Fi) now: received videos save themselves only then (#358). */
    private val isUnmetered: () -> Boolean = { false },
    /** This account's push relay key (#13), sent with the FCM token; null: none (tests, older setups). */
    private val pushKey: com.riento.bije.kit.push.PushKey? = null,
    /** « Notifications de ce serveur » (multi-server): off, the token is not posted (and was deleted on the server). */
    private val pushEnabled: () -> Boolean = { true },
) {
    private val _failures = MutableSharedFlow<Throwable>(extraBufferCapacity = 8)

    /**
     * What failed unexpectedly in the session's own coroutines (#288), such as a photo that could not be queued:
     * logged and offered to the screens (a toast) instead of crashing the app. Delivery is best effort: with no
     * subscriber (no screen collecting) or a full buffer, an error is only logged, never queued for later.
     */
    val failures: SharedFlow<Throwable> = _failures
    private val failureHandler = CoroutineExceptionHandler { _, e -> reportFailure(e) }

    private fun reportFailure(e: Throwable) {
        Log.w(TAG, "session coroutine failed", e)
        _failures.tryEmit(e)
    }

    /** One coroutine at a time for the session's own state, like BijeKit's main actor. */
    private val serial = Dispatchers.Default.limitedParallelism(1)
    val scope = CoroutineScope(SupervisorJob() + serial + failureHandler)
    private val io = CoroutineScope(SupervisorJob() + Dispatchers.IO + failureHandler)

    val realtime = RealtimeState(me)

    private val _uploads = MutableStateFlow<Map<String, UploadProgress>>(emptyMap())

    /**
     * Upload progress of the photos, files and videos being sent, by client id (absent once done, after a failure,
     * and after a relaunch until the next byte goes out: in memory only, #355).
     */
    val uploads: StateFlow<Map<String, UploadProgress>> = _uploads

    val outbox = Outbox(api, store, onProgress = { clientId, progress ->
        _uploads.update { if (progress == null) it - clientId else it + (clientId to progress) }
    }, onFailed = { item, error -> if (error.code == "blocked") refusedAsBlocked(item.conversationId) else commandFailed(item, error) },
        onSent = { item ->
            _cannotWrite.update { it - item.conversationId }
            _sentTo.tryEmit(item.conversationId)
        })

    private val _sentTo = MutableSharedFlow<String>(extraBufferCapacity = 8)

    /** The conversation of each message the server accepted: Android then offers it in its share sheet. */
    val sentTo: SharedFlow<String> = _sentTo

    private val _cannotWrite = MutableStateFlow<Map<String, Set<String>>>(emptyMap())

    /**
     * The conversations where the server refused a send or a reaction with `blocked` (#3), each with my blocked list at
     * that time (`Blocking.composer`'s `refusedUnder`). Kept here, not on the screen: a refusal that came while the
     * conversation was closed shows when it opens. Gone at the next successful send there, or when I block or unblock.
     */
    val cannotWrite: StateFlow<Map<String, Set<String>>> = _cannotWrite

    private fun refusedAsBlocked(conversationId: String) {
        val blocked = runCatching { store.settings()?.blocked }.getOrNull().orEmpty()
        _cannotWrite.update { it + (conversationId to blocked) }
    }

    private val _commands = MutableStateFlow<List<SlashCommand>>(emptyList())

    /**
     * The « / » commands (#267), from `GET /commands`, kept in memory for the session. Empty until the server answered,
     * and for good with a server older than them (404): the menu then never opens.
     */
    val commands: StateFlow<List<SlashCommand>> = _commands

    /** `GET /commands` is due after the next successful sync: set by [start], and again after a transport failure. */
    private val commandsDue = AtomicBoolean(false)

    private val _commandErrors = MutableSharedFlow<CommandError>(extraBufferCapacity = 8)

    /**
     * A command the server refused (400 `bad_request`, a bad usage): the conversation on screen puts the text back
     * in its field and shows [CommandError.message]. Nobody listening: the message just stays failed, like any 400.
     */
    val commandErrors: SharedFlow<CommandError> = _commandErrors

    private val syncEngine = SyncEngine(api, store, me, outbox)
    private val reads = ReadMarker(api, store, me, readInterval)

    /** The Bijoux: lists, badge, suggestions, Agenda Bije and every Bijou action. */
    val bijoux = BijouSession(api, store, me, serverUrl, clock, isStopped = { stopped }, requestSync = { scope.launch { syncNow() } })

    /** Unbounded: a photo or video offered before the app collects (the first sync of a launch) waits for it. */
    private val autoSaveQueue = Channel<AutoSavePhoto>(Channel.UNLIMITED)

    /**
     * « Enregistrer les photos reçues »: others' photos the rule accepted as the sync received them (never a
     * snapshot, older history or the tabs), each media once per session; others' videos too with « Enregistrer aussi
     * les vidéos (en Wi-Fi) », on an unmetered network (#358). The phone app saves them, then marks them.
     */
    val autoSaves: Flow<AutoSavePhoto> = autoSaveQueue.receiveAsFlow()

    /** Media already offered to [autoSaves]: two overlapping syncs never offer one twice. */
    private val offeredAutoSaves = mutableSetOf<String>()

    init {
        syncEngine.onSettings = { forgetLegacySettings() }
        syncEngine.onAiMemoryChanged = { ids -> aiMemoryChanged(ids) }
        syncEngine.onBijouChanged = { ids -> io.launch { bijoux.refresh(ids) } }
        syncEngine.onBijouSuggestionsChanged = { io.launch { bijoux.reloadSuggestions() } }
        syncEngine.onIncoming = { messages -> offerAutoSaves(messages) }
        syncEngine.onPublicGroupsChanged = { publicGroupsDue.set(true) }
        syncEngine.onServerUpdated = { onServerUpdated() }
    }

    /** `server.updated` came (multi-server): the account manager reads `/server/info` again. */
    @Volatile
    var onServerUpdated: () -> Unit = {}

    /** The conversation on screen; its read position is re-offered on reconnect and foreground. */
    @Volatile
    var openConversationId: String? = null

    private val _completedSyncs = MutableStateFlow(0)

    /** Successful syncs so far: a screen that asked for a sync can wait for this to grow. */
    val completedSyncs: StateFlow<Int> = _completedSyncs

    private val _aiMemoryRevisions = MutableStateFlow<Map<String, Int>>(emptyMap())

    /** Bumped per group on every `ai_memory.changed`: the memory screen reloads when its count moves. */
    val aiMemoryRevisions: StateFlow<Map<String, Int>> = _aiMemoryRevisions

    internal fun aiMemoryChanged(ids: List<String>) {
        _aiMemoryRevisions.update { current -> ids.fold(current) { acc, id -> acc + (id to (acc[id] ?: 0) + 1) } }
    }

    private val _hasNewPublicGroups = MutableStateFlow(false)

    /**
     * The dot on « Groupes publics »: a group I am not in became public since my last visit of the list.
     * Never kept on the device (no dot offline): read after the first successful sync of the session in the
     * foreground and after each `public_groups.changed`; a visit turns it off ([markPublicGroupsSeen]).
     */
    val hasNewPublicGroups: StateFlow<Boolean> = _hasNewPublicGroups

    /** The dot is to be read again after the next successful sync: set by [start], `public_groups.changed` and a snapshot. */
    private val publicGroupsDue = AtomicBoolean(false)

    /** Bumped by each visit: the answer of a read sent before it must not bring back the dot it turned off. */
    private val publicGroupsVisits = AtomicInteger(0)

    private val lock = Any()
    private val loops = mutableListOf<Job>()
    private var started = false

    /** The one-second ticker (offline banner, typing): only while on screen (#308). Guarded by [lock]. */
    private var ticker: Job? = null

    /** Started in the background: the start's network work waits for the first foreground (#309). Guarded by [lock]. */
    private var startWorkDue = false

    internal val isTicking: Boolean get() = synchronized(lock) { ticker?.isActive == true }

    @Volatile
    private var stopped = false

    @Volatile
    var inBackground = false
        private set

    /** Conversations seen while in the background: their reads go out when the app comes back. */
    private val heldReads = mutableSetOf<String>()

    /** Highest seq the screens offered to [markSeen], per conversation. */
    private val offeredReads = mutableMapOf<String, Long>()

    /** Conversations whose [clearUnreadMark] call is in flight. */
    private val clearingMarks = mutableSetOf<String>()
    private val typingThrottle = TypingThrottle()

    private val _translating = MutableStateFlow<Set<String>>(emptySet())

    /** « Traduire » (2026-11-07): the messages whose translation is on its way (« 🌐 Traduction… » under them), by id. */
    val translating: StateFlow<Set<String>> = _translating

    /** `GET /translation/languages`, kept in memory after the first answer (the list changes with the server only). */
    @Volatile
    private var languages: List<TranslationLanguage>? = null

    /** The token is dead (401): the owner ends the session. */
    @Volatile
    var onUnauthorized: () -> Unit = {}

    fun start() {
        synchronized(lock) {
            if (started || stopped) return
            started = true
        }
        // Each loop reports a failure and goes on: one bad event must not stop realtime for good (#288).
        loops += scope.launch { socket.events.collectReporting(::reportFailure) { handle(it) } }
        loops += scope.launch {
            // Network callbacks repeat equal values: only a false → true transition counts.
            var wasOnline = true
            networkUpdates.collectReporting(::reportFailure) { online ->
                val cameBack = online && !wasOnline
                wasOnline = online
                if (cameBack) networkCameBack()
            }
        }
        // The cached Bijoux count at once, before (or without) an answer from the server. Local only.
        io.launch { bijoux.refreshBadge() }
        publicGroupsDue.set(true)
        commandsDue.set(true)
        val background = synchronized(lock) {
            startWorkDue = inBackground
            inBackground
        }
        if (background) {
            // Outside the push's budget: only a token that changed since its last post, else the server pushes to a dead one.
            postChangedPushToken()
            return
        }
        startTicker()
        startSocket()
        runStartWork()
    }

    /**
     * The start's network work: a sync then the Bijoux, and the FCM token. Skipped by a start in the background
     * (a process launched for a push, #309) until the first foreground: the push runs its own sync, the Bijoux
     * have no screen to show, and the server that pushed has the token, unless it changed (see [postChangedPushToken]).
     */
    private fun runStartWork() {
        scope.launch {
            syncNow()
            bijoux.loadInBackground()
        }
        // Every session start in the foreground (login, and each app launch with a stored session), like the iPhone.
        pushTokens?.let { source -> io.launch { source.token()?.let { registerPushToken(it) } } }
        // This server's notifications turned off while its `DELETE` failed: tried again.
        if (!pushEnabled()) io.launch { deletePushTokenIfPosted() }
    }

    /** A start in the background posts the FCM token only if it differs from the last one the server accepted. */
    private fun postChangedPushToken() {
        val source = pushTokens ?: return
        io.launch {
            val token = source.token() ?: return@launch
            if (postedMarker(token) != store.meta(MetaKey.PUSH_TOKEN_POSTED)) registerPushToken(token)
        }
    }

    /** Rechecked under [lock]: an [enterBackground] since the caller's check must not open the socket again. */
    private fun startSocket() {
        synchronized(lock) {
            if (stopped || inBackground) return
            socket.start()
        }
    }

    private fun startTicker() {
        synchronized(lock) {
            // Rechecked here: an [enterBackground] since the caller's check must not restart it.
            if (stopped || inBackground || ticker?.isActive == true) return
            ticker = scope.launch {
                while (true) {
                    suspendRunCatching {
                        connectivity.tick()
                        realtime.expire()
                    }.onFailure(::reportFailure)
                    delay(1000)
                }
            }
        }
    }

    private fun stopTicker() {
        synchronized(lock) {
            ticker?.cancel()
            ticker = null
        }
    }

    fun stop() {
        synchronized(lock) {
            if (stopped) return
            stopped = true
        }
        loops.forEach { it.cancel() }
        loops.clear()
        stopTicker()
        socket.stop()
        reads.stop()
        autoSaveQueue.close()
        scope.cancel()
        io.cancel()
    }

    /** The server treats a device silent for 40 s as offline for push: close the socket as soon as the app leaves the screen. */
    fun enterBackground() {
        synchronized(lock) {
            inBackground = true
            if (!started || stopped) return
        }
        stopTicker()
        socket.stop()
    }

    fun enterForeground() {
        val startWork = synchronized(lock) {
            inBackground = false
            if (!started || stopped) return
            startWorkDue.also { startWorkDue = false }
        }
        startTicker()
        startSocket()
        reofferOpenConversationRead()
        sendHeldReads()
        if (startWork) runStartWork() else scope.launch { syncNow() }
    }

    private fun sendHeldReads() {
        if (inBackground) return
        val held = synchronized(lock) {
            heldReads.mapNotNull { id -> offeredReads[id]?.let { id to it } }.also { heldReads.clear() }
        }
        held.forEach { (conversationId, seq) -> reads.markSeen(conversationId, seq) }
    }

    /** Skip the socket's backoff wait and pull what was missed. */
    private fun networkCameBack() {
        if (inBackground || stopped) return
        socket.stop()
        startSocket()
        scope.launch { syncNow() }
    }

    private fun handle(event: SocketEvent) {
        realtime.handle(event)
        when (event) {
            SocketEvent.Connected -> {
                connectivity.report(true)
                reofferOpenConversationRead()
                scope.launch {
                    syncNow()
                    bijoux.loadInBackground()
                }
            }
            SocketEvent.Poke -> scope.launch { syncNow() }
            // A transport outcome, unless we closed it ourselves for the background.
            SocketEvent.Disconnected -> if (!inBackground && !stopped) connectivity.report(false)
            else -> Unit
        }
    }

    private fun reofferOpenConversationRead() {
        if (inBackground) return
        val conversationId = openConversationId ?: return
        val seq = synchronized(lock) { offeredReads[conversationId] } ?: return
        reads.markSeen(conversationId, seq)
    }

    /** Returns whether the sync succeeded. */
    suspend fun syncNow(): Boolean {
        // A stopped session must not write into a store that may already hold the next account.
        if (stopped) return false
        return try {
            syncEngine.sync()
            _completedSyncs.update { it + 1 }
            // A Bijou may have ended since: the badge follows the clock too.
            bijoux.refreshBadge()
            // Not for a push in the background: the next sync in the foreground reads them (#309).
            if (!inBackground && publicGroupsDue.getAndSet(false)) io.launch { refreshPublicGroups() }
            if (!inBackground && commandsDue.getAndSet(false)) io.launch { refreshCommands() }
            true
        } catch (e: ApiError) {
            if (e.isUnauthorized) onUnauthorized()
            false
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            // Transport failures reach the offline banner through the client hooks; the next trigger retries.
            false
        }
    }

    /**
     * `POST /devices/push-token`: at each session start and whenever Firebase renews the token.
     * A 401 still ends the session, through the client hooks.
     */
    suspend fun registerPushToken(fcmToken: String) {
        if (stopped || !pushEnabled()) return
        try {
            api.registerPushKey(fcmToken, pushKey)
            if (!stopped) store.setMeta(MetaKey.PUSH_TOKEN_POSTED, postedMarker(fcmToken))
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            // Posted again at the next start in the foreground, or in the background since it differs from the last one posted.
        }
    }

    /**
     * « Notifications de ce serveur » (rule 10), once the switch is saved: off, `DELETE /devices/push-token` (this
     * server pushes nothing more here); on, the token is posted again. A failure is tried again at the next start.
     */
    suspend fun applyPushEnabled() {
        if (stopped) return
        if (pushEnabled()) {
            store.setMeta(MetaKey.PUSH_TOKEN_POSTED, null)
            pushTokens?.token()?.let { registerPushToken(it) }
        } else {
            deletePushTokenIfPosted(force = true)
        }
    }

    private suspend fun deletePushTokenIfPosted(force: Boolean = false) {
        if (!force && store.meta(MetaKey.PUSH_TOKEN_POSTED) == null) return
        try {
            api.deletePushToken()
            if (!pushEnabled()) store.setMeta(MetaKey.PUSH_TOKEN_POSTED, null)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            // The marker stays: tried again at the next start.
        }
    }

    /** What was posted: the token, and the key id once there is one, so an app that gains its key posts again. */
    private fun postedMarker(token: String) = pushKey?.let { "$token|${it.keyId}" } ?: token

    /** Outcome of [handleRemoteNotification]. */
    data class PushOutcome(val synced: Boolean, val positions: Map<String, ReadNotifications.Position>)

    /**
     * A push came (the app may be in the background, or just started for it): sync, then the read
     * positions up to which the app removes its notifications. Never opens the socket.
     */
    suspend fun handleRemoteNotification(): PushOutcome {
        val synced = syncNow()
        return PushOutcome(synced, background { runCatching { store.readPositions(me) }.getOrDefault(emptyMap()) })
    }

    private fun flushOutbox() {
        io.launch { outbox.flush() }
    }

    /** Store writes after a request run off the caller's thread (screens call from the main thread). */
    private suspend fun <T> background(block: suspend () -> T): T = withContext(Dispatchers.IO) { block() }

    // Messages

    // The writes below run off the caller's thread: screens call them from the main thread.

    fun sendText(text: String, conversationId: String, replyToId: String?) {
        val body = text.trim()
        if (body.isEmpty()) return
        io.launch {
            store.enqueueText(conversationId, body, replyToId, me)
            outbox.flush()
        }
    }

    /** [jpeg] is already prepared (see `ImagePreparer`). */
    fun sendPhoto(jpeg: ByteArray, caption: String, conversationId: String, replyToId: String?) {
        io.launch {
            store.enqueueImage(conversationId, jpeg, caption.trim(), replyToId, me)
            outbox.flush()
        }
    }

    /** An own animated GIF or WebP (#13), already checked ([AnimatedImageSniffer.check]): uploaded as is. */
    fun sendAnimated(data: ByteArray, info: AnimatedImageInfo, caption: String, conversationId: String, replyToId: String?) {
        io.launch {
            store.enqueueImage(conversationId, data, caption.trim(), replyToId, me, image = ImageDto(info.mime, info.width, info.height, animated = true))
            outbox.flush()
        }
    }

    /** A GIF touched in the picker (#13): shown at once, sent by its id, with the reply under way. */
    fun sendGif(item: GifItem, conversationId: String, replyToId: String?) {
        io.launch {
            store.enqueueGif(conversationId, item.id, item.width, item.height, replyToId, me)
            outbox.flush()
        }
    }

    /** The picker's pages (#13): the trends without text. */
    suspend fun gifs(query: String, page: Int): GifPage {
        val text = GifSearch.normalize(query)
        return if (text.isEmpty()) api.gifsTrending(page) else api.gifsSearch(text, page)
    }

    /** A recorded voice message (#14), at least [Voice.MIN_MS] long: queued like a photo. */
    fun sendVoice(audio: ByteArray, durationMs: Long, conversationId: String, replyToId: String?) {
        io.launch {
            store.enqueueVoice(conversationId, audio, durationMs, replyToId, me)
            outbox.flush()
        }
    }

    /** A chosen file, 1 byte to [FileAttachment.MAX_FILE_BYTES], sent as is: queued like a photo, [caption] as its text. */
    fun sendFile(data: ByteArray, name: String, mime: String, caption: String, conversationId: String, replyToId: String?) {
        io.launch {
            store.enqueueFile(conversationId, data, name, mime, caption.trim(), replyToId, me)
            outbox.flush()
        }
    }

    /**
     * A video (2026-11-12): [videoPath] is the compressed MP4 already in the app's storage (the outbox deletes it once
     * sent or discarded), [poster] its JPEG, shown by the pending bubble.
     */
    fun sendVideo(videoPath: String, poster: ByteArray?, video: VideoDto, caption: String, conversationId: String, replyToId: String?) {
        io.launch {
            store.enqueueVideo(conversationId, videoPath, poster, video, caption.trim(), replyToId, me)
            outbox.flush()
        }
    }

    /**
     * One message of a share from another app, queued now and in the caller's order (it awaits each one, so a
     * single attachment is in memory at a time). Nothing leaves before [sendQueued].
     */
    suspend fun queueShared(message: SharedMessage, conversationId: String) {
        background {
            when (message) {
                is SharedMessage.Text -> message.body.trim().takeIf { it.isNotEmpty() }?.let { store.enqueueText(conversationId, it, null, me) }
                is SharedMessage.Photo -> store.enqueueImage(conversationId, message.jpeg, message.caption.trim(), null, me)
                is SharedMessage.Animated -> store.enqueueImage(
                    conversationId, message.data, message.caption.trim(), null, me,
                    image = ImageDto(message.info.mime, message.info.width, message.info.height, animated = true),
                )
                is SharedMessage.File -> store.enqueueFile(conversationId, message.data, message.name, message.mime, message.caption.trim(), null, me)
                is SharedMessage.Video -> store.enqueueVideo(conversationId, message.path, message.poster, message.video, message.caption.trim(), null, me)
            }
        }
    }

    /** Sends what [queueShared] queued (and anything else waiting in the outbox). */
    fun sendQueued() = flushOutbox()

    fun retry(clientId: String) {
        io.launch {
            store.retryOutbox(clientId)
            outbox.flush()
        }
    }

    fun discard(clientId: String) {
        io.launch { store.discardOutbox(clientId) }
    }

    suspend fun edit(messageId: String, body: String) = background { store.saveMessage(api.editMessage(messageId, body)) }

    suspend fun delete(messageId: String) = background { store.saveMessage(api.deleteMessage(messageId)) }

    /** Sends a poll (online only, not through the outbox); the answer is stored at once. */
    suspend fun sendPoll(
        conversationId: String, question: String, options: List<String>, multiple: Boolean, anonymous: Boolean, allowAdd: Boolean,
        closesAt: java.time.Instant?,
    ) = background {
        val body = com.riento.bije.kit.model.Requests.sendPoll(
            java.util.UUID.randomUUID().toString(), question, options, multiple, anonymous, allowAdd, closesAt?.toString(),
        )
        store.insertMessage(api.sendPoll(conversationId, body))
    }

    /** My answers to a poll (empty: no vote). Online only; the answer, with my votes, is stored at once. */
    suspend fun votePoll(messageId: String, optionIds: List<String>) = background { store.saveMessage(api.votePoll(messageId, optionIds)) }

    suspend fun addPollOption(messageId: String, text: String) = background { store.saveMessage(api.addPollOption(messageId, text)) }

    /** « Terminer le sondage »: the author or an admin of the group. */
    suspend fun closePoll(messageId: String) = background { store.saveMessage(api.closePoll(messageId)) }

    /**
     * A reaction refused with `blocked` (#3) does not throw: the conversation's composer says « Tu ne peux pas écrire… »
     * instead ([cannotWrite]), or nothing more when it is the bar of a person I blocked.
     */
    suspend fun toggleReaction(messageId: String, emoji: String, isMine: Boolean) {
        try {
            if (isMine) api.unsetReaction(messageId, emoji) else api.setReaction(messageId, emoji)
        } catch (e: ApiError) {
            if (e.code != "blocked") throw e
            background { store.message(messageId)?.conversationId }?.let(::refusedAsBlocked) ?: throw e
            return
        }
        syncNow()
    }

    /** The newest message of [conversationId] is on screen at [seq]. */
    fun markSeen(conversationId: String, seq: Long) {
        synchronized(lock) {
            offeredReads[conversationId] = maxOf(offeredReads[conversationId] ?: seq, seq)
            // In the background nothing is read; the position is offered again on foreground.
            if (inBackground) {
                heldReads += conversationId
                return
            }
        }
        io.launch { reads.markSeen(conversationId, seq) }
    }

    /**
     * The conversation on screen opened marked « non lu » and its newest message ([seq], 0 when it
     * has none) is on screen with nothing new to read: `PUT …/read` clears the mark. One call at a
     * time per conversation; after a failure the screen offers it again the next time the read rule fires.
     */
    fun clearUnreadMark(conversationId: String, seq: Long) {
        synchronized(lock) {
            if (inBackground || stopped || !clearingMarks.add(conversationId)) return
        }
        io.launch {
            try {
                reads.markRead(conversationId, seq)
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (_: Exception) {
                // The mark stays (here and on the server) until the next attempt.
            } finally {
                synchronized(lock) { clearingMarks -= conversationId }
            }
        }
    }

    fun userIsTyping(conversationId: String) {
        if (typingThrottle.shouldSend(conversationId, Instant.now())) socket.sendTyping(conversationId)
    }

    /** Older history when the user scrolls to the top: messages before [beforeSeq]. Returns how many came. */
    suspend fun loadOlder(conversationId: String, beforeSeq: Long): Int = background {
        val page = api.history(conversationId, beforeSeq)
        store.saveHistory(page)
        page.messages.size
    }

    // AI

    suspend fun summarize(conversationId: String): SummaryOutcome = try {
        SummaryOutcome.Summary(api.summary(conversationId))
    } catch (e: ApiError) {
        when {
            e.status == 400 -> SummaryOutcome.NothingToSummarize
            e.code == "ai_unavailable" -> SummaryOutcome.AiOffline
            e.code == "ai_timeout" -> SummaryOutcome.TimedOut
            e is ApiError.Transport && e.reason.contains("timeout", ignoreCase = true) -> SummaryOutcome.TimedOut
            else -> SummaryOutcome.Failed(UserFacingError.message(e))
        }
    }

    // « Traduire » (spec 2026-11-04-translate-command-design.md, « Traduction privée »): for me alone, kept on this device

    /** The languages « Traduire en… » offers, read once per session. Throws the [ApiError] (shown as usual). */
    suspend fun translationLanguages(): List<TranslationLanguage> =
        languages ?: background { api.translationLanguages() }.also { languages = it }

    /**
     * Translates [messageId] for me alone into [lang] (a code of [translationLanguages]), or null for the device's
     * language (its locale goes along, the server's fallback). The translation is kept on this device, unless the
     * message changed meanwhile. One request per message at a time: a second tap while one is on its way does nothing.
     * Throws [TranslationRefusal] for an alert of its own (the AI, nothing to translate, already in that language, an
     * unknown language), else the [ApiError].
     */
    suspend fun translate(messageId: String, lang: String?) {
        val madeFrom = background { store.message(messageId) } ?: return
        var claimed = false
        _translating.update { current ->
            claimed = messageId !in current
            current + messageId
        }
        if (!claimed) return
        try {
            val generation = store.generation
            val translation = try {
                background { api.translateMessage(messageId, lang, java.util.Locale.getDefault().toLanguageTag()) }
            } catch (e: ApiError) {
                // « Ce message est déjà en anglais »: the name comes from the list (fetched if need be, else none).
                val names = if (e.status == 400) languages ?: suspendRunCatching { translationLanguages() }.getOrNull().orEmpty() else emptyList()
                throw PrivateTranslation.refusal(e, names)?.let(::TranslationRefusal) ?: e
            }
            background { store.savePrivateTranslation(translation.copy(messageId = messageId), madeFrom, generation) }
        } catch (_: StoreWipedException) {
            // Logged out meanwhile: nothing to keep.
        } finally {
            _translating.update { it - messageId }
        }
    }

    /** « Masquer la traduction »: the bubble shows the message again; asking again translates it again. */
    suspend fun hideTranslation(messageId: String) = background { store.deletePrivateTranslation(messageId) }

    // Conversations

    /**
     * Direct: [memberIds] is the one other person. A group is private unless [visibility] is public (#15); a public
     * group may have no other member. Returns the conversation id, already saved locally.
     */
    suspend fun createConversation(
        kind: String,
        title: String?,
        memberIds: List<String>,
        visibility: String = Visibility.PRIVATE,
    ): String = background {
        val created = api.createConversation(Requests.createConversation(kind, title, memberIds, visibility.takeIf { kind == "group" }))
        store.saveConversation(created)
        syncNow()
        // A server older than public groups ignores the field: the group exists, but private.
        if (kind == "group" && created.conversation.visibility != visibility) throw FeatureUnavailable.GroupVisibility
        // `skipped_member_ids` (#3) is never shown: it would tell that they blocked me.
        created.conversation.id
    }

    /** `GET /conversations/public` (#15): fetched each time the list opens, never stored. */
    suspend fun publicGroups(): PublicConversationsResponse = api.publicConversations()

    /**
     * The list of public groups loaded: the dot goes off at once and `PUT /conversations/public/seen` records
     * the visit as of [listedAt] (the list's `listed_at`: a group made public after it stays new) for my other
     * devices, fire and forget (an older server's 404 or 405 is ignored like any failure).
     */
    fun markPublicGroupsSeen(listedAt: String? = null) {
        publicGroupsVisits.incrementAndGet()
        _hasNewPublicGroups.value = false
        io.launch {
            try {
                api.markPublicGroupsSeen(listedAt)
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (_: Exception) {
                // The server keeps the previous visit: its groups show « Nouveau » again next time.
            }
        }
    }

    /** Reads the dot again from `GET /conversations/public`. A failure keeps it as it was; offline, the next successful sync retries. */
    private suspend fun refreshPublicGroups() {
        val visits = publicGroupsVisits.get()
        try {
            val groups = api.publicConversations().conversations
            if (publicGroupsVisits.get() == visits) _hasNewPublicGroups.value = groups.any { it.isNew }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: ApiError.Transport) {
            publicGroupsDue.set(true)
        } catch (_: Exception) {
            // An error answer (a server older than public groups: 404): as it was until the next event or session.
        }
    }

    /** Reads the « / » commands. Offline: again after the next successful sync; an error answer (404): none this session. */
    private suspend fun refreshCommands() {
        try {
            _commands.value = api.commands()
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: ApiError.Transport) {
            commandsDue.set(true)
        } catch (_: Exception) {
            // A server older than the commands: the menu stays closed.
        }
    }

    // Reminders (#285): online only, never queued, nothing stored.

    /**
     * `/rappel` or `/rappelperso` typed in [conversationId]: [text] goes as typed to `POST …/reminders`, quoting
     * [replyToId]. Throws the [ApiError] to show with [com.riento.bije.kit.presentation.Reminders.refusal].
     */
    suspend fun scheduleReminder(conversationId: String, text: String, replyToId: String?): ReminderDto = background {
        api.createReminder(conversationId, java.util.UUID.randomUUID().toString(), text, replyToId)
    }

    /** « Mes rappels »: my pending reminders, soonest first, read each time the page opens. */
    suspend fun myReminders(): List<ReminderDto> = background { api.myReminders() }

    /** Cancels a reminder; a `/rappelatous` one loses its « Reviendra le … » through the next sync. */
    suspend fun deleteReminder(id: String) {
        background { api.deleteReminder(id) }
        scope.launch { syncNow() }
    }

    // Invitations from the app (spec 2026-12-27-one-click-server-design.md): online only, nothing stored.

    /** « Créer le lien »: one or ten sign-ups, valid 7 days. Errors read with [com.riento.bije.kit.presentation.Invites.failure]. */
    suspend fun createInvite(choice: com.riento.bije.kit.presentation.Invites.Choice): com.riento.bije.kit.model.InviteDto =
        background { api.createInvite(choice.uses) }

    /** « Invitations en cours », newest first, read each time the page opens. */
    suspend fun invites(): List<com.riento.bije.kit.model.InviteDto> = background { api.invites() }

    /** « Retirer », without confirmation. */
    suspend fun revokeInvite(code: String) = background { api.revokeInvite(code) }

    /** `/bijou` (#319): the title and moment the server reads in the composer's whole text. */
    suspend fun bijouDraft(text: String): BijouDraftDto = background { api.bijouDraft(text) }

    /**
     * A queued text that is a server command and came back 400 `bad_request` (its usage was wrong), or a translation
     * the AI could not make (503, 504).
     */
    private fun commandFailed(item: OutboxRecord, error: ApiError) {
        if (item.kind != "text") return
        val body = item.body ?: return
        // `/traduire`, `/reecrire`: the AI's 503 or 504, or an unknown language (2026-11-04).
        SlashCommands.parse(body)?.first?.takeIf { it in SlashCommands.TRANSLATIONS }?.let { translation ->
            SlashCommands.translationRefusal(error, translation)?.let { message ->
                _commandErrors.tryEmit(CommandError(item.conversationId, item.clientId, body, message, item.replyToId))
                return
            }
        }
        if (error.status != 400 || error.code != "bad_request") return
        val list = _commands.value
        val (name, _) = SlashCommands.parse(body, list) ?: return
        val command = list.firstOrNull { it.name == name && it.kind == SlashCommand.SERVER } ?: return
        val message = if ((error as? ApiError.Http)?.serverMessage == SlashCommands.TOO_MANY_REMINDERS_SERVER) {
            SlashCommands.TOO_MANY_REMINDERS
        } else {
            SlashCommands.usageError(command)
        }
        _commandErrors.tryEmit(CommandError(item.conversationId, item.clientId, body, message, item.replyToId))
    }

    /** Joins a public group, saved like a creation's answer. Returns its id. */
    suspend fun joinPublicGroup(conversationId: String): String = background {
        val joined = api.joinConversation(conversationId)
        store.saveConversation(joined)
        syncNow()
        joined.conversation.id
    }

    /** `GET /users` into the store (registrations emit no event). */
    suspend fun refreshDirectory() = background { store.saveUsers(api.users()) }

    suspend fun rename(conversationId: String, title: String) {
        api.updateConversation(conversationId, Requests.updateConversation(title = title))
        syncNow()
    }

    /** The group's photo, [jpeg] already prepared. */
    suspend fun setGroupPhoto(conversationId: String, jpeg: ByteArray) {
        val upload = api.uploadMedia(jpeg, com.riento.bije.kit.net.MediaPurpose.AVATAR)
        val updated: ConversationDto = api.updateConversation(
            conversationId, Requests.updateConversation(avatar = com.riento.bije.kit.model.Change.Set(upload.id)),
        )
        syncNow()
        // A server that ignores the field answers without the photo.
        if (updated.avatarMediaId != upload.id) throw FeatureUnavailable.GroupPhoto
    }

    /** The group's emoji instead of a photo (the server removes the photo), picked with the reaction picker. */
    suspend fun setGroupEmoji(conversationId: String, emoji: String) {
        val updated = api.updateConversation(conversationId, Requests.updateConversation(emoji = Change.Set(emoji)))
        syncNow()
        // A server that ignores the field answers without the emoji.
        if (updated.avatarEmoji != emoji) throw FeatureUnavailable.GroupEmoji
    }

    /** Back to the group symbol: both fields are cleared, so whichever is set goes (an older server clears the photo). */
    suspend fun removeGroupPicture(conversationId: String) {
        api.updateConversation(conversationId, Requests.updateConversation(avatar = Change.Remove, emoji = Change.Remove))
        syncNow()
    }

    /**
     * Description and AI instructions of a group (admins); blank text clears the field. Only a field that
     * differs from what the editor opened with (`was…`) is sent, so another admin's change to the other
     * field stays.
     */
    suspend fun setGroupAbout(
        conversationId: String,
        description: String,
        aiInstructions: String,
        wasDescription: String?,
        wasAiInstructions: String?,
    ) {
        val d = groupAboutChange(description, wasDescription)
        val i = groupAboutChange(aiInstructions, wasAiInstructions)
        if (d == Change.Unchanged && i == Change.Unchanged) return
        val updated = api.updateConversation(conversationId, Requests.updateConversation(description = d, aiInstructions = i))
        syncNow()
        // A server that ignores the fields answers without them.
        if (!groupAboutApplied(d, updated.description) || !groupAboutApplied(i, updated.aiInstructions)) {
            throw FeatureUnavailable.GroupAbout
        }
    }

    /** Makes a group public or private again (the owner, #15). */
    suspend fun setVisibility(conversationId: String, visibility: String) {
        val updated = api.updateConversation(conversationId, Requests.updateConversation(visibility = visibility))
        syncNow()
        // A server that ignores the field answers without it, read as private.
        if (updated.visibility != visibility) throw FeatureUnavailable.GroupVisibility
    }

    /** Switches the group's AI memory (admins). On: `backfill` makes it read the last 2,000 messages first. Off: it forgets everything. */
    suspend fun setAiMemory(conversationId: String, enabled: Boolean, backfill: Boolean) {
        val updated = api.updateConversation(conversationId, Requests.aiMemory(enabled, backfill))
        syncNow()
        // A server that ignores the field answers without it.
        if (updated.aiMemoryEnabled != enabled) throw FeatureUnavailable.AiMemory
    }

    /** Hides the conversation from external AI agents, or shows it again: the group's flag (admins), my own refusal in a direct conversation. */
    suspend fun setAgentsBlocked(conversationId: String, blocked: Boolean) {
        val updated = api.updateConversation(conversationId, Requests.agentsBlocked(blocked))
        syncNow()
        // A server that ignores the field answers without it.
        if (updated.agentsBlocked == null) throw FeatureUnavailable.AgentsBlock
    }

    /** What the AI remembers of a group; a server without the route (404) is too old. */
    suspend fun aiMemory(conversationId: String): AiMemoryResponse = try {
        api.aiMemory(conversationId)
    } catch (e: ApiError) {
        if (e.status == 404) throw FeatureUnavailable.AiMemory else throw e
    }

    private fun groupAboutChange(text: String, was: String?): Change<String> {
        val new = text.trim()
        return when {
            new == was.orEmpty().trim() -> Change.Unchanged
            new.isEmpty() -> Change.Remove
            else -> Change.Set(new)
        }
    }

    private fun groupAboutApplied(change: Change<String>, value: String?): Boolean = when (change) {
        Change.Unchanged -> true
        Change.Remove -> value == null
        is Change.Set -> value == change.value
    }

    suspend fun addMember(conversationId: String, userId: String) {
        api.addMember(conversationId, userId)
        syncNow()
    }

    suspend fun removeMember(conversationId: String, userId: String) {
        api.removeMember(conversationId, userId)
        syncNow()
    }

    suspend fun leave(conversationId: String) = removeMember(conversationId, me)

    /** "admin" names [userId] admin, "member" takes the role back (mine included). Group admins; never the owner's role. */
    suspend fun setMemberRole(conversationId: String, userId: String, role: String) {
        // An older server only has `DELETE` on this path.
        groupRolesCall(oldServerStatus = 405) { api.setMemberRole(conversationId, userId, role) }
        syncNow()
    }

    /** The owner hands the group to [userId], another human member, who becomes admin too. I stay admin. */
    suspend fun transferOwner(conversationId: String, userId: String) {
        // An older server has no such route.
        groupRolesCall(oldServerStatus = 404) { api.transferOwner(conversationId, userId) }
        syncNow()
    }

    /** The owner leaves a group where other people remain: the server wants another owner first. */
    suspend fun leaveAsOwner(conversationId: String, newOwner: String) {
        transferOwner(conversationId, newOwner)
        leave(conversationId)
    }

    /** Role ("admin" or "member") of the people added to the group from now on (group admins). */
    suspend fun setNewMemberRole(conversationId: String, role: String) {
        val updated = api.updateConversation(conversationId, Requests.newMemberRole(role))
        syncNow()
        // A server that ignores the field answers without it.
        if (updated.newMemberRole != role) throw FeatureUnavailable.GroupRoles
    }

    private suspend fun groupRolesCall(oldServerStatus: Int, block: suspend () -> Unit): Unit = try {
        block()
    } catch (e: ApiError) {
        if (e.status == oldServerStatus) throw FeatureUnavailable.GroupRoles else throw e
    }

    /** null unmutes. */
    suspend fun mute(conversationId: String, until: Instant?): Unit = background {
        api.mute(conversationId, until)
        store.setMuted(conversationId, me, until)
        syncNow()
    }

    /** « Non lu » on the list: `PUT …/unread`, then the mark shows at once (the `member.updated` event follows). */
    suspend fun markUnread(conversationId: String): Unit = background {
        try {
            api.markUnread(conversationId)
        } catch (e: ApiError) {
            if (e.status == 404) throw FeatureUnavailable.MarkUnread else throw e
        }
        store.setMarkedUnread(conversationId, me, true)
    }

    /** My nickname and title in a group (#261); the server answers with `member.updated`, then the sync shows them. */
    suspend fun setNickname(conversationId: String, nickname: String?, title: String?): Unit = background {
        try {
            api.setNickname(conversationId, nickname?.trim()?.ifEmpty { null }, title?.trim()?.ifEmpty { null })
        } catch (e: ApiError) {
            if (e.status == 404 || e.status == 405) throw FeatureUnavailable.Nickname else throw e
        }
        syncNow()
    }

    /** « Lu » on the list: read up to the conversation's last message, which also clears my « non lu » mark. */
    suspend fun markRead(conversationId: String): Unit = background {
        reads.markRead(conversationId, store.conversation(conversationId)?.lastSeq ?: 0)
    }

    // Reaction stats

    suspend fun leaderboard(conversationId: String): LeaderboardResponse = statsCall { api.leaderboard(conversationId) }

    suspend fun myStats(period: StatsPeriod): MyStatsResponse = statsCall { api.myStats(period) }

    private suspend fun <T> statsCall(block: suspend () -> T): T = try {
        block()
    } catch (e: ApiError) {
        if (e.status == 404) throw FeatureUnavailable.Stats else throw e
    }

    // Quick reactions

    /**
     * Sets the list of [scope]; null removes it, so the next level applies again. A list with no
     * valid emoji left is ignored. My own lists are written to the store before the request (the
     * menus follow at once) and restored if it fails.
     */
    suspend fun setQuickReactions(emojis: List<String>?, scope: com.riento.bije.kit.presentation.QuickReactions.Scope): Unit = background {
        val change = com.riento.bije.kit.presentation.QuickReactions.change(emojis) ?: return@background
        val list = change.emojis
        val group = scope is com.riento.bije.kit.presentation.QuickReactions.Scope.Group
        val previous = if (group) null else store.quickReactionPrefs()
        if (!group) store.setQuickReactionPref(list, (scope as? com.riento.bije.kit.presentation.QuickReactions.Scope.MineIn)?.conversationId)
        try {
            when (scope) {
                com.riento.bije.kit.presentation.QuickReactions.Scope.Mine -> api.setQuickReactions(list)
                is com.riento.bije.kit.presentation.QuickReactions.Scope.MineIn -> api.setQuickReactions(list, scope.conversationId)
                is com.riento.bije.kit.presentation.QuickReactions.Scope.Group -> {
                    val conversation = api.setGroupQuickReactions(list, scope.conversationId)
                    // A server older than the feature ignores the field and answers without it.
                    if (list != null && conversation.quickReactions == null) {
                        syncNow()
                        throw FeatureUnavailable.QuickReactions
                    }
                }
            }
        } catch (e: Exception) {
            previous?.let { runCatching { store.restoreQuickReactionPrefs(it) } }
            if (e is ApiError && e.status == 404) throw FeatureUnavailable.QuickReactions
            throw e
        }
        syncNow()
    }

    // Terms of use, blocks and reports (#3)

    /** « J'accepte »: `PUT /users/me/terms`, then my stored settings say so (the server's `settings.changed` confirms). */
    suspend fun acceptTerms(): Unit = background {
        api.acceptTerms()
        store.settings()?.let { store.replaceSettings(it.copy(termsAccepted = true)) }
    }

    /** Blocks [userId]: shown at once (my stored list), undone if the server refuses. */
    suspend fun block(userId: String) = changeBlock(userId, blocked = true)

    suspend fun unblock(userId: String) = changeBlock(userId, blocked = false)

    private suspend fun changeBlock(userId: String, blocked: Boolean): Unit = background {
        val current = store.settings() ?: SettingsDto()
        val wasBlocked = userId in current.blocked
        store.replaceSettings(current.withBlocked(userId, blocked))
        // A new list: the « Tu ne peux pas écrire… » notices go (the next send tells again).
        _cannotWrite.value = emptyMap()
        try {
            if (blocked) api.blockUser(userId) else api.unblockUser(userId)
        } catch (e: Exception) {
            // Only this person goes back as they were: a sync may have changed the rest meanwhile.
            runCatching { store.settings()?.let { store.replaceSettings(it.withBlocked(userId, wasBlocked)) } }
            throw blocksUnavailable(e)
        }
    }

    private fun SettingsDto.withBlocked(userId: String, blocked: Boolean): SettingsDto {
        val others = blockedUserIds.orEmpty().filter { it != userId }
        return copy(blockedUserIds = if (blocked) others + userId else others)
    }

    /** A server older than blocks and reports answers 404 on their routes. */
    private fun blocksUnavailable(e: Exception): Exception = if (e is ApiError && e.status == 404) FeatureUnavailable.Blocks else e

    /** « Signaler »: [reason] as typed (trimmed by the request); [blockUserId]: « Bloquer aussi … » ticked. */
    suspend fun report(messageId: String, reason: String?, blockUserId: String?) {
        background {
            try {
                api.reportMessage(messageId, reason)
            } catch (e: Exception) {
                throw blocksUnavailable(e)
            }
        }
        blockUserId?.let { block(it) }
    }

    // Settings

    /**
     * Changes my settings (null leaves one as it is). They are written to the store before the request
     * (the screens follow at once), then replaced by the server's answer, or restored if it fails.
     */
    suspend fun updateSettings(
        showOthersStyles: Boolean? = null, autoSavePhotos: Boolean? = null, autoSaveVideos: Boolean? = null,
    ): Unit = background {
        val previous = store.settings()
        val current = previous ?: SettingsDto()
        val wanted = current.copy(
            showOthersStyles = showOthersStyles ?: current.showOthersStyles,
            autoSavePhotos = autoSavePhotos ?: current.autoSavePhotos,
            autoSaveVideos = autoSaveVideos ?: current.autoSaveVideos,
        )
        if (wanted == current) return@background
        store.replaceSettings(wanted)
        val answer = try {
            api.updateSettings(Requests.settings(showOthersStyles, autoSavePhotos, autoSaveVideos))
        } catch (e: Exception) {
            runCatching { store.restoreSettings(previous) }
            if (e is ApiError && e.status == 404) throw FeatureUnavailable.Settings
            throw e
        }
        store.replaceSettings(answer)
        // A server older than « Enregistrer les photos reçues » ignores the field and answers without it.
        if (autoSavePhotos == true && !answer.autoSavePhotos) throw FeatureUnavailable.Settings
        // Likewise for the videos' switch, from a server older than 2026-11-12 (#358).
        if (autoSaveVideos == true && !answer.autoSaveVideos) throw FeatureUnavailable.Settings
    }

    /**
     * My own choice for the photos received in [conversationId] (null: as my account), private to me. Written to
     * my stored settings before the request and restored if it fails, like [updateSettings]; the server's
     * `settings.changed` then brings `GET /settings` back. A server older than the route (404) is reported.
     */
    suspend fun setConversationAutoSave(conversationId: String, value: Boolean?): Unit = background {
        val previous = store.settings()
        val current = previous ?: SettingsDto()
        val wanted = current.copy(autoSavePhotosOverrides = SavePhotos.withOverride(current.autoSavePhotosOverrides, conversationId, value))
        if (wanted == current) return@background
        store.replaceSettings(wanted)
        try {
            api.setConversationAutoSave(conversationId, value)
        } catch (e: Exception) {
            runCatching { store.restoreSettings(previous) }
            if (e is ApiError && e.status == 404) throw FeatureUnavailable.Settings
            throw e
        }
    }

    // Shared media, links and files

    /** One page of a tab of « Médias, liens et fichiers », fetched each time (never stored); 404: an older server. */
    suspend fun shared(conversationId: String, tab: SharedTab, before: Long?): SharedPage = try {
        api.shared(conversationId, tab, before)
    } catch (e: ApiError) {
        if (e.status == 404) throw FeatureUnavailable.SharedMedia else throw e
    }

    // Message search (#31)

    /**
     * One page of `GET /search/messages` (#31), never stored: in [conversationId], or all my conversations when null.
     * Each message comes with its author's name as its conversation shows it (#261). 404: a server older than the search.
     * [includeBijoux] (a conversation's search, spec 2026-11-20-conversation-bijoux-design.md): the discussions of its
     * Bijoux too, each result keeping its own conversation.
     */
    suspend fun searchMessages(query: String, conversationId: String?, before: String?, includeBijoux: Boolean = false): MessageSearch.Page {
        val page = try {
            api.searchMessages(query, conversationId, before, MessageSearch.PAGE_SIZE, includeBijoux)
        } catch (e: ApiError) {
            if (e.status == 404) throw FeatureUnavailable.MessageSearch else throw e
        }
        return MessageSearch.Page(hits(page.messages), page.nextBefore)
    }

    /**
     * « Demander à l'IA » (spec 2026-11-06-ask-ai-search-design.md): [question] answered from my messages, in
     * [conversationId] or all my conversations when null; nothing stored. Its sources come as rows of the search, with
     * their authors' names. 404: a server older than the feature.
     */
    suspend fun askAi(question: String, conversationId: String?): AskAi.Answer {
        val answer = try {
            api.askAi(question, conversationId)
        } catch (e: ApiError) {
            if (e.status == 404) throw FeatureUnavailable.AskAi else throw e
        }
        return AskAi.Answer(answer.answer, hits(answer.sources), answer.queries)
    }

    /** Messages found, each with its author's name as its conversation shows it (#261), « Quelqu'un » when unknown. */
    private suspend fun hits(messages: List<MessageDto>): List<MessageSearch.Hit> {
        val names = background {
            store.db.read { d ->
                messages.map { it.conversationId to it.authorId }.distinct()
                    .associateWith { (conversation, author) -> Queries.nameIn(d, conversation, author) }
            }
        }
        return messages.map { message ->
            MessageSearch.Hit(message, names[message.conversationId to message.authorId] ?: MessageSearch.SOMEONE, message.authorId == me)
        }
    }

    /**
     * Before jumping to a message that is not in the app (a search result, a quote, a notification, #31): a sync for
     * a message newer than the app's (or of unknown [seq]), then older history, [JUMP_PAGE_SIZE] messages at a time,
     * stored like a scroll to the top, until the message is here; [JUMP_MAX_PAGES] pages at most. With its [seq]
     * known, it stops once the oldest message here is at that seq or before. True once the message is here; false
     * past the pages, on a failure, or with nothing older left.
     */
    suspend fun loadUntil(conversationId: String, messageId: String, seq: Long? = null): Boolean = background {
        fun isHere() = store.message(messageId)?.conversationId == conversationId
        if (isHere()) return@background true
        val newest = store.db.read { Queries.latestSeq(it, conversationId) }
        if (seq == null || newest == null || seq > newest) {
            syncNow()
            if (isHere()) return@background true
        }
        repeat(JUMP_MAX_PAGES) {
            val oldest = store.db.read { Queries.oldestSeq(it, conversationId) }
                ?: store.conversation(conversationId)?.lastSeq?.plus(1)
                ?: return@background false
            if (oldest <= 1 || (seq != null && oldest <= seq)) return@background false
            val page = suspendRunCatching { api.history(conversationId, oldest, JUMP_PAGE_SIZE) }.getOrNull()
            if (page == null || page.messages.isEmpty()) return@background false
            store.saveHistory(page)
            if (isHere()) return@background true
        }
        false
    }

    /**
     * Others' new messages of a sync, once stored: the photos the rule accepts under my stored settings (the
     * defaults before the server answered: off) go to [autoSaves]. Runs inside the sync, so it never throws.
     */
    internal fun offerAutoSaves(incoming: List<MessageDto>) {
        if (stopped) return
        try {
            val settings = store.settings() ?: SettingsDto()
            // The network is read once per sync, and only when a video could be saved.
            val unmetered = settings.autoSaveVideos && incoming.any { it.kind == "video" } && runCatching(isUnmetered).getOrDefault(false)
            val photos = SavePhotos.candidates(incoming, me, settings, unmetered, store::isSaved)
            val fresh = synchronized(lock) { photos.filter { offeredAutoSaves.add(it.mediaId) } }
            fresh.forEach { autoSaveQueue.trySend(it) }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            // A store read failed (logout under way): these photos keep their « Enregistrer » command.
        }
    }

    /**
     * My choice of « Styles des autres » for one conversation (direct or group); null removes it, so my
     * general setting applies there again. Shown at once like [updateSettings], then replaced by the
     * server's answer, or restored if it fails.
     */
    suspend fun setOthersStyles(conversationId: String, show: Boolean?): Unit = background {
        val previous = store.settings()
        val current = previous ?: SettingsDto()
        if (current.othersStylesChoice(conversationId) == show) return@background
        store.replaceSettings(current.withOthersStylesChoice(conversationId, show))
        try {
            store.replaceSettings(api.updateConversationSettings(conversationId, Requests.conversationSettings(show)))
        } catch (e: Exception) {
            runCatching { store.restoreSettings(previous) }
            // A server older than the per-conversation choice has no such route.
            if (e is ApiError && (e.status == 404 || e.status == 405)) throw FeatureUnavailable.Settings
            throw e
        }
    }

    /** After each answer of `GET /settings`: this phone's old local setting is forgotten, never sent. */
    private fun forgetLegacySettings() {
        val legacy = legacySettings ?: return
        if (legacy.showOthersStyles() != null) legacy.forget()
    }

    // Profile and devices

    /** null goes back to the default bubbles. Everyone sees the change through `user.updated`. */
    suspend fun setMessageStyle(style: com.riento.bije.kit.presentation.MessageStyle?) = background {
        val change: com.riento.bije.kit.model.Change<com.riento.bije.kit.model.StyleBody> = style?.let {
            com.riento.bije.kit.model.Change.Set(com.riento.bije.kit.model.StyleBody(it.bubble.hex, it.text.hex, it.typeface.wire))
        } ?: com.riento.bije.kit.model.Change.Remove
        val user = api.updateProfile(Requests.updateProfile(style = change))
        store.saveUsers(listOf(user))
        // A server older than styles ignores the field and answers without it.
        if (style != null && user.bubbleColor == null) throw FeatureUnavailable.MessageStyle
    }

    suspend fun updateDisplayName(name: String) = background { store.saveUsers(listOf(api.updateProfile(Requests.updateProfile(displayName = name)))) }

    /** [jpeg] already prepared. */
    suspend fun setAvatar(jpeg: ByteArray) = background {
        val upload = api.uploadMedia(jpeg, com.riento.bije.kit.net.MediaPurpose.AVATAR)
        store.saveUsers(listOf(api.updateProfile(Requests.updateProfile(avatar = com.riento.bije.kit.model.Change.Set(upload.id)))))
    }

    suspend fun removeAvatar() = background {
        store.saveUsers(listOf(api.updateProfile(Requests.updateProfile(avatar = com.riento.bije.kit.model.Change.Remove))))
    }

    suspend fun devices(): List<DeviceDto> = api.devices()

    /** Revoking this very device ends the session. */
    suspend fun revoke(device: DeviceDto) {
        api.revokeDevice(device.id)
        if (device.current) onUnauthorized()
    }

    companion object {
        private const val TAG = "BijeSession"

        /** A jump to a message not in the app loads older history 100 messages at a time, 30 pages at most (#31). */
        const val JUMP_PAGE_SIZE = 100
        const val JUMP_MAX_PAGES = 30
    }
}

package com.riento.bije.kit.realtime

import com.riento.bije.kit.net.ApiClient
import com.riento.bije.kit.net.SocketEvent
import com.riento.bije.kit.store.Store
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import java.time.Duration
import java.time.Instant

/**
 * Pure rule for the offline banner: offline once network attempts have been failing for
 * [threshold] with no success in between (BijeKit `OfflineState`).
 */
class OfflineState(private val threshold: Duration = Duration.ofSeconds(5)) {
    private var failingSince: Instant? = null

    fun record(success: Boolean, at: Instant) {
        if (success) failingSince = null else if (failingSince == null) failingSince = at
    }

    fun isOffline(now: Instant): Boolean = failingSince?.let { Duration.between(it, now) >= threshold } ?: false
}

/** What the banner reads. Fed by the HTTP client hooks; [tick] re-evaluates the 5 s rule every second. */
class ConnectivityMonitor {
    private val state = OfflineState()
    private val _isOffline = MutableStateFlow(false)
    val isOffline: StateFlow<Boolean> = _isOffline

    @Synchronized
    fun report(success: Boolean, at: Instant = Instant.now()) {
        state.record(success, at)
        tick(at)
    }

    @Synchronized
    fun tick(now: Instant = Instant.now()) {
        _isOffline.value = state.isOffline(now)
    }
}

/**
 * Pure batching rule for `PUT /conversations/{id}/read`: at most one call per [interval] per
 * conversation, always carrying the highest seq seen. No clock inside.
 */
class ReadThrottle(private val interval: Duration = Duration.ofSeconds(1)) {
    sealed interface Action {
        data class Send(val seq: Long) : Action
        data class Wait(val until: Instant) : Action
        data object None : Action
    }

    private val lastSentAt = mutableMapOf<String, Instant>()
    private val sentSeq = mutableMapOf<String, Long>()
    private val pending = mutableMapOf<String, Long>()

    /** The screen showed [seq] in [conversationId]. */
    @Synchronized
    fun offer(conversationId: String, seq: Long, now: Instant): Action {
        sentSeq[conversationId]?.let { if (seq <= it) return Action.None }
        pending[conversationId]?.let {
            pending[conversationId] = maxOf(it, seq)
            return Action.None
        }
        lastSentAt[conversationId]?.let { last ->
            if (Duration.between(last, now) < interval) {
                pending[conversationId] = seq
                return Action.Wait(last.plus(interval))
            }
        }
        lastSentAt[conversationId] = now
        sentSeq[conversationId] = seq
        return Action.Send(seq)
    }

    /** The scheduled wait fired: the seq to send, if any. */
    @Synchronized
    fun due(conversationId: String, now: Instant): Long? {
        val seq = pending.remove(conversationId) ?: return null
        lastSentAt[conversationId] = now
        sentSeq[conversationId] = maxOf(sentSeq[conversationId] ?: 0, seq)
        return seq
    }

    /** The call failed: forget it so the next offer sends again. */
    @Synchronized
    fun sendFailed(conversationId: String, seq: Long) {
        if (sentSeq[conversationId] == seq) sentSeq.remove(conversationId)
    }
}

/**
 * Marks conversations read when their newest message is on screen, through [ReadThrottle]. The
 * server's answer is written to the store at once, so the unread badge drops without waiting
 * for the `read.updated` event. Every `PUT …/read` also clears my « non lu » mark on the server,
 * so the store clears it too.
 */
class ReadMarker(
    private val api: ApiClient,
    private val store: Store,
    private val me: String,
    interval: Duration = Duration.ofSeconds(1),
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) {
    private val throttle = ReadThrottle(interval)
    private val timers = mutableMapOf<String, Job>()

    @Volatile
    private var stopped = false

    fun markSeen(conversationId: String, seq: Long) {
        if (stopped) return
        val stored = runCatching { store.lastReadSeq(conversationId, me) }.getOrNull()
        if (stored != null && seq <= stored) return
        when (val action = throttle.offer(conversationId, seq, Instant.now())) {
            is ReadThrottle.Action.Send -> scope.launch { send(conversationId, action.seq) }
            is ReadThrottle.Action.Wait -> synchronized(timers) {
                timers[conversationId] = scope.launch {
                    delay(maxOf(0, Duration.between(Instant.now(), action.until).toMillis()))
                    fire(conversationId)
                }
            }
            ReadThrottle.Action.None -> Unit
        }
    }

    /** Session over: cancels the scheduled sends and ignores any later [markSeen]. */
    fun stop() {
        stopped = true
        synchronized(timers) {
            timers.values.forEach { it.cancel() }
            timers.clear()
        }
    }

    private suspend fun fire(conversationId: String) {
        if (stopped) return
        synchronized(timers) { timers.remove(conversationId) }
        val seq = throttle.due(conversationId, Instant.now()) ?: return
        send(conversationId, seq)
    }

    /**
     * `PUT …/read` now, outside the throttle and even when [seq] does not move my position: the
     * server then clears my « non lu » mark (« Lu » on the list, a conversation opened marked
     * unread). Stored like the throttled sends. Throws when the call fails.
     */
    suspend fun markRead(conversationId: String, seq: Long) {
        if (stopped) return
        val stored = api.markRead(conversationId, seq)
        store.setRead(conversationId, me, stored)
    }

    private suspend fun send(conversationId: String, seq: Long) {
        if (stopped) return
        try {
            val stored = api.markRead(conversationId, seq)
            store.setRead(conversationId, me, stored)
        } catch (_: Exception) {
            throttle.sendFailed(conversationId, seq)
        }
    }
}

/**
 * Ephemeral WebSocket state: who is typing where, who is online. Never persisted. Typing has no
 * "stop" frame, so an entry expires [TYPING_TTL] after the last frame.
 */
class RealtimeState(private val me: String) {
    companion object {
        val TYPING_TTL: Duration = Duration.ofSeconds(5)
    }

    private val _typing = MutableStateFlow<Map<String, Map<String, Instant>>>(emptyMap())
    val typing: StateFlow<Map<String, Map<String, Instant>>> = _typing
    private val _online = MutableStateFlow<Set<String>>(emptySet())
    val online: StateFlow<Set<String>> = _online

    @Synchronized
    fun handle(event: SocketEvent, now: Instant = Instant.now()) {
        when (event) {
            is SocketEvent.Typing -> if (event.userId != me) {
                val users = _typing.value[event.conversationId].orEmpty() + (event.userId to now)
                _typing.value = _typing.value + (event.conversationId to users)
            }
            is SocketEvent.Presence -> _online.value = if (event.online) _online.value + event.userId else _online.value - event.userId
            // Presence is only learned from transitions: stale after a reconnect.
            SocketEvent.Disconnected -> {
                _online.value = emptySet()
                _typing.value = emptyMap()
            }
            else -> Unit
        }
    }

    fun typingUsers(conversationId: String, now: Instant = Instant.now()): List<String> =
        _typing.value[conversationId].orEmpty().filter { Duration.between(it.value, now) < TYPING_TTL }.keys.sorted()

    /** Drops expired entries so observers refresh (called every second). */
    @Synchronized
    fun expire(now: Instant = Instant.now()) {
        val alive = _typing.value.mapValues { (_, users) -> users.filter { Duration.between(it.value, now) < TYPING_TTL } }
            .filterValues { it.isNotEmpty() }
        if (alive != _typing.value) _typing.value = alive
    }
}

/** Client side of `typing`: at most one frame every [interval] per conversation. */
class TypingThrottle(private val interval: Duration = Duration.ofSeconds(3)) {
    private val lastSent = mutableMapOf<String, Instant>()

    @Synchronized
    fun shouldSend(conversationId: String, now: Instant): Boolean {
        lastSent[conversationId]?.let { if (Duration.between(it, now) < interval) return false }
        lastSent[conversationId] = now
        return true
    }
}

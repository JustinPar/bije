package com.riento.bije.kit.net

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/**
 * `GET /ws` over OkHttp, Bearer header on the upgrade request (BijeKit `WebSocketClient`).
 * Right after the upgrade it sends a ping; the first frame back (the pong) means "connected".
 * While connected it pings every 30 s (the server drops a socket silent for 90 s and treats a
 * device silent for 40 s as offline for push). On any failure it waits [Backoff] (1 s → 60 s)
 * and reconnects, until [stop].
 *
 * Each [start] begins a new generation: only the current one may publish events or own the live
 * connection, so a loop still winding down after [stop] can neither emit stale events nor leave
 * a socket open.
 */
class WebSocketClient(
    private val url: () -> String,
    private val token: () -> String?,
    http: OkHttpClient,
    private val scope: CoroutineScope,
    private val backoff: () -> Backoff = { Backoff() },
) : SocketClient {
    companion object {
        const val PING_INTERVAL_MS = 30_000L
    }

    private val http = http.newBuilder().pingInterval(0, java.util.concurrent.TimeUnit.SECONDS).build()
    private val _events = MutableSharedFlow<SocketEvent>(extraBufferCapacity = 64)

    /** One stream for the client's whole life; survives reconnects. */
    override val events: SharedFlow<SocketEvent> = _events

    private val _isConnected = MutableStateFlow(false)
    val isConnected: StateFlow<Boolean> = _isConnected

    private val lock = Any()
    private var generation = 0
    private var loop: Job? = null
    private var connection: WebSocket? = null

    override fun start() = synchronized(lock) {
        if (loop != null) return
        generation += 1
        val mine = generation
        loop = scope.launch { run(mine) }
    }

    override fun stop() = synchronized(lock) {
        loop?.cancel()
        loop = null
        if (_isConnected.value) {
            _isConnected.value = false
            _events.tryEmit(SocketEvent.Disconnected)
        }
        generation += 1
        connection?.cancel()
        connection = null
    }

    override fun sendTyping(conversationId: String) {
        synchronized(lock) { connection }?.send(ClientFrame.typing(conversationId))
    }

    /** Publishes only if [mine] is still the current generation. */
    private fun emit(event: SocketEvent, mine: Int): Unit = synchronized(lock) {
        if (generation != mine) return
        when (event) {
            SocketEvent.Connected -> _isConnected.value = true
            SocketEvent.Disconnected -> {
                if (!_isConnected.value) return
                _isConnected.value = false
                connection = null // dead socket: sendTyping must not write into it
            }
            else -> Unit
        }
        _events.tryEmit(event)
        Unit
    }

    private suspend fun run(mine: Int) {
        val delays = backoff()
        try {
            while (scope.isActive) {
                val bearer = token() ?: return
                val closed = CompletableDeferred<Unit>()
                var connected = false
                val listener = object : WebSocketListener() {
                    override fun onMessage(webSocket: WebSocket, text: String) {
                        if (!connected) {
                            connected = true
                            delays.reset()
                            emit(SocketEvent.Connected, mine)
                        }
                        ServerFrame.decode(text)?.let { emit(it, mine) }
                    }

                    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                        webSocket.close(1000, null)
                        closed.complete(Unit)
                    }

                    override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                        closed.complete(Unit)
                    }

                    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                        closed.complete(Unit)
                    }
                }
                val request = Request.Builder().url(url()).header("Authorization", "Bearer $bearer").build()
                val socket = http.newWebSocket(request, listener)
                val adopted = synchronized(lock) {
                    if (generation == mine) {
                        connection = socket
                        true
                    } else {
                        false
                    }
                }
                if (!adopted) {
                    socket.cancel()
                    return
                }
                socket.send(ClientFrame.PING)
                val pinger = scope.launch {
                    while (isActive) {
                        delay(PING_INTERVAL_MS)
                        socket.send(ClientFrame.PING)
                    }
                }
                try {
                    closed.await()
                } finally {
                    pinger.cancel()
                    socket.cancel()
                    emit(SocketEvent.Disconnected, mine)
                }
                delay((delays.next() * 1000).toLong())
            }
        } finally {
            // Ended on its own (no token): let a later start() begin a new loop.
            synchronized(lock) {
                if (generation == mine) {
                    loop = null
                    connection = null
                }
            }
        }
    }
}

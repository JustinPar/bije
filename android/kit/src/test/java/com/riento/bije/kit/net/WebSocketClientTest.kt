package com.riento.bije.kit.net

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class WebSocketClientTest {
    private val server = MockWebServer()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val received = LinkedBlockingQueue<String>()
    private val authHeaders = CopyOnWriteArrayList<String?>()
    private var serverSocket: WebSocket? = null

    @After
    fun tearDown() {
        scope.cancel()
        server.close()
    }

    /** A server socket that answers ping with pong and lets the test push frames. */
    private fun enqueueSocket() {
        server.enqueue(
            MockResponse.Builder().webSocketUpgrade(object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    serverSocket = webSocket
                }

                override fun onMessage(webSocket: WebSocket, text: String) {
                    received += text
                    if (text.contains("ping")) webSocket.send("""{"type":"pong"}""")
                }
            }).build(),
        )
    }

    private fun client(token: String? = "tok") = WebSocketClient(
        url = { server.url("/ws").toString() },
        token = { token },
        http = OkHttpClient(),
        scope = scope,
        backoff = { Backoff(initial = 0.05, maximum = 0.05) },
    )

    @Test
    fun connectsWithBearerPingsAndRelaysFrames() = runBlocking<Unit> {
        server.start()
        enqueueSocket()
        val socket = client()
        val events = CopyOnWriteArrayList<SocketEvent>()
        val collector = scope.launch { socket.events.collect { events += it } }
        kotlinx.coroutines.delay(50)
        socket.start()
        withTimeout(5000) { socket.isConnected.first { it } }
        assertEquals("Bearer tok", server.takeRequest().headers["Authorization"])
        assertEquals("""{"type":"ping"}""", received.poll(5, TimeUnit.SECONDS))
        val poke = scope.async { socket.events.first { it == SocketEvent.Poke } }
        kotlinx.coroutines.delay(50)
        serverSocket!!.send("""{"type":"poke"}""")
        withTimeout(5000) { poke.await() }
        socket.sendTyping("g")
        assertEquals("""{"type":"typing","conversation_id":"g"}""", received.poll(5, TimeUnit.SECONDS))
        socket.stop()
        kotlinx.coroutines.delay(50)
        collector.cancel()
        assertTrue(events.contains(SocketEvent.Disconnected))
    }

    @Test
    fun reconnectsAfterTheServerCloses() = runBlocking<Unit> {
        server.start()
        enqueueSocket()
        enqueueSocket()
        val socket = client()
        val seen = scope.launch {
            val list = socket.events.take(3).toList()
            assertEquals(listOf(SocketEvent.Connected, SocketEvent.Disconnected, SocketEvent.Connected), list)
        }
        kotlinx.coroutines.delay(50)
        socket.start()
        withTimeout(5000) { while (serverSocket == null) kotlinx.coroutines.delay(10) }
        kotlinx.coroutines.delay(200)
        serverSocket!!.close(1000, "bye")
        withTimeout(5000) { seen.join() }
        socket.stop()
    }

    @Test
    fun noTokenMeansNoConnection() = runBlocking<Unit> {
        server.start()
        val socket = client(token = null)
        socket.start()
        kotlinx.coroutines.delay(200)
        assertEquals(0, server.requestCount)
        socket.stop()
    }
}

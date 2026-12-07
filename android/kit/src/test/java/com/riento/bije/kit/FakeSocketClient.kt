package com.riento.bije.kit

import com.riento.bije.kit.net.SocketClient
import com.riento.bije.kit.net.SocketEvent
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.runBlocking
import java.util.concurrent.CopyOnWriteArrayList

class FakeSocketClient : SocketClient {
    private val flow = MutableSharedFlow<SocketEvent>(extraBufferCapacity = 64)
    override val events: SharedFlow<SocketEvent> = flow
    /** Read by the test while the session writes it: copy-on-write, like `FakeApiClient`'s recordings (#105). */
    val log: MutableList<String> = CopyOnWriteArrayList()
    override fun start() { log += "start" }
    override fun stop() { log += "stop" }
    override fun sendTyping(conversationId: String) { log += "typing:$conversationId" }

    /** Waits for the session to collect before emitting, like a frame arriving later. */
    fun emit(event: SocketEvent) = runBlocking {
        waitUntil("socket collected") { flow.subscriptionCount.value > 0 }
        flow.emit(event)
    }
}

/** Polls [condition] until true or fails after [timeoutMs]. */
fun waitUntil(what: String, timeoutMs: Long = 10_000, condition: () -> Boolean) {
    val end = System.currentTimeMillis() + timeoutMs
    while (!condition()) {
        if (System.currentTimeMillis() > end) throw AssertionError("timed out waiting for: $what")
        Thread.sleep(5)
    }
}

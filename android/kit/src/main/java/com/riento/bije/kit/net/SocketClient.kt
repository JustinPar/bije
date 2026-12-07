package com.riento.bije.kit.net

import kotlinx.coroutines.flow.Flow

/** What a live session needs from the socket; [WebSocketClient] in the app, a fake in tests. */
interface SocketClient {
    /** One stream for the client's whole life; survives reconnects. */
    val events: Flow<SocketEvent>

    /** Connects (and keeps reconnecting with backoff) until [stop]. */
    fun start()

    /** Closes the socket and stops reconnecting. Called when the app goes to the background. */
    fun stop()

    fun sendTyping(conversationId: String)
}

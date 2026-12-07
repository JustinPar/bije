package com.riento.bije.kit.net

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SocketFrameTest {
    @Test
    fun serverFrames() {
        assertEquals(SocketEvent.Poke, ServerFrame.decode("""{"type":"poke"}"""))
        assertEquals(SocketEvent.Typing("g", "tom"), ServerFrame.decode("""{"type":"typing","conversation_id":"g","user_id":"tom"}"""))
        assertEquals(SocketEvent.Presence("tom", false), ServerFrame.decode("""{"type":"presence","user_id":"tom","online":false}"""))
        assertNull(ServerFrame.decode("""{"type":"pong"}"""))
        assertNull(ServerFrame.decode("""{"type":"typing"}"""))
        assertNull(ServerFrame.decode("not json"))
    }

    @Test
    fun clientFrames() {
        assertEquals("""{"type":"ping"}""", ClientFrame.PING)
        assertEquals(Json.parseToJsonElement("""{"type":"typing","conversation_id":"g"}"""), Json.parseToJsonElement(ClientFrame.typing("g")))
    }

    @Test
    fun backoffDoublesFromOneToSixtySecondsThenResets() {
        val backoff = Backoff()
        assertEquals(listOf(1.0, 2.0, 4.0, 8.0, 16.0, 32.0, 60.0, 60.0, 60.0), (0 until 9).map { backoff.next() })
        backoff.reset()
        assertEquals(1.0, backoff.next(), 0.0)
    }
}

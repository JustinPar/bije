package com.riento.bije.kit.net

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlin.math.min
import kotlin.math.pow

/**
 * What the socket tells the rest of the app. Persistent data never arrives here: `poke` only
 * means "call /sync" (API contract section 6).
 */
sealed interface SocketEvent {
    data object Connected : SocketEvent
    data object Disconnected : SocketEvent
    data object Poke : SocketEvent
    data class Typing(val conversationId: String, val userId: String) : SocketEvent
    data class Presence(val userId: String, val online: Boolean) : SocketEvent
}

/** Server → client text frames. `pong` and unknown frames map to null. */
object ServerFrame {
    fun decode(text: String): SocketEvent? {
        val o = try {
            Json.parseToJsonElement(text) as? JsonObject
        } catch (_: Exception) {
            null
        } ?: return null
        fun str(key: String) = o[key]?.jsonPrimitive?.contentOrNull
        return when (str("type")) {
            "poke" -> SocketEvent.Poke
            "typing" -> {
                val conversation = str("conversation_id") ?: return null
                val user = str("user_id") ?: return null
                SocketEvent.Typing(conversation, user)
            }
            "presence" -> {
                val user = str("user_id") ?: return null
                val online = o["online"]?.jsonPrimitive?.booleanOrNull ?: return null
                SocketEvent.Presence(user, online)
            }
            else -> null
        }
    }
}

/** Client → server text frames. */
object ClientFrame {
    const val PING = """{"type":"ping"}"""
    fun typing(conversationId: String) = """{"type":"typing","conversation_id":"$conversationId"}"""
}

/** Reconnect delays in seconds: 1, 2, 4, 8, 16, 32, 60, 60... */
class Backoff(private val initial: Double = 1.0, private val maximum: Double = 60.0) {
    private var attempt = 0

    fun next(): Double = min(maximum, initial * 2.0.pow(attempt)).also { attempt++ }

    fun reset() {
        attempt = 0
    }
}

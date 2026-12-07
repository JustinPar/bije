package com.riento.bije.kit.model

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNamingStrategy
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.time.temporal.ChronoUnit

/** The only JSON configuration used against the server: snake_case keys, unknown keys ignored. */
@OptIn(ExperimentalSerializationApi::class)
val BijeJson: Json = Json {
    namingStrategy = JsonNamingStrategy.SnakeCase
    ignoreUnknownKeys = true
    explicitNulls = false
    coerceInputValues = true
}

/**
 * RFC 3339 timestamps as the server writes them: always UTC `Z`, fractional seconds of any length
 * or absent (`2026-09-30T14:03:22.123456Z`, `2026-09-30T14:03:22Z`).
 */
object Timestamp {
    fun parse(text: String): Instant? = try {
        Instant.from(DateTimeFormatter.ISO_OFFSET_DATE_TIME.parse(text))
    } catch (_: DateTimeParseException) {
        null
    }

    fun format(instant: Instant): String = DateTimeFormatter.ISO_INSTANT.format(instant.truncatedTo(ChronoUnit.SECONDS))
}

object InstantSerializer : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("Instant", PrimitiveKind.STRING)
    override fun deserialize(decoder: Decoder): Instant {
        val text = decoder.decodeString()
        return Timestamp.parse(text) ?: throw SerializationException("bad timestamp $text")
    }

    override fun serialize(encoder: Encoder, value: Instant) = encoder.encodeString(DateTimeFormatter.ISO_INSTANT.format(value))
}

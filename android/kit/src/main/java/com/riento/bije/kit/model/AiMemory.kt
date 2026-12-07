@file:UseSerializers(InstantSerializer::class)

package com.riento.bije.kit.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import java.time.Instant

/** `GET /conversations/{id}/ai/memory`: what the AI remembers of a group, read-only. */
@Serializable
data class AiMemoryResponse(
    val enabled: Boolean,
    val updatedAt: Instant? = null,
    /** null outside a history backfill. */
    val backfill: AiMemoryBackfill? = null,
    /** One entry per member with memories, in the order members joined. */
    val people: List<AiMemoryPerson> = emptyList(),
    val topics: List<AiMemoryItem> = emptyList(),
    val dynamics: List<AiMemoryItem> = emptyList(),
)

@Serializable
data class AiMemoryBackfill(val done: Int, val total: Int)

@Serializable
data class AiMemoryPerson(val userId: String, val items: List<AiMemoryItem>)

@Serializable
data class AiMemoryItem(val id: String, val text: String, val updatedAt: Instant)

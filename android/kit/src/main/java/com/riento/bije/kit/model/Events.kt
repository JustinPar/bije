@file:UseSerializers(InstantSerializer::class)

package com.riento.bije.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import java.time.Instant

/** One row of the server event journal, decoded according to `type` (API contract section 5). */
@Serializable(with = EventDtoSerializer::class)
data class EventDto(
    val id: Long,
    val conversationId: String?,
    val payload: EventPayload,
    val createdAt: Instant,
) {
    val type: String get() = payload.typeName
}

sealed class EventPayload(val typeName: String) {
    data class MessageNew(val message: MessageDto) : EventPayload("message.new")
    data class MessageUpdated(val message: MessageDto) : EventPayload("message.updated")
    data class ReactionSet(val reaction: ReactionPayload) : EventPayload("reaction.set")
    data class ReactionUnset(val reaction: ReactionPayload) : EventPayload("reaction.unset")
    data class ReadUpdated(val read: ReadPayload) : EventPayload("read.updated")
    data class ConversationUpdated(val bundle: ConversationBundle) : EventPayload("conversation.updated")
    data class MemberAdded(val added: MemberAddedPayload) : EventPayload("member.added")
    data class MemberRemoved(val removed: MemberRemovedPayload) : EventPayload("member.removed")
    data class MemberUpdated(val updated: MemberUpdatedPayload) : EventPayload("member.updated")
    data class UserUpdated(val user: UserDto) : EventPayload("user.updated")
    data object QuickReactionsChanged : EventPayload("quick_reactions.changed")
    data object SettingsChanged : EventPayload("settings.changed")
    data class AiMemoryChanged(val conversationId: String) : EventPayload("ai_memory.changed")
    /** Private to me: my answers to a poll, also for an anonymous one (my other devices follow). */
    data class PollVoted(val voted: PollVotedPayload) : EventPayload("poll.voted")
    /** A Bijou changed (answers, edit, cancellation, invitation): the session refetches it; nothing is stored. */
    data class BijouChanged(val bijouId: String) : EventPayload("bijou.changed")
    /** Private to me: my « Qui est chaud ? » suggestions changed; the session reloads them. */
    data class BijouSuggestionChanged(val conversationId: String) : EventPayload("bijou_suggestion.changed")
    /** A group became public or private (for everyone), or my visit from another device turned the dot off (for me). */
    data object PublicGroupsChanged : EventPayload("public_groups.changed")

    /** The server's appearance changed (multi-server): read `/server/info` again. For everyone, no conversation. */
    data object ServerUpdated : EventPayload("server.updated")
    data class Unknown(val type: String) : EventPayload(type)
}

@Serializable
data class ReactionPayload(val conversationId: String, val messageId: String, val userId: String, val emoji: String)

@Serializable
data class PollVotedPayload(val messageId: String, val optionIds: List<String>)

@Serializable
data class ReadPayload(val conversationId: String, val userId: String, val seq: Long)

/** Plain form `{conversation}` (create, PATCH) or add-member bundle with members/messages/reactions. */
@Serializable
data class ConversationBundle(
    val conversation: ConversationDto,
    val members: List<MemberDto>? = null,
    val messages: List<MessageDto>? = null,
    val reactions: List<ReactionDto>? = null,
)

@Serializable
data class MemberAddedPayload(val conversationId: String, val member: MemberDto, val user: UserDto)

@Serializable
data class MemberRemovedPayload(val conversationId: String, val userId: String)

@Serializable
data class MemberUpdatedPayload(val conversationId: String, val member: MemberDto)

@Serializable
private data class MessageWrapper(val message: MessageDto)

@Serializable
private data class UserWrapper(val user: UserDto)

@Serializable
private data class AiMemoryPayload(val conversationId: String)

@Serializable
private data class BijouPayload(val bijouId: String)

@Serializable
private data class BijouSuggestionPayload(val conversationId: String)

object EventDtoSerializer : KSerializer<EventDto> {
    override val descriptor = buildClassSerialDescriptor("EventDto")

    override fun deserialize(decoder: Decoder): EventDto {
        val json = (decoder as JsonDecoder).json
        val o = decoder.decodeJsonElement().jsonObject
        val type = o.getValue("type").jsonPrimitive.content
        val payload: JsonElement = o["payload"] ?: JsonObject(emptyMap())
        fun <T> p(s: KSerializer<T>): T = json.decodeFromJsonElement(s, payload)
        val decoded = when (type) {
            "message.new" -> EventPayload.MessageNew(p(MessageWrapper.serializer()).message)
            "message.updated" -> EventPayload.MessageUpdated(p(MessageWrapper.serializer()).message)
            "reaction.set" -> EventPayload.ReactionSet(p(ReactionPayload.serializer()))
            "reaction.unset" -> EventPayload.ReactionUnset(p(ReactionPayload.serializer()))
            "read.updated" -> EventPayload.ReadUpdated(p(ReadPayload.serializer()))
            "conversation.updated" -> EventPayload.ConversationUpdated(p(ConversationBundle.serializer()))
            "member.added" -> EventPayload.MemberAdded(p(MemberAddedPayload.serializer()))
            "member.removed" -> EventPayload.MemberRemoved(p(MemberRemovedPayload.serializer()))
            "member.updated" -> EventPayload.MemberUpdated(p(MemberUpdatedPayload.serializer()))
            "user.updated" -> EventPayload.UserUpdated(p(UserWrapper.serializer()).user)
            "quick_reactions.changed" -> EventPayload.QuickReactionsChanged
            "settings.changed" -> EventPayload.SettingsChanged
            "ai_memory.changed" -> EventPayload.AiMemoryChanged(p(AiMemoryPayload.serializer()).conversationId)
            "poll.voted" -> EventPayload.PollVoted(p(PollVotedPayload.serializer()))
            "bijou.changed" -> EventPayload.BijouChanged(p(BijouPayload.serializer()).bijouId)
            "bijou_suggestion.changed" -> EventPayload.BijouSuggestionChanged(p(BijouSuggestionPayload.serializer()).conversationId)
            "public_groups.changed" -> EventPayload.PublicGroupsChanged
            "server.updated" -> EventPayload.ServerUpdated
            else -> EventPayload.Unknown(type)
        }
        val conversationId = o["conversation_id"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
        return EventDto(
            id = o.getValue("id").jsonPrimitive.long,
            conversationId = conversationId,
            payload = decoded,
            createdAt = json.decodeFromJsonElement(InstantSerializer, o.getValue("created_at")),
        )
    }

    override fun serialize(encoder: Encoder, value: EventDto) = throw UnsupportedOperationException("events are read only")
}

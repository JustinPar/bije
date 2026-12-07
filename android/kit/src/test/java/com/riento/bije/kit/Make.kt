package com.riento.bije.kit

import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.BotUser
import com.riento.bije.kit.model.ConversationDto
import com.riento.bije.kit.model.EventDto
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.MemberDto
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.Snapshot
import com.riento.bije.kit.model.UserDto
import java.io.File
import java.time.Instant

/** Small builders for DTOs (BijeKit `Make`). Ids are readable strings; the store does not care about UUID format. */
object Make {
    const val ME = "me"
    val t0: Instant = Instant.ofEpochSecond(1_790_000_000) // 2026-09-21

    fun user(id: String, name: String? = null, kind: String = "human") =
        UserDto(id = id, displayName = name ?: id.replaceFirstChar { it.uppercase() }, kind = kind)

    fun conversation(id: String, kind: String = "group", title: String? = "Groupe", lastSeq: Long = 0, createdAt: Instant = t0) =
        ConversationDto(id = id, kind = kind, title = if (kind == "group") title else null, lastSeq = lastSeq, createdAt = createdAt)

    fun member(conversationId: String, userId: String, role: String = "member", lastReadSeq: Long = 0, mutedUntil: Instant? = null) =
        MemberDto(conversationId, userId, role, t0, lastReadSeq, mutedUntil)

    fun message(
        id: String,
        conversationId: String,
        seq: Long,
        author: String = "tom",
        body: String = "hello",
        clientId: String? = null,
        replyTo: String? = null,
        createdAt: Instant? = null,
        deletedAt: Instant? = null,
        kind: String = "text",
    ) = MessageDto(
        id = id, conversationId = conversationId, seq = seq, authorId = author, kind = kind, body = body,
        replyToId = replyTo, clientId = clientId, createdAt = createdAt ?: t0.plusSeconds(seq * 60), deletedAt = deletedAt,
    )

    fun event(id: Long, payload: EventPayload, conversation: String?) =
        EventDto(id = id, conversationId = conversation, payload = payload, createdAt = t0.plusSeconds(id))

    /** A snapshot with me, tom, the bot and one group "g" holding [messages]. */
    fun snapshot(messages: List<MessageDto> = emptyList(), lastSeq: Long? = null, myLastRead: Long = 0) = Snapshot(
        users = listOf(user(ME, "Moi"), user("tom", "Tom"), user(BotUser.ID, "ia", kind = "bot")),
        conversations = listOf(conversation("g", lastSeq = lastSeq ?: (messages.maxOfOrNull { it.seq } ?: 0))),
        members = listOf(member("g", ME, role = "admin", lastReadSeq = myLastRead), member("g", "tom")),
        messages = messages,
    )
}

object Fixture {
    val dir = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
    fun text(name: String) = File(dir, "$name.json").readText()
    inline fun <reified T> decode(name: String): T = BijeJson.decodeFromString(text(name))
}

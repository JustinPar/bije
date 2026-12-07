package com.riento.bije.kit.store

import android.content.ContentValues
import android.database.Cursor
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.BijouCardDto
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.ConversationDto
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.LinkPreviewDto
import com.riento.bije.kit.model.MemberDto
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.PollDto
import com.riento.bije.kit.model.ReactionDto
import com.riento.bije.kit.model.TranslationDto
import com.riento.bije.kit.model.UserDto
import com.riento.bije.kit.model.Visibility
import com.riento.bije.kit.model.VideoDto
import com.riento.bije.kit.model.VoiceDto
import com.riento.bije.kit.presentation.ConversationKind
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import java.time.Instant

/** Rows of the local tables (BijeKit `Records.swift`). Dates are stored as epoch milliseconds. */

private fun Instant.ms() = toEpochMilli()
private fun Long.instant(): Instant = Instant.ofEpochMilli(this)
private val emojiList = ListSerializer(String.serializer())

/**
 * A card keeps an explicit `"my_status": null` (no answer) apart from a missing key (unknown: an event), so it is
 * stored with its nulls written out.
 */
private val cardJson = kotlinx.serialization.json.Json(BijeJson) { explicitNulls = true }

internal fun encodeCard(card: BijouCardDto): String = cardJson.encodeToString(BijouCardDto.serializer(), card)

internal fun decodeCard(text: String): BijouCardDto? = runCatching { cardJson.decodeFromString(BijouCardDto.serializer(), text) }.getOrNull()

data class UserRecord(
    val id: String,
    val displayName: String,
    val avatarMediaId: String?,
    val kind: String,
    val bubbleColor: String? = null,
    val textColor: String? = null,
    val font: String? = null,
    /** A deleted account (« Compte supprimé »): kept for its past messages, never offered in a picker. */
    val deleted: Boolean = false,
) {
    val isBot get() = kind == "bot"

    /** The server's own account « bije_app » (#213): signs its messages, never a member, never offered. */
    val isSystem get() = kind == "system"

    fun values() = ContentValues().apply {
        put("id", id); put("displayName", displayName); put("avatarMediaId", avatarMediaId); put("kind", kind)
        put("bubbleColor", bubbleColor); put("textColor", textColor); put("font", font); put("deleted", if (deleted) 1 else 0)
    }

    companion object {
        fun of(dto: UserDto) =
            UserRecord(dto.id, dto.displayName, dto.avatarMediaId, dto.kind, dto.bubbleColor, dto.textColor, dto.font, dto.deleted)
        fun from(c: Cursor) = UserRecord(
            c.str("id"), c.str("displayName"), c.strOrNull("avatarMediaId"), c.str("kind"),
            c.strOrNull("bubbleColor"), c.strOrNull("textColor"), c.strOrNull("font"), c.long("deleted") != 0L,
        )
    }
}

data class ConversationRecord(
    val id: String,
    val kind: String,
    val title: String?,
    val avatarMediaId: String?,
    val lastSeq: Long,
    val createdAt: Instant,
    /** The quick reactions a group admin set for everyone, null when none. */
    val quickReactions: List<String>? = null,
    val kingUserId: String? = null,
    val description: String? = null,
    val aiInstructions: String? = null,
    /** null: no owner (direct conversation, no human left) or a server older than owners. */
    val ownerUserId: String? = null,
    /** "admin" | "member"; null hides the setting (direct conversation, older server). */
    val newMemberRole: String? = null,
    /** [Visibility.PUBLIC] for a group anyone can find and join (#15). */
    val visibility: String = Visibility.PRIVATE,
    /** The AI memory switch; null from an older server. */
    val aiMemoryEnabled: Boolean? = null,
    /** External AI agents blocked (effective state); null from an older server. */
    val agentsBlocked: Boolean? = null,
    /** The Bijou whose discussion this is (its name, photo and description come from the Bijou). */
    val bijouId: String? = null,
    /** The group's emoji, drawn instead of a photo (the server keeps only one of the two). */
    val avatarEmoji: String? = null,
) {
    val isGroup get() = kind == "group"

    /** Direct message, private group or public group: the icon before the name in the list. */
    val conversationKind get() = ConversationKind.of(kind, visibility, bijouId)

    /** The emoji drawn in place of a photo: a group's only (a direct conversation shows the other person's avatar). */
    val groupEmoji: String? get() = if (isGroup) avatarEmoji else null

    fun values() = ContentValues().apply {
        put("id", id); put("kind", kind); put("title", title); put("avatarMediaId", avatarMediaId)
        put("lastSeq", lastSeq); put("createdAt", createdAt.ms())
        put("quickReactions", quickReactions?.let { BijeJson.encodeToString(emojiList, it) }); put("kingUserId", kingUserId)
        put("description", description); put("aiInstructions", aiInstructions)
        put("ownerUserId", ownerUserId); put("newMemberRole", newMemberRole); put("visibility", visibility)
        put("aiMemoryEnabled", aiMemoryEnabled?.let { if (it) 1 else 0 })
        put("agentsBlocked", agentsBlocked?.let { if (it) 1 else 0 })
        put("bijouId", bijouId); put("avatarEmoji", avatarEmoji)
    }

    companion object {
        fun of(dto: ConversationDto) =
            ConversationRecord(
                dto.id, dto.kind, dto.title, dto.avatarMediaId, dto.lastSeq, dto.createdAt, dto.quickReactions, dto.kingUserId,
                dto.description, dto.aiInstructions, dto.ownerUserId, dto.newMemberRole, dto.visibility,
                dto.aiMemoryEnabled, dto.agentsBlocked, dto.bijouId, dto.avatarEmoji,
            )

        fun from(c: Cursor) = ConversationRecord(
            c.str("id"), c.str("kind"), c.strOrNull("title"), c.strOrNull("avatarMediaId"), c.long("lastSeq"),
            c.long("createdAt").instant(),
            c.strOrNull("quickReactions")?.let { runCatching { BijeJson.decodeFromString(emojiList, it) }.getOrNull() },
            c.strOrNull("kingUserId"), c.strOrNull("description"), c.strOrNull("aiInstructions"),
            c.strOrNull("ownerUserId"), c.strOrNull("newMemberRole"), c.str("visibility"),
            c.longOrNull("aiMemoryEnabled")?.let { it != 0L },
            c.longOrNull("agentsBlocked")?.let { it != 0L },
            c.strOrNull("bijouId"), c.strOrNull("avatarEmoji"),
        )
    }
}

data class MemberRecord(
    val conversationId: String,
    val userId: String,
    val role: String,
    val joinedAt: Instant,
    val lastReadSeq: Long,
    val mutedUntil: Instant?,
    /** « Marquer comme non lu »: shown unread until the next `PUT …/read`. */
    val markedUnread: Boolean = false,
    /** My own refusal of external AI agents in a direct conversation. */
    val agentsBlocked: Boolean = false,
    /** My nickname and title in this group (#261), shown through [com.riento.bije.kit.presentation.memberName]. */
    val nickname: String? = null,
    val title: String? = null,
) {
    val isAdmin get() = role == "admin"

    fun values() = ContentValues().apply {
        put("conversationId", conversationId); put("userId", userId); put("role", role); put("joinedAt", joinedAt.ms())
        put("lastReadSeq", lastReadSeq); put("mutedUntil", mutedUntil?.ms()); put("markedUnread", if (markedUnread) 1 else 0)
        put("agentsBlocked", if (agentsBlocked) 1 else 0)
        put("nickname", nickname); put("title", title)
    }

    companion object {
        fun of(dto: MemberDto) =
            MemberRecord(dto.conversationId, dto.userId, dto.role, dto.joinedAt, dto.lastReadSeq, dto.mutedUntil, dto.markedUnread, dto.agentsBlocked, dto.nickname, dto.title)
        fun from(c: Cursor) = MemberRecord(
            c.str("conversationId"), c.str("userId"), c.str("role"), c.long("joinedAt").instant(), c.long("lastReadSeq"),
            c.longOrNull("mutedUntil")?.instant(), c.long("markedUnread") != 0L, c.long("agentsBlocked") != 0L,
            c.strOrNull("nickname"), c.strOrNull("title"),
        )
    }
}

enum class DeliveryStatus(val wire: String) {
    SENT("sent"), PENDING("pending"), FAILED("failed");

    companion object {
        fun of(wire: String) = entries.firstOrNull { it.wire == wire } ?: SENT
    }
}

data class MessageRecord(
    val id: String,
    val conversationId: String,
    val seq: Long?,
    val authorId: String,
    val kind: String,
    val body: String,
    val mediaId: String?,
    val replyToId: String?,
    val clientId: String?,
    val createdAt: Instant,
    val editedAt: Instant?,
    val deletedAt: Instant?,
    val status: DeliveryStatus,
    val localOrder: Long,
    /** Voice messages only (#14), stored as JSON. */
    val voice: VoiceDto? = null,
    val linkPreview: LinkPreviewDto? = null,
    /** File messages only, stored as JSON. */
    val file: FileDto? = null,
    /** Image messages (#13), stored as JSON. */
    val image: ImageDto? = null,
    /** Sent by the author's AI agent: « via l'IA de … » under the bubble. */
    val viaAgent: Boolean = false,
    /** Poll messages, stored as JSON with my answers ([PollDto.myVotes]), which shared events leave out. */
    val poll: PollDto? = null,
    /** `bijou` messages: the card, stored as JSON with my answer, which shared events leave out. */
    val bijou: BijouCardDto? = null,
    /** `/rappel` (#267): « ⏰ Reviendra le … » under the bubble until the reminder fired. */
    val remindAt: Instant? = null,
    /** `/traduire`: its mark and original under the bubble, stored as JSON; null again after an edit. */
    val translation: TranslationDto? = null,
    /** Video messages (2026-11-12), stored as JSON. */
    val video: VideoDto? = null,
) {
    val isDeleted get() = deletedAt != null

    /**
     * Stable identity on screen: does not change when a pending row becomes the server row.
     * Scoped to the author, like the server's `UNIQUE (author_id, client_id)`: several AI personas
     * answering one message may share a `client_id`, and duplicate keys crash a LazyColumn.
     */
    val stableId get() = clientId?.let { "$authorId:$it" } ?: id

    fun values() = ContentValues().apply {
        put("id", id); put("conversationId", conversationId); put("seq", seq); put("authorId", authorId); put("kind", kind)
        put("body", body); put("mediaId", mediaId); put("replyToId", replyToId); put("clientId", clientId)
        put("createdAt", createdAt.ms()); put("editedAt", editedAt?.ms()); put("deletedAt", deletedAt?.ms())
        put("status", status.wire); put("localOrder", localOrder)
        put("voice", voice?.let { BijeJson.encodeToString(VoiceDto.serializer(), it) })
        put("linkPreview", linkPreview?.let { BijeJson.encodeToString(LinkPreviewDto.serializer(), it) })
        put("file", file?.let { BijeJson.encodeToString(FileDto.serializer(), it) })
        put("image", image?.let { BijeJson.encodeToString(ImageDto.serializer(), it) })
        put("viaAgent", if (viaAgent) 1 else 0)
        put("poll", poll?.let { BijeJson.encodeToString(PollDto.serializer(), it) })
        put("bijou", bijou?.let(::encodeCard))
        put("remindAt", remindAt?.ms())
        put("translation", translation?.let { BijeJson.encodeToString(TranslationDto.serializer(), it) })
        put("video", video?.let { BijeJson.encodeToString(VideoDto.serializer(), it) })
    }

    companion object {
        fun localId(clientId: String) = "local:$clientId"

        fun of(dto: MessageDto, localOrder: Long = 0) = MessageRecord(
            dto.id, dto.conversationId, dto.seq, dto.authorId, dto.kind, dto.body, dto.mediaId, dto.replyToId, dto.clientId,
            dto.createdAt, dto.editedAt, dto.deletedAt, DeliveryStatus.SENT, localOrder, dto.voice, dto.linkPreview, dto.file, dto.image,
            dto.viaAgent,
            dto.poll,
            dto.bijou,
            dto.remindAt,
            dto.translation,
            dto.video,
        )

        fun pending(
            clientId: String, conversationId: String, authorId: String, kind: String, body: String, replyToId: String?,
            createdAt: Instant, localOrder: Long, voice: VoiceDto? = null, file: FileDto? = null,
            image: ImageDto? = null, video: VideoDto? = null,
        ) = MessageRecord(
            localId(clientId), conversationId, null, authorId, kind, body, null, replyToId, clientId, createdAt, null, null,
            DeliveryStatus.PENDING, localOrder, voice, file = file, image = image, video = video,
        )

        fun from(c: Cursor) = MessageRecord(
            c.str("id"), c.str("conversationId"), c.longOrNull("seq"), c.str("authorId"), c.str("kind"), c.str("body"),
            c.strOrNull("mediaId"), c.strOrNull("replyToId"), c.strOrNull("clientId"), c.long("createdAt").instant(),
            c.longOrNull("editedAt")?.instant(), c.longOrNull("deletedAt")?.instant(), DeliveryStatus.of(c.str("status")),
            c.long("localOrder"),
            c.strOrNull("voice")?.let { runCatching { BijeJson.decodeFromString(VoiceDto.serializer(), it) }.getOrNull() },
            c.strOrNull("linkPreview")?.let { runCatching { BijeJson.decodeFromString(LinkPreviewDto.serializer(), it) }.getOrNull() },
            c.strOrNull("file")?.let { runCatching { BijeJson.decodeFromString(FileDto.serializer(), it) }.getOrNull() },
            c.strOrNull("image")?.let { runCatching { BijeJson.decodeFromString(ImageDto.serializer(), it) }.getOrNull() },
            c.long("viaAgent") != 0L,
            c.strOrNull("poll")?.let { runCatching { BijeJson.decodeFromString(PollDto.serializer(), it) }.getOrNull() },
            c.strOrNull("bijou")?.let(::decodeCard),
            c.longOrNull("remindAt")?.instant(),
            c.strOrNull("translation")?.let { runCatching { BijeJson.decodeFromString(TranslationDto.serializer(), it) }.getOrNull() },
            c.strOrNull("video")?.let { runCatching { BijeJson.decodeFromString(VideoDto.serializer(), it) }.getOrNull() },
        )
    }
}

data class ReactionRecord(val messageId: String, val userId: String, val emoji: String, val createdAt: Instant) {
    fun values() = ContentValues().apply {
        put("messageId", messageId); put("userId", userId); put("emoji", emoji); put("createdAt", createdAt.ms())
    }

    companion object {
        fun of(dto: ReactionDto) = ReactionRecord(dto.messageId, dto.userId, dto.emoji, dto.createdAt)
        fun from(c: Cursor) = ReactionRecord(c.str("messageId"), c.str("userId"), c.str("emoji"), c.long("createdAt").instant())
    }
}

data class OutboxRecord(
    val clientId: String,
    val conversationId: String,
    val kind: String,
    val body: String?,
    val replyToId: String?,
    val imageData: ByteArray?,
    val mediaId: String?,
    val localOrder: Long,
    /** A file's name and type, sent with its bytes; stored as JSON. */
    val file: FileDto? = null,
    /** A GIF chosen in the picker (#13): uploaded by its Klipy id (`purpose=gif`), never from bytes. */
    val gifId: String? = null,
    /**
     * A video (2026-11-12): the compressed MP4 copied in the app's storage, uploaded from there (too big for a BLOB);
     * `imageData` then holds its poster, if any.
     */
    val videoPath: String? = null,
) {
    /** Photos, voice messages, files and videos upload their bytes (`imageData`, or the video's file) before the send. */
    val hasUpload get() = kind == "image" || kind == "voice" || kind == "file" || kind == "video"

    fun values() = ContentValues().apply {
        put("clientId", clientId); put("conversationId", conversationId); put("kind", kind); put("body", body)
        put("replyToId", replyToId); put("imageData", imageData); put("mediaId", mediaId); put("localOrder", localOrder)
        put("file", file?.let { BijeJson.encodeToString(FileDto.serializer(), it) })
        put("gifId", gifId)
        put("videoPath", videoPath)
    }

    override fun equals(other: Any?) = other is OutboxRecord && other.clientId == clientId && other.mediaId == mediaId &&
        other.localOrder == localOrder && other.imageData.contentEquals(imageData)

    override fun hashCode() = clientId.hashCode()

    companion object {
        /** Without the JPEG: `Store` reads it apart, in slices. */
        fun from(c: Cursor) = OutboxRecord(
            c.str("clientId"), c.str("conversationId"), c.str("kind"), c.strOrNull("body"), c.strOrNull("replyToId"),
            null, c.strOrNull("mediaId"), c.long("localOrder"),
            c.strOrNull("file")?.let { runCatching { BijeJson.decodeFromString(FileDto.serializer(), it) }.getOrNull() },
            c.strOrNull("gifId"),
            c.strOrNull("videoPath"),
        )
    }
}

/** A cached Bijou (table `bijoux`): its DTO as JSON. */
internal object BijouRows {
    fun values(dto: BijouDto) = ContentValues().apply {
        put("id", dto.id); put("json", BijeJson.encodeToString(BijouDto.serializer(), dto)); put("startsAt", dto.startsAt.ms())
    }

    fun from(c: Cursor): BijouDto? = runCatching { BijeJson.decodeFromString(BijouDto.serializer(), c.str("json")) }.getOrNull()
}

enum class MetaKey(val key: String) {
    CURSOR("cursor"),
    ME_USER_ID("meUserId"),
    DEVICE_ID("deviceId"),
    SERVER_URL("serverURL"),
    /** `QuickReactionsResponse` as JSON: my own lists, mirrored from `GET /quick-reactions`. */
    QUICK_REACTION_PREFS("quickReactionPrefs"),
    /** "1" once `GET /quick-reactions` answered; absent before, and after a 404 (older server). */
    QUICK_REACTIONS_SUPPORTED("quickReactionsSupported"),
    /** `SettingsDto` as JSON, mirrored from `GET /settings`; absent before it answered, and after a 404 (older server). */
    SETTINGS("settings"),
    /** The FCM token last accepted by `POST /devices/push-token`: a start in the background posts only a different one (#309). */
    PUSH_TOKEN_POSTED("pushTokenPosted"),
}

/** A Bijou 📅 put in this phone's calendar (#255): its event, and the fingerprint of the fields last written. */
data class CalendarLink(val bijouId: String, val eventId: Long, val fingerprint: String) {
    companion object {
        internal fun from(c: Cursor) = CalendarLink(
            c.getString(c.getColumnIndexOrThrow("bijou_id")), c.getLong(c.getColumnIndexOrThrow("event_id")),
            c.getString(c.getColumnIndexOrThrow("fingerprint")),
        )
    }
}

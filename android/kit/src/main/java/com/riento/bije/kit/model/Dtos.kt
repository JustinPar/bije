@file:UseSerializers(InstantSerializer::class)

package com.riento.bije.kit.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import java.time.Instant

/**
 * Wire shapes, field for field from docs/superpowers/research/2026-09-30-server-api.md section 3
 * (BijeKit `DTOs.swift`). Ids are lowercase UUID strings, kept as `String`.
 */
object BotUser {
    const val ID = "00000000-0000-4000-8000-000000000001"
    const val DISPLAY_NAME = "ia"
}

/** The server's system account (#213); clients recognise it by `kind == "system"`, not by id. */
object SystemUser {
    const val ID = "00000000-0000-4000-8000-000000000100"
}

@Serializable
data class UserDto(
    val id: String,
    val displayName: String,
    val avatarMediaId: String? = null,
    val kind: String = "human",
    /** Message style, all three null for the default bubbles. */
    val bubbleColor: String? = null,
    val textColor: String? = null,
    val font: String? = null,
    /** The account was deleted: still the author of its past messages, never offered in a picker. Absent before 2026-10-12. */
    val deleted: Boolean = false,
    /** Only in my own user (`MeDto`: login, register, `GET /users/me`): I administer this server (multi-server). */
    val serverAdmin: Boolean = false,
)

@Serializable
data class ConversationDto(
    val id: String,
    val kind: String,
    val title: String? = null,
    val avatarMediaId: String? = null,
    /** The group's emoji, drawn instead of a photo; null without one, for a direct conversation and from older servers. */
    val avatarEmoji: String? = null,
    val lastSeq: Long,
    val createdAt: Instant,
    /** The group admin's quick reactions; null: none. */
    val quickReactions: List<String>? = null,
    val kingUserId: String? = null,
    /** What the group is about (admins set it); null when empty or from older servers. */
    val description: String? = null,
    /** Instructions @ia follows in this group; null when empty or from older servers. */
    val aiInstructions: String? = null,
    /** The group's owner (always an admin); null for a direct conversation, a group without humans, or older servers. */
    val ownerUserId: String? = null,
    /** "admin" | "member": the role of humans added from now on; null for a direct conversation or older servers. */
    val newMemberRole: String? = null,
    /** [Visibility.PUBLIC] for a group anyone can find and join (#15); absent from older servers: private. */
    val visibility: String = Visibility.PRIVATE,
    /** The group's AI memory is on; null from servers older than the feature (the memory section stays hidden). */
    val aiMemoryEnabled: Boolean? = null,
    /** External AI agents (MCP) cannot see it: the group's flag, or either member's refusal in a direct conversation.
     *  null from servers older than the feature (the switch stays hidden). */
    val agentsBlocked: Boolean? = null,
    /** The Bijou whose discussion this is; null for any other conversation and from servers older than the Bijoux. */
    val bijouId: String? = null,
)

/** `visibility` of a conversation (#15): only a group can be public, a direct conversation is always private. */
object Visibility {
    const val PRIVATE = "private"
    const val PUBLIC = "public"
}

/** One group of `GET /conversations/public` (#15): what someone outside sees before joining it. */
@Serializable
data class PublicConversationDto(
    val id: String,
    val title: String,
    val avatarMediaId: String? = null,
    /** The group's emoji when it has no photo; null from an older server. */
    val avatarEmoji: String? = null,
    val description: String? = null,
    /** Human members only (the AI personas are not counted): 0 once every human left. */
    val memberCount: Int = 0,
    val isMember: Boolean = false,
    /** Became public since my last visit of the list and I am not in it (« Nouveau », the dot); false from an older server. */
    val isNew: Boolean = false,
    /** The last visible message (no `system` line, no deleted one), whatever its age; null without any. */
    val lastMessageAt: Instant? = null,
    /** Visible messages of the last 8 weeks, per 30 days; null from an older server: no activity shown at all. */
    val messagesPerMonth: Int? = null,
    /** Visible messages of each of the last 8 weeks, oldest first (the bars). */
    val activity: List<Int> = emptyList(),
)

/**
 * `GET /conversations/public`: every public group of the server, the new ones first, then by name, and when the
 * server read them (`listed_at`, kept as sent and given back to `PUT /conversations/public/seen`; null from an
 * older server).
 */
@Serializable
data class PublicConversationsResponse(val conversations: List<PublicConversationDto>, val listedAt: String? = null)

@Serializable
data class MemberDto(
    val conversationId: String,
    val userId: String,
    val role: String = "member",
    val joinedAt: Instant,
    val lastReadSeq: Long = 0,
    val mutedUntil: Instant? = null,
    /** « Marquer comme non lu » (`PUT …/unread`), cleared by the next `PUT …/read`; absent before 2026-10-14. */
    val markedUnread: Boolean = false,
    /** This member refuses external AI agents in this direct conversation; always false in a group. Absent before 2026-10-20. */
    val agentsBlocked: Boolean = false,
    /** What this member calls themselves in this group, and their title (#261); null from older servers. */
    val nickname: String? = null,
    val title: String? = null,
)

/** A voice message's length and transcript (#14); null on other kinds and from older servers. */
@Serializable
data class VoiceDto(
    val durationMs: Long,
    /** "pending" | "done" | "failed" */
    val status: String = "pending",
    /** null until done; "" when no speech was detected. */
    val transcript: String? = null,
    /** Only past a minute, when the AI could make one. */
    val summary: String? = null,
    /** The server deleted the audio (retention): « Audio expiré ». */
    val audioExpired: Boolean = false,
)

/** A file message's name, size in bytes and type; null on other kinds, for a deleted file and from older servers. */
@Serializable
data class FileDto(val name: String, val size: Long, val mime: String = "application/octet-stream")

/** The picture of an `image` message (#13): stored type, size in pixels, and whether it moves (a GIF or a WebP
 * kept as is). Null on other kinds, once deleted, and from older servers (a still photo then). */
@Serializable
data class ImageDto(val mime: String = "image/jpeg", val width: Int = 0, val height: Int = 0, val animated: Boolean = false)

/**
 * A `video` message's film (spec 2026-11-12): length, size as shown (0 when unknown), bytes, type, and whether a
 * poster is served by `GET /media/{id}/thumb`. Null on other kinds, once deleted, and from older servers.
 */
@Serializable
data class VideoDto(
    val durationMs: Long = 0,
    val width: Int = 0,
    val height: Int = 0,
    val size: Long = 0,
    val mime: String = "video/mp4",
    val poster: Boolean = false,
)

/** One result of `GET /gifs/trending` or `/gifs/search` (#13): Klipy's id, its title, the preview's size. */
@Serializable
data class GifItem(val id: String, val title: String = "", val width: Int = 0, val height: Int = 0)

/** A page of GIF results; `hasNext` asks for `page + 1`. */
@Serializable
data class GifPage(val items: List<GifItem> = emptyList(), val hasNext: Boolean = false)

@Serializable
data class MessageDto(
    val id: String,
    val conversationId: String,
    val seq: Long,
    val authorId: String,
    val kind: String = "text",
    /** "" when empty or deleted, never null. */
    val body: String = "",
    val mediaId: String? = null,
    val replyToId: String? = null,
    val clientId: String? = null,
    val createdAt: Instant,
    val editedAt: Instant? = null,
    val deletedAt: Instant? = null,
    /** Voice messages only (#14). */
    val voice: VoiceDto? = null,
    /** Card for the first link of the body, attached later by `message.updated`; null when none. */
    val linkPreview: LinkPreviewDto? = null,
    /** File messages only; the body is then the caption. */
    val file: FileDto? = null,
    /** Image messages (#13): type, size and `animated`; null from older servers. */
    val image: ImageDto? = null,
    /** Video messages (2026-11-12); the body is then the caption. Null otherwise and from older servers. */
    val video: VideoDto? = null,
    /** Sent by the author's AI agent (MCP): « via l'IA de … » under the bubble. False from older servers. */
    val viaAgent: Boolean = false,
    /** Poll messages: question, answers, totals; null for other kinds, once deleted, and from older servers. */
    val poll: PollDto? = null,
    /** `bijou` messages: the card; null for other kinds and from older servers (the fallback body is shown). */
    val bijou: BijouCardDto? = null,
    /** `/rappel` (#267): when the message comes back; null once it did, and from older servers. */
    val remindAt: Instant? = null,
    /** `/traduire` (2026-11-04): the mark under the bubble, and the original; null otherwise, after an edit, and from older servers. */
    val translation: TranslationDto? = null,
)

/**
 * A translated message (`/traduire`, docs/superpowers/specs/2026-11-04-translate-command-design.md). [kind]: `own`
 * (the author's text, [original] kept) or `quoted` (a reader's translation of the quoted message, no [original]).
 * [label] comes from the server (« 🌐 Traduit du français »): the app shows it as is.
 */
@Serializable
data class TranslationDto(
    val kind: String,
    val from: String? = null,
    val to: String,
    val label: String,
    val original: String? = null,
) {
    companion object {
        const val OWN = "own"
        const val QUOTED = "quoted"
    }
}

/**
 * `POST /messages/{id}/translation` (2026-11-07, « Traduction privée »): the message translated for me alone, nothing
 * posted. [label] comes from the server (« 🌐 Traduit de l'anglais »); [from] is null for a language off the list.
 * Kept on this device only (`private_translations`).
 */
@Serializable
data class PrivateTranslationDto(
    val messageId: String,
    val to: String,
    val from: String? = null,
    val label: String,
    val text: String,
)

/** A language « Traduire en… » offers (`GET /translation/languages`): its code and French name. */
@Serializable
data class TranslationLanguage(val code: String, val name: String)

/**
 * A poll (docs/superpowers/specs/2026-10-17-polls-design.md). [myVotes]: my answers, only in answers made for me
 * (send, history, snapshot, vote); null in shared events, where the stored value is kept.
 */
@Serializable
data class PollDto(
    val question: String,
    val multiple: Boolean = false,
    val anonymous: Boolean = false,
    val allowAdd: Boolean = false,
    val closesAt: Instant? = null,
    val closedAt: Instant? = null,
    /** People who voted, not votes. */
    val voterCount: Int = 0,
    val options: List<PollOptionDto> = emptyList(),
    val myVotes: List<String>? = null,
)

@Serializable
data class PollOptionDto(
    val id: String,
    val text: String,
    val votes: Int = 0,
    /** Null in an anonymous poll. */
    val voters: List<String>? = emptyList(),
    val addedBy: String? = null,
)

/** OpenGraph card the server built for a link; image served by `/media/{imageMediaId}`. */
@Serializable
data class LinkPreviewDto(
    val url: String,
    val siteName: String? = null,
    val title: String? = null,
    val description: String? = null,
    val imageMediaId: String? = null,
    val imageWidth: Int? = null,
    val imageHeight: Int? = null,
)

private val WEB_URL = Regex("^https?://", RegexOption.IGNORE_CASE)

/** The page to open, only for an `http://` or `https://` URL (any case): never `javascript:` or another scheme. Without it, no card. */
val LinkPreviewDto.webUrl: String? get() = url.takeIf { WEB_URL.containsMatchIn(it) }

@Serializable
data class ReactionDto(val messageId: String, val userId: String, val emoji: String, val createdAt: Instant)

@Serializable
data class SessionResponse(val token: String, val user: UserDto, val deviceId: String)

@Serializable
data class DeviceDto(
    val id: String,
    val name: String? = null,
    val hasPush: Boolean = false,
    val createdAt: Instant,
    val lastSeenAt: Instant,
    val current: Boolean = false,
)

@Serializable
data class DevicesResponse(val devices: List<DeviceDto>)

@Serializable
data class UsersResponse(val users: List<UserDto>)

@Serializable
data class UploadResponse(
    val id: String, val width: Int, val height: Int, val size: Int, val mime: String = "image/jpeg",
    val durationMs: Long? = null,
    /** The cleaned name of a file (`purpose=file`); null for a photo or a voice message. */
    val fileName: String? = null,
)

@Serializable
data class SummaryResponse(val summary: String, val fromSeq: Long, val toSeq: Long, val model: String, val unreadCount: Long)

@Serializable
data class ReadResponse(val seq: Long)

@Serializable
data class ConversationWithMembers(
    val conversation: ConversationDto,
    val members: List<MemberDto>,
    /** Creating a group (#3): the people not added because they blocked me; empty otherwise and from an older server. */
    val skippedMemberIds: List<String> = emptyList(),
)

@Serializable
data class Snapshot(
    val users: List<UserDto> = emptyList(),
    val conversations: List<ConversationDto> = emptyList(),
    val members: List<MemberDto> = emptyList(),
    val messages: List<MessageDto> = emptyList(),
    val reactions: List<ReactionDto> = emptyList(),
)

@Serializable
data class SyncResponse(
    val events: List<EventDto> = emptyList(),
    val snapshot: Snapshot? = null,
    val cursor: Long,
    val hasMore: Boolean = false,
)

/** `GET /conversations/{id}/messages?before=`: older history, by ascending seq. */
@Serializable
data class MessagesPage(val messages: List<MessageDto>, val reactions: List<ReactionDto> = emptyList())

/** `{"error":{"code":"...","message":"..."}}` */
@Serializable
data class ErrorEnvelope(val error: Body) {
    @Serializable
    data class Body(val code: String, val message: String = "")
}

@Serializable
data class ConversationQuickReactionsDto(val conversationId: String, val emojis: List<String>)

/** `GET /quick-reactions`: my general list (null: none) and one per conversation I customised. */
@Serializable
data class QuickReactionsResponse(
    val global: List<String>? = null,
    val conversations: List<ConversationQuickReactionsDto> = emptyList(),
)

/** My own choice for one conversation, which wins over the general one there. */
@Serializable
data class ConversationSettingsDto(val conversationId: String, val showOthersStyles: Boolean)

/**
 * `GET /settings` and the answer of `PATCH /settings` (and `PATCH /conversations/{id}/settings`): my
 * settings, the same on all my devices. The defaults here are the server's (and apply until it
 * answered, or on a server older than settings).
 */
@Serializable
data class SettingsDto(
    /** « Afficher les styles des autres », my general choice: off (the default since 2026-10-20), others' bubbles keep the default style. */
    val showOthersStyles: Boolean = false,
    /**
     * My choices per conversation. null from a server older than 2026-10-20, which leaves the key out
     * (kept null in the store, so the screens can hide the choice).
     */
    val conversations: List<ConversationSettingsDto>? = null,
    /** « Enregistrer les photos reçues »: my phones save the photos others send me as they arrive. Off before 2026-10-20. */
    val autoSavePhotos: Boolean = false,
    /** My own choice for some conversations, over [autoSavePhotos], by `conversation_id`; empty before 2026-10-20. */
    val autoSavePhotosOverrides: List<AutoSaveOverride> = emptyList(),
    /**
     * « Enregistrer aussi les vidéos (en Wi-Fi) » (#358): others' videos too, where photos are saved, on an unmetered
     * network only. Off by default, and from a server older than 2026-11-12 (which leaves it out).
     */
    val autoSaveVideos: Boolean = false,
    /**
     * I accepted the terms of use (#3); false: the app asks once (`PUT /users/me/terms`). True from a server older than
     * them, which leaves it out: nothing to accept there.
     */
    val termsAccepted: Boolean = true,
    /** The people I blocked (#3), private to me; null from an older server (no blocks there). */
    val blockedUserIds: List<String>? = null,
) {
    /** The people I blocked (#3); empty from an older server. */
    val blocked: Set<String> get() = blockedUserIds.orEmpty().toSet()

    /** Whether the server knows blocks and reports (#3): false for one that leaves `blocked_user_ids` out. */
    val supportsBlocks: Boolean get() = blockedUserIds != null

    /** Whether the server knows a choice per conversation: false for one older than 2026-10-20. */
    val supportsConversationChoices: Boolean get() = conversations != null

    /** My own choice for [conversationId]; null: none, the general one applies. */
    fun othersStylesChoice(conversationId: String): Boolean? =
        conversations?.firstOrNull { it.conversationId == conversationId }?.showOthersStyles

    /** Whether others' bubbles show their style in [conversationId]: my choice there, else my general one. */
    fun showOthersStyles(conversationId: String): Boolean = othersStylesChoice(conversationId) ?: showOthersStyles

    /** These settings with my choice for [conversationId] set, or removed when null (what the server will answer). */
    fun withOthersStylesChoice(conversationId: String, show: Boolean?): SettingsDto {
        val others = conversations.orEmpty().filter { it.conversationId != conversationId }
        return copy(conversations = if (show == null) others else others + ConversationSettingsDto(conversationId, show))
    }
}

/** One conversation's choice for its received photos (`PUT /conversations/{id}/auto-save-photos`), private to me. */
@Serializable
data class AutoSaveOverride(val conversationId: String, val autoSavePhotos: Boolean)

/** The tabs of « Médias, liens et fichiers » (`GET /conversations/{id}/shared?tab=`). */
enum class SharedTab(val wire: String) { MEDIA("media"), LINKS("links"), FILES("files") }

/**
 * `GET /conversations/{id}/shared`: what was shared in the whole history, newest first, deleted messages left out.
 * [nextBefore]: the `before` of the next page, null when nothing is older (a page of « Liens » may be short, even
 * empty, and still have one).
 */
@Serializable
data class SharedPage(val messages: List<MessageDto> = emptyList(), val nextBefore: Long? = null)

/**
 * `GET /search/messages` (#31): the messages found, newest first (deleted ones and system lines never are).
 * [nextBefore]: the id of the page's last message when the page is full, the `before` of the next page; null at the end.
 */
@Serializable
data class SearchPage(val messages: List<MessageDto> = emptyList(), val nextBefore: String? = null)

/**
 * `POST /search/ask` (« Demander à l'IA »): the AI's answer, for me alone, from my own messages; [sources]: the messages
 * it cites (3 at most, in its order); [queries]: the searches it made from the question.
 */
@Serializable
data class AskAnswer(
    val answer: String,
    val sources: List<MessageDto> = emptyList(),
    val queries: List<String> = emptyList(),
    val model: String = "",
)

/** `GET /users/me/stats?period=`. */
enum class StatsPeriod(val wire: String) { WEEK("week"), MONTH("month"), ALL("all") }

@Serializable
data class LeaderboardEntry(val userId: String, val score: Int)

/** `GET /conversations/{id}/leaderboard`: reactions received since the group began, best first. */
@Serializable
data class LeaderboardResponse(val since: Instant, val entries: List<LeaderboardEntry>, val kingUserId: String? = null)

@Serializable
data class PersonCount(val userId: String, val count: Int)

/** My most reacted message of the period, with its text: it may not be in the local cache. */
@Serializable
data class StarMessage(val messageId: String, val conversationId: String, val count: Int, val body: String, val kind: String)

/** `GET /users/me/stats`: the previous period is null for `all`. */
@Serializable
data class MyStatsResponse(
    val period: String,
    val received: Int,
    val given: Int,
    val receivedPrevious: Int? = null,
    val givenPrevious: Int? = null,
    val fans: List<PersonCount> = emptyList(),
    val favorites: List<PersonCount> = emptyList(),
    val topReceivedEmoji: String? = null,
    val topGivenEmoji: String? = null,
    val starMessage: StarMessage? = null,
    val crowns: List<String> = emptyList(),
)

/**
 * One row of `GET /commands` (#267, spec `2026-10-21-slash-commands-design.md`). [kind]: `server` (the text is sent
 * as is, the server runs it) or `app` (a shortcut this app opens itself, see
 * [com.riento.bije.kit.presentation.SlashCommands]). Kept a string: an unknown kind never fails the list.
 */
@Serializable
data class SlashCommand(
    val name: String,
    val usage: String = "",
    val description: String = "",
    val kind: String = SlashCommand.SERVER,
    /** Other names accepted for it (`/remind` for `/rappel`), never offered in the menu; empty from older servers. */
    val aliases: List<String> = emptyList(),
) {
    companion object {
        const val SERVER = "server"
        const val APP = "app"
    }
}

/**
 * A pending reminder (#285): `GET /me/reminders`, and `POST /conversations/{id}/reminders`. [kind]:
 * [SHARED] (`/rappel`), [PERSONAL] (`/rappelperso`) or [QUOTED] (`/rappelatous`, with its [messageId]); kept a string.
 */
@Serializable
data class ReminderDto(
    val id: String,
    val conversationId: String,
    val kind: String,
    val text: String,
    val dueAt: Instant,
    val replyToId: String? = null,
    val messageId: String? = null,
    val createdAt: Instant,
) {
    companion object {
        const val SHARED = "shared"
        const val PERSONAL = "personal"
        const val QUOTED = "quoted"
    }
}

/**
 * An invitation I made from the app (spec 2026-12-27-one-click-server-design.md): `POST /invites` and `GET /invites`.
 * [link] is `<PUBLIC_URL>/invite/<code>`, the one to share.
 */
@Serializable
data class InviteDto(
    val code: String,
    val link: String,
    val usesLeft: Int,
    val expiresAt: Instant,
    val createdAt: Instant,
)

/** `GET /invites`: my active invitations, newest first. */
@Serializable
data class InvitesResponse(val invites: List<InviteDto>)

/** `POST /commands/bijou-draft` (#319): the title and the moment the server read in a `/bijou` text. */
@Serializable
data class BijouDraftDto(val title: String = "", val startsAt: Instant? = null)

/**
 * `GET /server/info` (multi-server, spec 2026-12-27-multi-server-design.md): the server's official appearance, set by
 * its administrator. [color]: one of the 8 of the palette, or null; [iconUrl]: `<PUBLIC_URL>/server/icon?v=…`, null
 * without a logo. A server older than this answers 404: the app then uses the host name.
 */
@Serializable
data class ServerInfoDto(
    val name: String,
    val shortName: String,
    val color: String? = null,
    val iconUrl: String? = null,
    val updatedAt: String? = null,
)

/**
 * `GET /auth/invite/{code}` (public, « Rejoindre », rule 11): whether the invitation can still be used, and the first
 * name of who sent it (null when unknown).
 */
@Serializable
data class InviteInfoDto(val valid: Boolean, val inviterName: String? = null)

/** `GET /users/me`: my user, and whether I administer the server (« Mon serveur »). */
@Serializable
data class MeDto(
    val id: String,
    val displayName: String,
    val avatarMediaId: String? = null,
    val serverAdmin: Boolean = false,
)

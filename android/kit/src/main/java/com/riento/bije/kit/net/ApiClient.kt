package com.riento.bije.kit.net

import com.riento.bije.kit.model.AiMemoryResponse
import com.riento.bije.kit.model.AskAnswer
import com.riento.bije.kit.model.BijouDraftDto
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouPage
import com.riento.bije.kit.model.BijouSuggestionDto
import com.riento.bije.kit.model.CalendarFeedDto
import com.riento.bije.kit.model.ConversationDto
import com.riento.bije.kit.model.ConversationWithMembers
import com.riento.bije.kit.model.DeviceDto
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.GifPage
import com.riento.bije.kit.model.InviteDto
import com.riento.bije.kit.model.LeaderboardResponse
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.MessagesPage
import com.riento.bije.kit.model.MyStatsResponse
import com.riento.bije.kit.model.PrivateTranslationDto
import com.riento.bije.kit.model.PublicConversationsResponse
import com.riento.bije.kit.model.QuickReactionsResponse
import com.riento.bije.kit.model.ReminderDto
import com.riento.bije.kit.model.SearchPage
import com.riento.bije.kit.model.SessionResponse
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.SharedPage
import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.kit.model.SharedTab
import com.riento.bije.kit.model.StatsPeriod
import com.riento.bije.kit.model.SummaryResponse
import com.riento.bije.kit.model.SyncResponse
import com.riento.bije.kit.model.TranslationLanguage
import com.riento.bije.kit.model.UploadResponse
import com.riento.bije.kit.model.UserDto
import kotlinx.serialization.json.JsonObject
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.time.Instant

/**
 * `purpose` of `POST /media`, and the file part it carries (a JPEG, the m4a of a voice message, #14, or
 * any file sent as is, whose own name and type replace these defaults).
 */
enum class MediaPurpose(val wire: String, val fileName: String = "photo.jpg", val mime: String = "image/jpeg") {
    MESSAGE("message"), AVATAR("avatar"), VOICE("voice", "voice.m4a", "audio/mp4"), FILE("file", "fichier", "application/octet-stream"),

    /** A Bijou's banner: a still photo, like a group's (`banner_media_id`). */
    BANNER("banner"),

    /** A video message's MP4 (2026-11-12), sent with its poster by [ApiClient.uploadVideo]. */
    VIDEO("video", "video.mp4", "video/mp4"),
}

/**
 * Typed access to every HTTP route of the server (API contract section 2), as BijeKit's
 * `APIClient`. Request bodies come from [com.riento.bije.kit.model.Requests].
 */
interface ApiClient {
    suspend fun register(body: JsonObject): SessionResponse
    suspend fun login(body: JsonObject): SessionResponse
    suspend fun logout()
    /** This device's FCM token (`POST /devices/push-token`). */
    suspend fun registerPushToken(fcmToken: String)
    /** The same, with this account's push relay key (#13) and `computes_badge`. */
    suspend fun registerPushKey(fcmToken: String, key: com.riento.bije.kit.push.PushKey?)
    /** `DELETE /devices/push-token`: this server pushes nothing more to this device (« Notifications de ce serveur » off). */
    suspend fun deletePushToken()
    /** `GET /auth/invite/{code}` (public, « Rejoindre »): whether the invitation is valid, and who sent it. */
    suspend fun inviteInfo(code: String): com.riento.bije.kit.model.InviteInfoDto
    /** `GET /users/me`: my user and whether I administer the server. */
    suspend fun me(): com.riento.bije.kit.model.MeDto
    /** `GET /server/info` (public); 404 from a server older than the multi-server. */
    suspend fun serverInfo(): com.riento.bije.kit.model.ServerInfoDto
    /** `PATCH /server/info` (server admin; 403 `forbidden` otherwise), body from `Requests.serverInfo`. */
    suspend fun updateServerInfo(body: JsonObject): com.riento.bije.kit.model.ServerInfoDto
    /** `PUT /server/icon` (server admin): the logo, uploaded first with `purpose=avatar`. */
    suspend fun setServerIcon(mediaId: String): com.riento.bije.kit.model.ServerInfoDto
    /** `DELETE /server/icon` (server admin). */
    suspend fun deleteServerIcon(): com.riento.bije.kit.model.ServerInfoDto
    suspend fun devices(): List<DeviceDto>
    suspend fun revokeDevice(id: String)
    suspend fun users(): List<UserDto>
    suspend fun updateProfile(body: JsonObject): UserDto
    /** Deletes my account for good (#86); 401 `invalid_credentials` for a wrong password. */
    suspend fun deleteMe(password: String)
    /** `PUT /users/me/terms` (#3): I accept the terms of use, once for the account. */
    suspend fun acceptTerms()
    /** `PUT /users/{id}/block` (#3), idempotent; 400 for me or an account that is not a person's. */
    suspend fun blockUser(id: String)
    /** `DELETE /users/{id}/block` (#3), idempotent. */
    suspend fun unblockUser(id: String)
    /** `POST /messages/{id}/report` (#3): 400 `bad_request` (system line, mine, reason too long), 403 `not_member`, 404. */
    suspend fun reportMessage(id: String, reason: String?)
    suspend fun sync(since: Long): SyncResponse
    suspend fun createConversation(body: JsonObject): ConversationWithMembers
    suspend fun updateConversation(id: String, body: JsonObject): ConversationDto
    /** Every public group of the server, the new ones first, then by name (#15). */
    suspend fun publicConversations(): PublicConversationsResponse
    /**
     * `PUT /conversations/public/seen`: records my visit of the list as of [listedAt], the `listed_at` of the list
     * I saw (now without it), 204; 404 or 405 from an older server.
     */
    suspend fun markPublicGroupsSeen(listedAt: String? = null)
    /** Joins a public group (#15); 404 `not_found` for any other conversation. */
    suspend fun joinConversation(id: String): ConversationWithMembers
    suspend fun addMember(conversationId: String, userId: String)
    suspend fun removeMember(conversationId: String, userId: String)
    /** "admin" or "member" (group admins; never the owner's role). */
    suspend fun setMemberRole(conversationId: String, userId: String, role: String)
    /** The owner hands the group to another human member, who becomes admin too. */
    suspend fun transferOwner(conversationId: String, userId: String)
    suspend fun mute(conversationId: String, until: Instant?)
    suspend fun sendMessage(conversationId: String, body: JsonObject): MessageDto
    suspend fun editMessage(id: String, body: String): MessageDto
    suspend fun deleteMessage(id: String): MessageDto
    /** A poll message; the answer carries my (empty) votes. */
    suspend fun sendPoll(conversationId: String, body: kotlinx.serialization.json.JsonObject): MessageDto
    /** Replaces my answers (empty: takes my vote back). `poll_closed` once the poll has ended. */
    suspend fun votePoll(messageId: String, optionIds: List<String>): MessageDto
    suspend fun addPollOption(messageId: String, text: String): MessageDto
    /** The author, or an admin of the group. */
    suspend fun closePoll(messageId: String): MessageDto
    suspend fun markRead(conversationId: String, seq: Long): Long
    /** « Marquer comme non lu »: my mark, cleared by the next [markRead]; 404 on a server older than 2026-10-14. */
    suspend fun markUnread(conversationId: String)
    suspend fun setReaction(messageId: String, emoji: String)
    /** `PUT /conversations/{id}/nickname` (#261): my nickname and title in a group, both sent (null removes). */
    suspend fun setNickname(conversationId: String, nickname: String?, title: String?)
    suspend fun unsetReaction(messageId: String, emoji: String)
    /** [attachment]: the name and type of a [MediaPurpose.FILE] upload. */
    suspend fun uploadMedia(file: ByteArray, purpose: MediaPurpose, attachment: FileDto? = null, progress: (com.riento.bije.kit.presentation.UploadProgress) -> Unit = {}): UploadResponse
    /**
     * `POST /media` `purpose=video` (2026-11-12): the parts in order `purpose`, `poster` (the JPEG, when there is one),
     * then `file`, streamed from [video] (up to 100 MB, never in memory). 413 `media_too_large`, 400 `video_too_long` or
     * `media_invalid` are definitive.
     */
    suspend fun uploadVideo(video: java.io.File, poster: ByteArray?, progress: (com.riento.bije.kit.presentation.UploadProgress) -> Unit = {}): UploadResponse

    /** `GET /gifs/trending?page=N` (#13). */
    suspend fun gifsTrending(page: Int): GifPage

    /** `GET /gifs/search?q=…&page=N`; [query] is already trimmed and at most 100 characters. */
    suspend fun gifsSearch(query: String, page: Int): GifPage

    /** `POST /media` `purpose=gif` with the Klipy id: the server fetches and stores the GIF. */
    suspend fun uploadGif(gifId: String): UploadResponse
    suspend fun summary(conversationId: String): SummaryResponse
    /** Older history: messages with `seq < before`, ascending. */
    suspend fun history(conversationId: String, before: Long, limit: Int = 50): MessagesPage
    suspend fun quickReactions(): QuickReactionsResponse
    /** My general list; null removes it. */
    suspend fun setQuickReactions(emojis: List<String>?)
    /** My own list for one conversation; null removes it. */
    suspend fun setQuickReactions(emojis: List<String>?, conversationId: String)
    /** The list for everyone in a group (admins); null removes it. */
    suspend fun setGroupQuickReactions(emojis: List<String>?, conversationId: String): ConversationDto
    suspend fun leaderboard(conversationId: String): LeaderboardResponse
    suspend fun myStats(period: StatsPeriod): MyStatsResponse
    suspend fun settings(): SettingsDto
    /** `PATCH /settings` with only the settings to change; answers all of them. */
    suspend fun updateSettings(body: JsonObject): SettingsDto
    /** `PATCH /conversations/{id}/settings`: my choices for one conversation; answers all my settings. */
    suspend fun updateConversationSettings(conversationId: String, body: JsonObject): SettingsDto
    /** My own choice for the photos received in one conversation; null follows my account. 404 before 2026-10-20. */
    suspend fun setConversationAutoSave(conversationId: String, value: Boolean?)
    /** « Médias, liens et fichiers »: newest first, older than the seq [before] (null: from the newest). 404 before 2026-10-20. */
    suspend fun shared(conversationId: String, tab: SharedTab, before: Long? = null, limit: Int = 50): SharedPage
    /** What the AI remembers of a group (members); 404 from an older server. */
    suspend fun aiMemory(conversationId: String): AiMemoryResponse
    /**
     * `GET /search/messages` (#31): the messages holding every word of [query] (trimmed, 2 to 100 characters), newest
     * first, in [conversationId] or, null, all of mine; [before]: the `next_before` of the previous page. 404 before
     * 2026-11-05, 429 past 60 searches a minute. [includeBijoux] (with [conversationId] only, `include_bijoux=true`):
     * also the discussions of its Bijoux I am a member of, each message keeping its own conversation; an older server
     * ignores it.
     */
    suspend fun searchMessages(
        query: String, conversationId: String? = null, before: String? = null, limit: Int = 30, includeBijoux: Boolean = false,
    ): SearchPage
    /**
     * `POST /search/ask` (« Demander à l'IA »): [question] (trimmed, 2 to 300 characters) answered from my messages, in
     * [conversationId] or, null, all of mine. Slow (two AI calls): the long timeout. 503 `ai_unavailable`, 504
     * `ai_timeout`, 429 past 20 questions an hour, 404 before 2026-11-06.
     */
    suspend fun askAi(question: String, conversationId: String? = null): AskAnswer

    /**
     * `POST /messages/{id}/translation` (« Traduire », 2026-11-07): the message translated for me alone, nothing posted.
     * [lang]: a code of [translationLanguages], or null for [locale] (the device's, `fr-FR`), then French. Waits for
     * the AI: the translation timeout. 400 `bad_request` (`unknown language`, `nothing to translate in this message`,
     * `this message is already in <code>`), 403 `not_member`, 503 `ai_unavailable`, 504 `ai_timeout`.
     */
    suspend fun translateMessage(id: String, lang: String?, locale: String?): PrivateTranslationDto

    /** `GET /translation/languages`: the languages « Traduire en… » offers, in the list's order, French names. */
    suspend fun translationLanguages(): List<TranslationLanguage>

    // Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md). An invisible Bijou answers 404 on every route.

    /** `GET /bijoux?when=upcoming|past&before=`: 50 per page; 404 from a server older than the Bijoux. */
    suspend fun bijoux(whenParam: String, before: String?): BijouPage
    suspend fun bijou(id: String): BijouDto
    /** `GET /conversations/{id}/bijoux`: the Bijoux born in [conversationId] that I see; 404 before 2026-11-20. */
    suspend fun conversationBijoux(conversationId: String): List<BijouDto>
    /** `POST /bijoux` (`Requests.createBijou`): 201, or 200 with the Bijou already made under the same `client_id`. */
    suspend fun createBijou(body: JsonObject): BijouDto
    /** `PATCH /bijoux/{id}` (organizers, `Requests.updateBijou`). */
    suspend fun updateBijou(id: String, body: JsonObject): BijouDto
    /** going, maybe or declined; 409 `bijou_closed`, 403 for the owner answering declined. */
    suspend fun respondBijou(id: String, status: String): BijouDto
    /** At most 200 ids per call. */
    suspend fun inviteToBijou(id: String, userIds: List<String>): BijouDto
    /** An organizer uninvites [userId] (#271): never the owner nor the AI (403), 404 without an answer row. */
    suspend fun uninviteFromBijou(id: String, userId: String): BijouDto
    /** The card posted in [conversationId] (read for me). */
    suspend fun shareBijou(id: String, conversationId: String, clientId: String, inviteMembers: Boolean?): MessageDto
    suspend fun cancelBijou(id: String): BijouDto
    suspend fun bijouSuggestions(): List<BijouSuggestionDto>
    suspend fun dismissBijouSuggestion(id: String)
    /** `GET /me/calendar-feed`: the Agenda Bije address, made on first use. */
    suspend fun calendarFeed(): CalendarFeedDto
    /** A new address; the old one stops working. */
    suspend fun resetCalendarFeed(): CalendarFeedDto
    /** `GET /commands` (#267): the « / » commands, in display order. 404 on an older server. */
    suspend fun commands(): List<SlashCommand>
    /** `POST /commands/bijou-draft` (#319): the title and moment read in a `/bijou` text. */
    suspend fun bijouDraft(text: String): BijouDraftDto
    /** `POST /conversations/{id}/reminders` (#285): `/rappel` or `/rappelperso`, no message created; 400 on a bad usage. */
    suspend fun createReminder(conversationId: String, clientId: String, text: String, replyToId: String?): ReminderDto
    /** `GET /me/reminders`: my pending reminders, soonest first. */
    suspend fun myReminders(): List<ReminderDto>
    /** `DELETE /reminders/{id}`: 404 once fired or not mine. */
    suspend fun deleteReminder(id: String)

    // Invitations from the app (spec 2026-12-27-one-click-server-design.md). 404 on an older server.

    /** `POST /invites` (201): 400 `bad_request` out of bounds or past 20 active invitations. */
    suspend fun createInvite(uses: Int, days: Int? = null): InviteDto
    /** `GET /invites`: my active invitations, newest first. */
    suspend fun invites(): List<InviteDto>
    /** `DELETE /invites/{code}` (204); 404 `not_found` when it is not mine or no longer exists. */
    suspend fun revokeInvite(code: String)
}

sealed class ApiError(message: String) : Exception(message) {
    /** The server answered with an error status (`code` is the stable error code). */
    data class Http(override val status: Int, override val code: String, val serverMessage: String) :
        ApiError("HTTP $status $code: $serverMessage")

    /** No usable HTTP answer: offline, DNS, TLS, timeout... */
    data class Transport(val reason: String) : ApiError(reason)

    /** A 2xx body that does not match the DTO. */
    data class Decoding(val reason: String) : ApiError(reason)

    open val code: String? get() = null
    open val status: Int? get() = null

    /** 401 on an authenticated route: the device was revoked or logged out elsewhere. */
    val isUnauthorized: Boolean get() = status == 401

    /** A 4xx that retrying the same request will not fix; 401, 408 and 429 are excluded. */
    val isDefinitive: Boolean
        get() = status?.let { it in 400..499 && it !in setOf(401, 408, 429) } ?: false
}

/** Callbacks the session installs on the client. */
class ApiHooks(
    /** true after any HTTP answer (even an error status), false after a transport failure. */
    val onNetworkResult: (Boolean) -> Unit = {},
    /** An authenticated request got 401: receives the token that request used. */
    val onUnauthorized: (String) -> Unit = {},
)

/** URLs of `GET /media/{id}` and `/thumb`, which need the Bearer header (no other auth for images). */
object MediaAuth {
    fun url(baseUrl: String, mediaId: String, thumbnail: Boolean) =
        "${baseUrl.trimEnd('/')}/media/$mediaId" + if (thumbnail) "/thumb" else ""

    /** `GET /gifs/preview/{id}` (#13), authorised like a media. */
    fun gifPreviewUrl(baseUrl: String, id: String) = "${baseUrl.trimEnd('/')}/gifs/preview/${HttpApiClient.pathEncode(id)}"

    /** Only `/media/…` and the GIF previews `/gifs/…` on the server's own host and port get the token. */
    fun shouldAuthorize(url: String, baseUrl: String): Boolean {
        val target = url.toHttpUrlOrNull() ?: return false
        val base = baseUrl.toHttpUrlOrNull() ?: return false
        val path = target.encodedPath
        return target.host == base.host && target.port == base.port && (path.startsWith("/media/") || path.startsWith("/gifs/"))
    }
}

package com.riento.bije.kit.net

import com.riento.bije.kit.model.AiMemoryResponse
import com.riento.bije.kit.model.AskAnswer
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouPage
import com.riento.bije.kit.model.BijouSuggestionDto
import com.riento.bije.kit.model.BijouSuggestionsResponse
import com.riento.bije.kit.model.ConversationBijouxResponse
import com.riento.bije.kit.model.CalendarFeedDto
import com.riento.bije.kit.model.ConversationDto
import com.riento.bije.kit.model.ConversationWithMembers
import com.riento.bije.kit.model.DevicesResponse
import com.riento.bije.kit.model.ErrorEnvelope
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.GifPage
import com.riento.bije.kit.model.LeaderboardResponse
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.MessagesPage
import com.riento.bije.kit.model.MyStatsResponse
import com.riento.bije.kit.model.PrivateTranslationDto
import com.riento.bije.kit.model.PublicConversationsResponse
import com.riento.bije.kit.model.QuickReactionsResponse
import com.riento.bije.kit.model.ReadResponse
import com.riento.bije.kit.model.Requests
import com.riento.bije.kit.model.SessionResponse
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.SharedPage
import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.kit.model.BijouDraftDto
import com.riento.bije.kit.model.ReminderDto
import com.riento.bije.kit.model.InviteDto
import com.riento.bije.kit.model.InvitesResponse
import com.riento.bije.kit.model.SearchPage
import com.riento.bije.kit.model.SharedTab
import com.riento.bije.kit.presentation.UploadProgress
import com.riento.bije.kit.model.StatsPeriod
import com.riento.bije.kit.model.SummaryResponse
import com.riento.bije.kit.model.SyncResponse
import com.riento.bije.kit.model.Timestamp
import com.riento.bije.kit.model.TranslationLanguage
import com.riento.bije.kit.model.UploadResponse
import com.riento.bije.kit.model.UserDto
import com.riento.bije.kit.model.UsersResponse
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.Call
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okio.Buffer
import okio.BufferedSink
import okio.ForwardingSink
import okio.buffer
import android.util.Log
import java.io.IOException
import java.io.InterruptedIOException
import java.net.URLEncoder
import java.time.Instant
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** The real [ApiClient], on OkHttp (BijeKit `HTTPAPIClient`). */
class HttpApiClient(
    private val baseUrl: () -> String,
    private val token: () -> String?,
    http: OkHttpClient,
    private val hooks: ApiHooks = ApiHooks(),
) : ApiClient {
    companion object {
        /**
         * The summary route waits for the LLM (server timeout 120 s per chunk, several chunks possible); so does
         * « Demander à l'IA »: two AI calls, each after waiting up to 60 s for a free AI slot and up to 120 s for the
         * AI (360 s), and a margin.
         */
        const val SUMMARY_TIMEOUT_SECONDS = 400L
        const val DEFAULT_TIMEOUT_SECONDS = 30L
        const val UPLOAD_TIMEOUT_SECONDS = 120L
        /** A video weighs up to 100 MB: the whole send may take long on a slow network, each write still times out. */
        const val VIDEO_UPLOAD_TIMEOUT_SECONDS = 1_800L
        /**
         * `/traduire`, `/reecrire` and « Traduire » (`POST /messages/{id}/translation`): the request waits for the AI,
         * up to 180 s on the server (60 s for a free AI slot, then `AI_TIMEOUT_SECS`, 120 s by default), plus a margin.
         */
        const val TRANSLATION_TIMEOUT_SECONDS = 200L

        /** A text send that starts with `/traduire` or `/reecrire` (or an alias): it gets [TRANSLATION_TIMEOUT_SECONDS]. */
        fun isTranslationSend(body: JsonObject): Boolean {
            val kind = (body["kind"] as? kotlinx.serialization.json.JsonPrimitive)?.content
            val text = (body["body"] as? kotlinx.serialization.json.JsonPrimitive)?.content ?: return false
            return kind == "text" && com.riento.bije.kit.presentation.SlashCommands.isTranslation(text)
        }
        private val JSON = "application/json".toMediaType()

        /** Percent-encodes one path segment (emoji reactions): only unreserved characters stay. */
        fun pathEncode(segment: String): String = URLEncoder.encode(segment, "UTF-8").replace("+", "%20")
            .replace("*", "%2A").replace("%7E", "~")
    }

    private val normal = http.newBuilder().callTimeout(DEFAULT_TIMEOUT_SECONDS, TimeUnit.SECONDS).build()
    private val long = http.newBuilder().callTimeout(SUMMARY_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        .readTimeout(SUMMARY_TIMEOUT_SECONDS, TimeUnit.SECONDS).build()
    private val translation = http.newBuilder().callTimeout(TRANSLATION_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        .readTimeout(TRANSLATION_TIMEOUT_SECONDS, TimeUnit.SECONDS).build()
    private val upload = http.newBuilder().callTimeout(UPLOAD_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        .writeTimeout(UPLOAD_TIMEOUT_SECONDS, TimeUnit.SECONDS).build()
    private val videoUpload = http.newBuilder().callTimeout(VIDEO_UPLOAD_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        .writeTimeout(UPLOAD_TIMEOUT_SECONDS, TimeUnit.SECONDS).readTimeout(UPLOAD_TIMEOUT_SECONDS, TimeUnit.SECONDS).build()

    override suspend fun register(body: JsonObject): SessionResponse =
        send("POST", "/auth/register", body, SessionResponse.serializer(), authenticated = false)

    override suspend fun login(body: JsonObject): SessionResponse =
        send("POST", "/auth/login", body, SessionResponse.serializer(), authenticated = false)

    override suspend fun logout() = noContent("POST", "/auth/logout")

    override suspend fun registerPushToken(fcmToken: String) =
        noContent("POST", "/devices/push-token", Requests.pushToken(fcmToken))

    override suspend fun registerPushKey(fcmToken: String, key: com.riento.bije.kit.push.PushKey?) =
        noContent("POST", "/devices/push-token", Requests.pushToken(fcmToken, key))

    override suspend fun me() = send("GET", "/users/me", null, com.riento.bije.kit.model.MeDto.serializer())

    override suspend fun deletePushToken() = noContent("DELETE", "/devices/push-token", null)

    override suspend fun inviteInfo(code: String) = send(
        "GET", "/auth/invite/${java.net.URLEncoder.encode(code, "UTF-8").replace("+", "%20")}", null,
        com.riento.bije.kit.model.InviteInfoDto.serializer(), authenticated = false,
    )

    override suspend fun serverInfo() =
        send("GET", "/server/info", null, com.riento.bije.kit.model.ServerInfoDto.serializer(), authenticated = false)

    override suspend fun updateServerInfo(body: JsonObject) =
        send("PATCH", "/server/info", body, com.riento.bije.kit.model.ServerInfoDto.serializer())

    override suspend fun setServerIcon(mediaId: String) =
        send("PUT", "/server/icon", Requests.serverIcon(mediaId), com.riento.bije.kit.model.ServerInfoDto.serializer())

    override suspend fun deleteServerIcon() = send("DELETE", "/server/icon", null, com.riento.bije.kit.model.ServerInfoDto.serializer())

    override suspend fun devices() = send("GET", "/devices", null, DevicesResponse.serializer()).devices

    override suspend fun revokeDevice(id: String) = noContent("DELETE", "/devices/$id")

    override suspend fun users(): List<UserDto> = send("GET", "/users", null, UsersResponse.serializer()).users

    override suspend fun updateProfile(body: JsonObject): UserDto = send("PATCH", "/users/me", body, UserDto.serializer())

    override suspend fun deleteMe(password: String) = noContent("DELETE", "/users/me", Requests.deleteAccount(password))

    override suspend fun acceptTerms() = noContent("PUT", "/users/me/terms")

    override suspend fun blockUser(id: String) = noContent("PUT", "/users/$id/block")

    override suspend fun unblockUser(id: String) = noContent("DELETE", "/users/$id/block")

    override suspend fun reportMessage(id: String, reason: String?) = noContent("POST", "/messages/$id/report", Requests.report(reason))

    override suspend fun sync(since: Long): SyncResponse = send("GET", "/sync?since=$since", null, SyncResponse.serializer())

    override suspend fun createConversation(body: JsonObject): ConversationWithMembers =
        send("POST", "/conversations", body, ConversationWithMembers.serializer())

    override suspend fun updateConversation(id: String, body: JsonObject): ConversationDto =
        send("PATCH", "/conversations/$id", body, ConversationDto.serializer())

    override suspend fun publicConversations(): PublicConversationsResponse =
        send("GET", "/conversations/public", null, PublicConversationsResponse.serializer())

    override suspend fun markPublicGroupsSeen(listedAt: String?) =
        noContent("PUT", "/conversations/public/seen", listedAt?.let { buildJsonObject { put("listed_at", it) } })

    override suspend fun joinConversation(id: String): ConversationWithMembers =
        send("POST", "/conversations/$id/join", null, ConversationWithMembers.serializer(), emptyBody = true)

    override suspend fun addMember(conversationId: String, userId: String) =
        noContent("POST", "/conversations/$conversationId/members", Requests.addMember(userId))

    override suspend fun removeMember(conversationId: String, userId: String) =
        noContent("DELETE", "/conversations/$conversationId/members/$userId")

    override suspend fun setMemberRole(conversationId: String, userId: String, role: String) =
        noContent("PATCH", "/conversations/$conversationId/members/$userId", Requests.memberRole(role))

    override suspend fun transferOwner(conversationId: String, userId: String) =
        noContent("PUT", "/conversations/$conversationId/owner", Requests.transferOwner(userId))

    override suspend fun mute(conversationId: String, until: Instant?) =
        noContent("PUT", "/conversations/$conversationId/mute", Requests.mute(until?.let(Timestamp::format)))

    override suspend fun sendMessage(conversationId: String, body: JsonObject): MessageDto =
        send(
            "POST", "/conversations/$conversationId/messages", body, MessageDto.serializer(),
            client = if (isTranslationSend(body)) translation else normal,
        )

    override suspend fun editMessage(id: String, body: String): MessageDto =
        send("PATCH", "/messages/$id", Requests.editMessage(body), MessageDto.serializer())

    override suspend fun deleteMessage(id: String): MessageDto = send("DELETE", "/messages/$id", null, MessageDto.serializer())

    override suspend fun sendPoll(conversationId: String, body: kotlinx.serialization.json.JsonObject): MessageDto =
        send("POST", "/conversations/$conversationId/messages", body, MessageDto.serializer())

    override suspend fun votePoll(messageId: String, optionIds: List<String>): MessageDto =
        send("PUT", "/messages/$messageId/poll/votes", Requests.votePoll(optionIds), MessageDto.serializer())

    override suspend fun addPollOption(messageId: String, text: String): MessageDto =
        send("POST", "/messages/$messageId/poll/options", Requests.addPollOption(text), MessageDto.serializer())

    // An empty body: OkHttp refuses a POST without one (the server reads none).
    override suspend fun closePoll(messageId: String): MessageDto =
        send("POST", "/messages/$messageId/poll/close", null, MessageDto.serializer(), emptyBody = true)

    override suspend fun markRead(conversationId: String, seq: Long): Long =
        send("PUT", "/conversations/$conversationId/read", Requests.read(seq), ReadResponse.serializer()).seq

    override suspend fun markUnread(conversationId: String) = noContent("PUT", "/conversations/$conversationId/unread")
    override suspend fun setNickname(conversationId: String, nickname: String?, title: String?) =
        noContent("PUT", "/conversations/$conversationId/nickname", Requests.nickname(nickname, title))

    override suspend fun setReaction(messageId: String, emoji: String) =
        noContent("PUT", "/messages/$messageId/reactions/${pathEncode(emoji)}")

    override suspend fun unsetReaction(messageId: String, emoji: String) =
        noContent("DELETE", "/messages/$messageId/reactions/${pathEncode(emoji)}")

    override suspend fun uploadMedia(file: ByteArray, purpose: MediaPurpose, attachment: FileDto?, progress: (UploadProgress) -> Unit): UploadResponse {
        val multipart = Multipart.body(file, purpose, attachment = attachment)
        val body = ProgressBody(multipart.data.toRequestBody(multipart.contentType.toMediaType()), progress)
        val request = request("POST", "/media", body, authenticated = true)
        return decode(UploadResponse.serializer(), perform(upload, request))
    }

    override suspend fun uploadVideo(video: java.io.File, poster: ByteArray?, progress: (UploadProgress) -> Unit): UploadResponse {
        val body = ProgressBody(Multipart.video(video, poster), progress)
        val request = request("POST", "/media", body, authenticated = true)
        return decode(UploadResponse.serializer(), perform(videoUpload, request))
    }

    override suspend fun gifsTrending(page: Int): GifPage = send("GET", "/gifs/trending?page=$page", null, GifPage.serializer())

    override suspend fun gifsSearch(query: String, page: Int): GifPage =
        send("GET", "/gifs/search?q=${pathEncode(query)}&page=$page", null, GifPage.serializer())

    override suspend fun uploadGif(gifId: String): UploadResponse {
        val multipart = Multipart.gif(gifId)
        val request = request("POST", "/media", multipart.data.toRequestBody(multipart.contentType.toMediaType()), authenticated = true)
        return decode(UploadResponse.serializer(), perform(upload, request))
    }

    override suspend fun summary(conversationId: String): SummaryResponse = send(
        "POST", "/conversations/$conversationId/ai/summary", null, SummaryResponse.serializer(), client = long,
        emptyBody = true,
    )

    override suspend fun history(conversationId: String, before: Long, limit: Int): MessagesPage =
        send("GET", "/conversations/$conversationId/messages?before=$before&limit=$limit", null, MessagesPage.serializer())

    override suspend fun quickReactions(): QuickReactionsResponse =
        send("GET", "/quick-reactions", null, QuickReactionsResponse.serializer())

    override suspend fun setQuickReactions(emojis: List<String>?) =
        noContent("PUT", "/quick-reactions", Requests.quickReactions(emojis))

    override suspend fun setQuickReactions(emojis: List<String>?, conversationId: String) =
        noContent("PUT", "/conversations/$conversationId/quick-reactions", Requests.quickReactions(emojis))

    override suspend fun setGroupQuickReactions(emojis: List<String>?, conversationId: String): ConversationDto =
        send("PATCH", "/conversations/$conversationId", Requests.groupQuickReactions(emojis), ConversationDto.serializer())

    override suspend fun leaderboard(conversationId: String): LeaderboardResponse =
        send("GET", "/conversations/$conversationId/leaderboard", null, LeaderboardResponse.serializer())

    override suspend fun myStats(period: StatsPeriod): MyStatsResponse =
        send("GET", "/users/me/stats?period=${period.wire}", null, MyStatsResponse.serializer())

    override suspend fun settings(): SettingsDto = send("GET", "/settings", null, SettingsDto.serializer())

    override suspend fun updateSettings(body: JsonObject): SettingsDto = send("PATCH", "/settings", body, SettingsDto.serializer())

    override suspend fun updateConversationSettings(conversationId: String, body: JsonObject): SettingsDto =
        send("PATCH", "/conversations/$conversationId/settings", body, SettingsDto.serializer())

    override suspend fun setConversationAutoSave(conversationId: String, value: Boolean?) =
        noContent("PUT", "/conversations/$conversationId/auto-save-photos", Requests.autoSavePhotos(value))

    override suspend fun shared(conversationId: String, tab: SharedTab, before: Long?, limit: Int): SharedPage = send(
        "GET", "/conversations/$conversationId/shared?tab=${tab.wire}" + (before?.let { "&before=$it" } ?: "") + "&limit=$limit",
        null, SharedPage.serializer(),
    )

    override suspend fun aiMemory(conversationId: String): AiMemoryResponse =
        send("GET", "/conversations/$conversationId/ai/memory", null, AiMemoryResponse.serializer())

    override suspend fun searchMessages(query: String, conversationId: String?, before: String?, limit: Int, includeBijoux: Boolean): SearchPage = send(
        "GET",
        "/search/messages?q=${pathEncode(query)}" + (conversationId?.let { "&conversation_id=${pathEncode(it)}" } ?: "") +
            (if (conversationId != null && includeBijoux) "&include_bijoux=true" else "") +
            (before?.let { "&before=${pathEncode(it)}" } ?: "") + "&limit=$limit",
        null, SearchPage.serializer(),
    )

    override suspend fun askAi(question: String, conversationId: String?): AskAnswer =
        send("POST", "/search/ask", Requests.askAi(question, conversationId), AskAnswer.serializer(), client = long)

    override suspend fun translateMessage(id: String, lang: String?, locale: String?): PrivateTranslationDto = send(
        "POST", "/messages/$id/translation", Requests.privateTranslation(lang, locale), PrivateTranslationDto.serializer(),
        client = translation,
    )

    override suspend fun translationLanguages(): List<TranslationLanguage> =
        send("GET", "/translation/languages", null, kotlinx.serialization.builtins.ListSerializer(TranslationLanguage.serializer()))

    // Bijoux

    override suspend fun bijoux(whenParam: String, before: String?): BijouPage =
        send("GET", "/bijoux?when=${pathEncode(whenParam)}" + (before?.let { "&before=${pathEncode(it)}" } ?: ""), null, BijouPage.serializer())

    override suspend fun bijou(id: String): BijouDto = send("GET", "/bijoux/$id", null, BijouDto.serializer())

    override suspend fun conversationBijoux(conversationId: String): List<BijouDto> =
        send("GET", "/conversations/$conversationId/bijoux", null, ConversationBijouxResponse.serializer()).bijoux

    override suspend fun createBijou(body: JsonObject): BijouDto = send("POST", "/bijoux", body, BijouDto.serializer())

    override suspend fun updateBijou(id: String, body: JsonObject): BijouDto = send("PATCH", "/bijoux/$id", body, BijouDto.serializer())

    override suspend fun respondBijou(id: String, status: String): BijouDto =
        send("PUT", "/bijoux/$id/response", Requests.respondBijou(status), BijouDto.serializer())

    override suspend fun inviteToBijou(id: String, userIds: List<String>): BijouDto =
        send("POST", "/bijoux/$id/invitations", Requests.inviteToBijou(userIds), BijouDto.serializer())

    override suspend fun uninviteFromBijou(id: String, userId: String): BijouDto =
        send("DELETE", "/bijoux/$id/invitations/$userId", null, BijouDto.serializer())

    override suspend fun shareBijou(id: String, conversationId: String, clientId: String, inviteMembers: Boolean?): MessageDto =
        send("POST", "/bijoux/$id/share", Requests.shareBijou(conversationId, clientId, inviteMembers), MessageDto.serializer())

    override suspend fun cancelBijou(id: String): BijouDto = send("POST", "/bijoux/$id/cancel", null, BijouDto.serializer(), emptyBody = true)

    override suspend fun bijouSuggestions(): List<BijouSuggestionDto> =
        send("GET", "/bijoux/suggestions", null, BijouSuggestionsResponse.serializer()).suggestions

    override suspend fun dismissBijouSuggestion(id: String) = noContent("DELETE", "/bijoux/suggestions/$id")

    override suspend fun calendarFeed(): CalendarFeedDto = send("GET", "/me/calendar-feed", null, CalendarFeedDto.serializer())

    override suspend fun resetCalendarFeed(): CalendarFeedDto =
        send("POST", "/me/calendar-feed/reset", null, CalendarFeedDto.serializer(), emptyBody = true)


    override suspend fun commands(): List<SlashCommand> =
        send("GET", "/commands", null, kotlinx.serialization.builtins.ListSerializer(SlashCommand.serializer()))

    override suspend fun bijouDraft(text: String): BijouDraftDto =
        send("POST", "/commands/bijou-draft", Requests.bijouDraft(text), BijouDraftDto.serializer())

    // Reminders (#285)

    override suspend fun createReminder(conversationId: String, clientId: String, text: String, replyToId: String?): ReminderDto =
        send("POST", "/conversations/$conversationId/reminders", Requests.createReminder(clientId, text, replyToId), ReminderDto.serializer())

    override suspend fun myReminders(): List<ReminderDto> =
        send("GET", "/me/reminders", null, kotlinx.serialization.builtins.ListSerializer(ReminderDto.serializer()))

    override suspend fun deleteReminder(id: String) = noContent("DELETE", "/reminders/$id")

    // Invitations from the app

    override suspend fun createInvite(uses: Int, days: Int?): InviteDto =
        send("POST", "/invites", Requests.createInvite(uses, days), InviteDto.serializer())

    override suspend fun invites(): List<InviteDto> = send("GET", "/invites", null, InvitesResponse.serializer()).invites

    override suspend fun revokeInvite(code: String) = noContent("DELETE", "/invites/${pathEncode(code)}")

    // Plumbing

    private suspend fun <T> send(
        method: String,
        path: String,
        body: JsonObject?,
        serializer: KSerializer<T>,
        authenticated: Boolean = true,
        client: OkHttpClient = normal,
        emptyBody: Boolean = false,
    ): T {
        val requestBody = body?.toString()?.toRequestBody(JSON) ?: if (emptyBody) ByteArray(0).toRequestBody(null) else null
        return decode(serializer, perform(client, request(method, path, requestBody, authenticated)))
    }

    private suspend fun noContent(method: String, path: String, body: JsonObject? = null) {
        val requestBody = body?.toString()?.toRequestBody(JSON) ?: if (method == "GET" || method == "DELETE") null else ByteArray(0).toRequestBody(null)
        perform(normal, request(method, path, requestBody, authenticated = true))
    }

    private fun request(method: String, path: String, body: RequestBody?, authenticated: Boolean): Request {
        val builder = Request.Builder().url(baseUrl().trimEnd('/') + path).method(method, body).header("Accept", "application/json")
        if (authenticated) token()?.let { builder.header("Authorization", "Bearer $it") }
        return builder.build()
    }

    /** Runs the call, reports reachability, maps non-2xx answers to [ApiError.Http]. Returns the body text. */
    private suspend fun perform(client: OkHttpClient, request: Request): String {
        // The body is read inside the same try: a connection cut while it arrives is a transport error too.
        val (response, text) = try {
            val response = client.newCall(request).await()
            response to withContext(Dispatchers.IO) { response.use { it.body.string() } }
        } catch (e: IOException) {
            hooks.onNetworkResult(false)
            throw transportError(e)
        }
        hooks.onNetworkResult(true)
        if (!response.isSuccessful) {
            val envelope = runCatching { BijeJson.decodeFromString(ErrorEnvelope.serializer(), text) }.getOrNull()
            val error = ApiError.Http(response.code, envelope?.error?.code ?: "http_${response.code}", envelope?.error?.message ?: "")
            val sent = request.header("Authorization")?.removePrefix("Bearer ")
            if (response.code == 401 && sent != null) hooks.onUnauthorized(sent)
            throw error
        }
        return text
    }

    private fun <T> decode(serializer: KSerializer<T>, text: String): T = try {
        BijeJson.decodeFromString(serializer, text)
    } catch (e: Exception) {
        throw ApiError.Decoding("${serializer.descriptor.serialName}: ${e.message}")
    }
}

private suspend fun Call.await(): Response = suspendCancellableCoroutine { continuation ->
    continuation.invokeOnCancellation { cancel() }
    enqueue(object : okhttp3.Callback {
        override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)
        // A response that arrives after a cancellation is closed rather than leaked.
        override fun onResponse(call: Call, response: Response) = continuation.resume(response) { _, _, _ -> response.close() }
    })
}

/** `multipart/form-data` body for `POST /media`: a `purpose` text part and a `file` part. */
object Multipart {
    private val LINE_BREAKS = Regex("[\r\n]+")
    /** `type/subtype`: anything else in a header is replaced by the purpose's default type. */
    private val MIME = Regex("[A-Za-z0-9!#$&^_.+-]+/[A-Za-z0-9!#$&^_.+-]+")

    class Body(val boundary: String, val data: ByteArray) {
        val contentType get() = "multipart/form-data; boundary=$boundary"
    }

    /**
     * [attachment] (files): its name goes in a `file_name` part, in UTF-8, and its type on the file part. The
     * part's `filename` keeps only safe ASCII characters, as it sits in a header.
     */
    fun body(file: ByteArray, purpose: MediaPurpose, boundary: String = "bije-${UUID.randomUUID()}", attachment: FileDto? = null): Body {
        val out = Buffer()
        fun line(text: String) = out.writeUtf8(text + "\r\n")
        line("--$boundary")
        line("Content-Disposition: form-data; name=\"purpose\"")
        line("")
        line(purpose.wire)
        val name = attachment?.name?.replace(LINE_BREAKS, " ")?.takeIf { it.isNotBlank() }
        if (name != null) {
            line("--$boundary")
            line("Content-Disposition: form-data; name=\"file_name\"")
            line("")
            line(name)
        }
        val headerName = name?.map { if (it in ' '..'~' && it != '"' && it != '\\') it else '_' }?.joinToString("") ?: purpose.fileName
        val mime = attachment?.mime?.trim()?.takeIf { MIME.matches(it) } ?: purpose.mime
        line("--$boundary")
        line("Content-Disposition: form-data; name=\"file\"; filename=\"$headerName\"")
        line("Content-Type: $mime")
        line("")
        out.write(file)
        line("")
        line("--$boundary--")
        return Body(boundary, out.readByteArray())
    }

    /**
     * `purpose=video` (2026-11-12): `purpose` first, then the `poster` JPEG (when there is one), then the `file` part,
     * read from [video] while it is written (never the whole video in memory).
     */
    fun video(video: java.io.File, poster: ByteArray?, boundary: String = "bije-${UUID.randomUUID()}"): okhttp3.MultipartBody {
        val builder = okhttp3.MultipartBody.Builder(boundary).setType(okhttp3.MultipartBody.FORM)
            .addFormDataPart("purpose", MediaPurpose.VIDEO.wire)
        if (poster != null) builder.addFormDataPart("poster", "poster.jpg", poster.toRequestBody("image/jpeg".toMediaType()))
        builder.addFormDataPart("file", MediaPurpose.VIDEO.fileName, video.asRequestBody(MediaPurpose.VIDEO.mime.toMediaType()))
        return builder.build()
    }

    /** `purpose=gif` (#13): the Klipy id in a `gif_id` text part, and no `file` part. */
    fun gif(gifId: String, boundary: String = "bije-${UUID.randomUUID()}"): Body {
        val out = Buffer()
        fun line(text: String) = out.writeUtf8(text + "\r\n")
        line("--$boundary")
        line("Content-Disposition: form-data; name=\"purpose\"")
        line("")
        line("gif")
        line("--$boundary")
        line("Content-Disposition: form-data; name=\"gif_id\"")
        line("")
        line(gifId.replace(LINE_BREAKS, ""))
        line("--$boundary--")
        return Body(boundary, out.readByteArray())
    }
}

/**
 * [ApiError.Transport] for [e]. Without a message, a fixed reason instead of the class name, which R8 renames in a
 * release build (#289); the class goes to the log only. A timeout keeps the word « timeout », read by `summarize`.
 */
internal fun transportError(e: IOException): ApiError.Transport {
    e.message?.let { return ApiError.Transport(it) }
    // android.util.Log is a stub in plain JVM tests.
    runCatching { Log.w("BijeHttp", "transport failure without a message", e) }
    return ApiError.Transport(if (e is InterruptedIOException) "timeout" else NETWORK_ERROR_REASON)
}

internal const val NETWORK_ERROR_REASON = "Erreur réseau"

/** Reports the share of the body written so far, from 0 to 1. */
/** Counts the bytes of [inner] as they are written (#355); a retried request starts again from 0. */
private class ProgressBody(private val inner: RequestBody, private val progress: (UploadProgress) -> Unit) : RequestBody() {
    override fun contentType(): MediaType? = inner.contentType()
    override fun contentLength() = inner.contentLength()
    override fun writeTo(sink: BufferedSink) {
        val total = contentLength().coerceAtLeast(0)
        var written = 0L
        val counting = object : ForwardingSink(sink) {
            override fun write(source: Buffer, byteCount: Long) {
                super.write(source, byteCount)
                written += byteCount
                progress(UploadProgress(written, total))
            }
        }.buffer()
        inner.writeTo(counting)
        counting.flush()
    }
}

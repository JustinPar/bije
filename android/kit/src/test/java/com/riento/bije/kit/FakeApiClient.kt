package com.riento.bije.kit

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
import com.riento.bije.kit.model.LeaderboardResponse
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.MessagesPage
import com.riento.bije.kit.model.MyStatsResponse
import com.riento.bije.kit.model.PrivateTranslationDto
import com.riento.bije.kit.model.PublicConversationDto
import com.riento.bije.kit.model.PublicConversationsResponse
import com.riento.bije.kit.model.QuickReactionsResponse
import com.riento.bije.kit.model.ReminderDto
import com.riento.bije.kit.model.InviteDto
import com.riento.bije.kit.model.SearchPage
import com.riento.bije.kit.model.SessionResponse
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.SharedPage
import com.riento.bije.kit.model.SharedTab
import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.kit.model.StatsPeriod
import com.riento.bije.kit.model.SummaryResponse
import com.riento.bije.kit.model.SyncResponse
import com.riento.bije.kit.model.TranslationLanguage
import com.riento.bije.kit.model.UploadResponse
import com.riento.bije.kit.model.UserDto
import com.riento.bije.kit.net.ApiClient
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.MediaPurpose
import kotlinx.coroutines.CompletableDeferred
import com.riento.bije.kit.presentation.SavePhotos
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import java.time.Instant
import java.util.concurrent.CopyOnWriteArrayList

/** What the app sent to `POST /conversations/{id}/messages`. */
data class SentMessage(
    val conversationId: String, val clientId: String, val kind: String, val body: String?, val mediaId: String?, val replyToId: String?,
    val locale: String? = null,
) {
    companion object {
        fun of(conversationId: String, o: JsonObject): SentMessage {
            fun s(k: String) = o[k]?.jsonPrimitive?.contentOrNull
            return SentMessage(conversationId, s("client_id")!!, s("kind")!!, s("body"), s("media_id"), s("reply_to_id"), s("locale"))
        }
    }
}

/** Scriptable [ApiClient] (BijeKit `FakeAPIClient`). Unscripted calls throw a 500 so a test never passes by accident. */
class FakeApiClient : ApiClient {
    companion object {
        val unscripted = ApiError.Http(500, "internal", "not scripted")
    }

    // Recordings are written by the session's coroutines while the test reads them (`filter`, `map`, `==`…):
    // a copy-on-write list iterates over a snapshot, where a synchronized one throws
    // ConcurrentModificationException unless every read takes its lock (#105).
    val calls: MutableList<String> = CopyOnWriteArrayList()

    // Scripts
    val syncResults = ArrayDeque<Result<SyncResponse>>()
    /** Runs inside sync() before it answers, as if while the request is in flight. */
    var syncInFlight: ((Long) -> Unit)? = null
    var sendHandler: ((SentMessage) -> MessageDto)? = null
    /** GIF pages by request: "trending:<page>" or "search:<query>:<page>". */
    val gifPages: MutableMap<String, GifPage> = mutableMapOf()
    var gifUploadHandler: ((String) -> UploadResponse)? = null
    var uploadHandler: ((ByteArray, MediaPurpose) -> UploadResponse)? = null
    /** `uploadVideo`: the video's bytes and the poster. */
    var videoUploadHandler: ((ByteArray, ByteArray?) -> UploadResponse)? = null
    var readHandler: ((String, Long) -> Long)? = null
    var unreadResult: Result<Unit> = Result.success(Unit)
    var summaryResult: Result<SummaryResponse> = Result.failure(unscripted)
    var sessionResult: Result<SessionResponse> = Result.failure(unscripted)
    var createResult: Result<ConversationWithMembers> = Result.failure(unscripted)
    var publicConversationsResult: Result<List<PublicConversationDto>> = Result.failure(unscripted)
    /** Answered first, one per call, before [publicConversationsResult]. */
    val publicConversationsResults = ArrayDeque<Result<List<PublicConversationDto>>>()
    /** Runs inside publicConversations() before it answers, as if while the request is in flight. */
    var publicConversationsInFlight: (() -> Unit)? = null
    var publicGroupsSeenResult: Result<Unit> = Result.success(Unit)
    /** The `listed_at` of every list answered. */
    var publicListedAt: String? = null
    /** The `listed_at` of each recorded visit, in order. */
    val publicGroupsSeenAt = mutableListOf<String?>()
    var joinResult: Result<ConversationWithMembers> = Result.failure(unscripted)
    var usersResult: List<UserDto> = emptyList()
    var devicesResult: List<DeviceDto> = emptyList()
    var messageResult: Result<MessageDto> = Result.failure(unscripted)
    var voidResult: Result<Unit> = Result.success(Unit)
    var deleteMeResult: Result<Unit> = Result.success(Unit)
    /** `setMemberRole` and `transferOwner`. */
    var rolesResult: Result<Unit> = Result.success(Unit)
    var historyResult: Result<MessagesPage> = Result.failure(unscripted)
    /** When set, answers `history` instead of [historyResult], given (conversation, before, limit). */
    var historyHandler: ((String, Long, Int) -> MessagesPage)? = null
    val quickReactionsResults = ArrayDeque<Result<QuickReactionsResponse>>()
    var leaderboardResult: Result<LeaderboardResponse> = Result.failure(unscripted)
    var myStatsResult: Result<MyStatsResponse> = Result.failure(unscripted)
    var aiMemoryResult: Result<AiMemoryResponse> = Result.failure(unscripted)
    var groupQuickReactionsHandler: ((String, List<String>?) -> ConversationDto)? = null
    var profileHandler: ((JsonObject) -> UserDto)? = null
    var conversationHandler: ((String, JsonObject) -> ConversationDto)? = null
    /** My settings on the server: what `GET /settings` answers once [settingsResults] is empty; `PATCH` changes them. */
    @Volatile var serverSettings = SettingsDto()
    val settingsResults = ArrayDeque<Result<SettingsDto>>()
    var updateSettingsResult: Result<Unit> = Result.success(Unit)
    /** When set, `PATCH /conversations/{id}/settings` answers only once it completes. */
    @Volatile var conversationSettingsGate: CompletableDeferred<Unit>? = null
    /** Bijoux: `GET /bijoux` by (when, before); `GET /bijoux/{id}`; every other Bijou route by (call, id) (or [bijouResult]). */
    var bijouxHandler: ((String, String?) -> BijouPage)? = null
    var bijouHandler: ((String) -> BijouDto)? = null
    /** `GET /conversations/{id}/bijoux`, given the conversation. */
    var conversationBijouxHandler: ((String) -> List<BijouDto>)? = null
    var bijouAction: ((String, String?) -> BijouDto)? = null
    var bijouResult: Result<BijouDto> = Result.failure(unscripted)
    var shareResult: Result<MessageDto> = Result.failure(unscripted)
    var suggestionsResult: Result<List<BijouSuggestionDto>> = Result.failure(unscripted)
    var dismissSuggestionResult: Result<Unit> = Result.success(Unit)
    var calendarFeedResult: Result<CalendarFeedDto> = Result.failure(unscripted)
    /** `GET /commands`: a server older than the « / » commands by default (404); not recorded in [calls]. */
    var commandsResult: Result<List<SlashCommand>> = Result.failure(ApiError.Http(404, "not_found", "no route"))
    var bijouDraftResult: Result<BijouDraftDto> = Result.failure(unscripted)
    /** `POST …/reminders`, given (conversation, client id, text, reply). */
    var reminderHandler: ((String, String, String, String?) -> ReminderDto)? = null
    var myRemindersResult: Result<List<ReminderDto>> = Result.failure(unscripted)
    var deleteReminderResult: Result<Unit> = Result.success(Unit)
    /** `POST /invites`, given the number of sign-ups. */
    var createInviteHandler: ((Int) -> InviteDto)? = null
    var invitesResult: Result<List<InviteDto>> = Result.failure(unscripted)
    var revokeInviteResult: Result<Unit> = Result.success(Unit)
    /** Fields `PATCH /settings` leaves out, like a server older than them. */
    var settingsPatchIgnores: Set<String> = emptySet()
    /** `PUT …/auto-save-photos`; on success the choice joins [serverSettings]. */
    var autoSaveResult: Result<Unit> = Result.success(Unit)
    /** `POST /messages/{id}/translation`, given (message, lang, locale). */
    var translateHandler: (suspend (String, String?, String?) -> PrivateTranslationDto)? = null
    var translationLanguagesResult: Result<List<TranslationLanguage>> = Result.failure(unscripted)
    /** Pages of `GET …/shared` by request: "<tab>:<before or 'newest'>". */
    val sharedPages: MutableMap<String, Result<SharedPage>> = mutableMapOf()
    /** `GET /search/messages`, given (query, conversation or null, before or null). */
    var searchHandler: ((String, String?, String?) -> SearchPage)? = null
    /** `POST /search/ask`, given (question, conversation or null). */
    var askHandler: ((String, String?) -> AskAnswer)? = null

    // Recordings
    val syncSinces: MutableList<Long> = CopyOnWriteArrayList()
    val sent: MutableList<SentMessage> = CopyOnWriteArrayList()
    val reads: MutableList<Pair<String, Long>> = CopyOnWriteArrayList()
    val registerBodies: MutableList<JsonObject> = CopyOnWriteArrayList()
    val loginBodies: MutableList<JsonObject> = CopyOnWriteArrayList()
    val profileBodies: MutableList<JsonObject> = CopyOnWriteArrayList()
    val deleteMePasswords: MutableList<String> = CopyOnWriteArrayList()
    val conversationBodies: MutableList<Pair<String, JsonObject>> = CopyOnWriteArrayList()
    val createBodies: MutableList<JsonObject> = CopyOnWriteArrayList()
    val historyCalls: MutableList<Pair<String, Long>> = CopyOnWriteArrayList()
    /** The name and type given with each upload (null but for files). */
    val uploadAttachments: MutableList<FileDto?> = CopyOnWriteArrayList()
    val settingsBodies: MutableList<JsonObject> = CopyOnWriteArrayList()
    val conversationSettingsBodies: MutableList<Pair<String, JsonObject>> = CopyOnWriteArrayList()
    /** The bodies of `POST /bijoux` and `PATCH /bijoux/{id}`, of invitations and shares, by call name. */
    val bijouBodies: MutableList<Pair<String, JsonObject>> = CopyOnWriteArrayList()
    val autoSaveCalls: MutableList<Pair<String, Boolean?>> = CopyOnWriteArrayList()

    private fun record(name: String) { calls += name }

    override suspend fun register(body: JsonObject): SessionResponse { record("register"); registerBodies += body; return sessionResult.getOrThrow() }
    override suspend fun login(body: JsonObject): SessionResponse { record("login"); loginBodies += body; return sessionResult.getOrThrow() }
    /** When set, `logout` waits on it (a slow server). */
    @Volatile var logoutGate: CompletableDeferred<Unit>? = null
    override suspend fun logout() { record("logout"); logoutGate?.await(); voidResult.getOrThrow() }
    override suspend fun registerPushToken(fcmToken: String) { record("pushToken:$fcmToken"); voidResult.getOrThrow() }
    override suspend fun registerPushKey(fcmToken: String, key: com.riento.bije.kit.push.PushKey?) {
        record(if (key == null) "pushToken:$fcmToken" else "pushToken:$fcmToken:${key.keyId}"); voidResult.getOrThrow()
    }

    /** `GET /users/me` and `/server/info` (multi-server). */
    var meResult: Result<com.riento.bije.kit.model.MeDto> = Result.success(com.riento.bije.kit.model.MeDto("me", "Moi"))
    override suspend fun deletePushToken() { record("deletePushToken"); voidResult.getOrThrow() }
    var inviteInfoResult: Result<com.riento.bije.kit.model.InviteInfoDto> = Result.success(com.riento.bije.kit.model.InviteInfoDto(true, null))
    override suspend fun inviteInfo(code: String) = inviteInfoResult.also { record("inviteInfo:$code") }.getOrThrow()
    var serverInfoResult: Result<com.riento.bije.kit.model.ServerInfoDto> =
        Result.success(com.riento.bije.kit.model.ServerInfoDto("Serveur", "Serveur"))
    val serverInfoBodies: MutableList<JsonObject> = CopyOnWriteArrayList()
    override suspend fun me() = meResult.also { record("me") }.getOrThrow()
    override suspend fun serverInfo() = serverInfoResult.also { record("serverInfo") }.getOrThrow()
    override suspend fun updateServerInfo(body: JsonObject) = serverInfoResult.also { record("updateServerInfo"); serverInfoBodies += body }.getOrThrow()
    override suspend fun setServerIcon(mediaId: String) = serverInfoResult.also { record("setServerIcon:$mediaId") }.getOrThrow()
    override suspend fun deleteServerIcon() = serverInfoResult.also { record("deleteServerIcon") }.getOrThrow()
    override suspend fun devices(): List<DeviceDto> { record("devices"); return devicesResult }
    override suspend fun revokeDevice(id: String) { record("revoke:$id"); voidResult.getOrThrow() }
    override suspend fun users(): List<UserDto> { record("users"); return usersResult }
    override suspend fun updateProfile(body: JsonObject): UserDto {
        record("updateProfile"); profileBodies += body
        return profileHandler?.invoke(body) ?: Make.user(Make.ME, body["display_name"]?.jsonPrimitive?.contentOrNull ?: "Moi")
    }

    override suspend fun deleteMe(password: String) { record("deleteMe"); deleteMePasswords += password; deleteMeResult.getOrThrow() }

    override suspend fun acceptTerms() { record("acceptTerms"); voidResult.getOrThrow() }
    /** Runs inside `blockUser`, before its answer (a sync landing meanwhile). */
    var blockHook: () -> Unit = {}
    override suspend fun blockUser(id: String) { record("block:$id"); blockHook(); voidResult.getOrThrow() }
    override suspend fun unblockUser(id: String) { record("unblock:$id"); voidResult.getOrThrow() }
    val reportReasons = mutableListOf<String?>()
    override suspend fun reportMessage(id: String, reason: String?) { record("report:$id"); reportReasons += reason; voidResult.getOrThrow() }

    override suspend fun sync(since: Long): SyncResponse {
        record("sync:$since")
        val next = synchronized(this) {
            syncSinces += since
            syncResults.removeFirstOrNull() ?: Result.success(SyncResponse(cursor = maxOf(since, 1)))
        }
        syncInFlight?.invoke(since)
        return next.getOrThrow()
    }

    override suspend fun createConversation(body: JsonObject): ConversationWithMembers {
        record("create"); createBodies += body
        return createResult.getOrThrow()
    }
    override suspend fun updateConversation(id: String, body: JsonObject): ConversationDto {
        record("updateConversation:$id"); conversationBodies += id to body
        return conversationHandler?.invoke(id, body) ?: Make.conversation(id, title = body["title"]?.jsonPrimitive?.contentOrNull ?: "Groupe")
    }
    override suspend fun publicConversations(): PublicConversationsResponse {
        record("publicConversations")
        publicConversationsInFlight?.invoke()
        val groups = (synchronized(this) { publicConversationsResults.removeFirstOrNull() } ?: publicConversationsResult).getOrThrow()
        return PublicConversationsResponse(groups, publicListedAt)
    }
    override suspend fun markPublicGroupsSeen(listedAt: String?) {
        synchronized(this) { publicGroupsSeenAt += listedAt }
        record("publicGroupsSeen")
        publicGroupsSeenResult.getOrThrow()
    }
    override suspend fun joinConversation(id: String): ConversationWithMembers { record("join:$id"); return joinResult.getOrThrow() }
    override suspend fun addMember(conversationId: String, userId: String) { record("add:$userId"); voidResult.getOrThrow() }
    override suspend fun removeMember(conversationId: String, userId: String) { record("remove:$userId"); voidResult.getOrThrow() }
    override suspend fun setMemberRole(conversationId: String, userId: String, role: String) { record("role:$userId:$role"); rolesResult.getOrThrow() }
    override suspend fun transferOwner(conversationId: String, userId: String) { record("owner:$userId"); rolesResult.getOrThrow() }
    override suspend fun mute(conversationId: String, until: Instant?) { record("mute"); voidResult.getOrThrow() }
    override suspend fun sendMessage(conversationId: String, body: JsonObject): MessageDto {
        val request = SentMessage.of(conversationId, body)
        record("send:${request.clientId}"); sent += request
        return (sendHandler ?: throw unscripted)(request)
    }
    override suspend fun editMessage(id: String, body: String): MessageDto { record("edit:$id"); return messageResult.getOrThrow() }
    override suspend fun deleteMessage(id: String): MessageDto { record("delete:$id"); return messageResult.getOrThrow() }
    override suspend fun sendPoll(conversationId: String, body: kotlinx.serialization.json.JsonObject): MessageDto {
        record("poll:$conversationId"); return messageResult.getOrThrow()
    }
    override suspend fun votePoll(messageId: String, optionIds: List<String>): MessageDto {
        record("vote:$messageId:${optionIds.joinToString(",")}"); return messageResult.getOrThrow()
    }
    override suspend fun addPollOption(messageId: String, text: String): MessageDto { record("pollOption:$messageId:$text"); return messageResult.getOrThrow() }
    override suspend fun closePoll(messageId: String): MessageDto { record("closePoll:$messageId"); return messageResult.getOrThrow() }
    override suspend fun markRead(conversationId: String, seq: Long): Long {
        record("read:$conversationId:$seq"); reads += conversationId to seq
        return readHandler?.invoke(conversationId, seq) ?: seq
    }
    override suspend fun markUnread(conversationId: String) { record("unread:$conversationId"); unreadResult.getOrThrow() }
    override suspend fun setNickname(conversationId: String, nickname: String?, title: String?) {
        record("nickname:$conversationId:$nickname:$title"); voidResult.getOrThrow()
    }
    override suspend fun setReaction(messageId: String, emoji: String) { record("react:$messageId:$emoji"); voidResult.getOrThrow() }
    override suspend fun unsetReaction(messageId: String, emoji: String) { record("unreact:$messageId:$emoji"); voidResult.getOrThrow() }
    override suspend fun gifsTrending(page: Int): GifPage {
        record("gifs:trending:$page")
        return gifPages["trending:$page"] ?: throw unscripted
    }

    override suspend fun gifsSearch(query: String, page: Int): GifPage {
        record("gifs:search:$query:$page")
        return gifPages["search:$query:$page"] ?: throw unscripted
    }

    override suspend fun uploadGif(gifId: String): UploadResponse {
        record("upload:gif:$gifId")
        return (gifUploadHandler ?: throw unscripted)(gifId)
    }
    override suspend fun uploadMedia(file: ByteArray, purpose: MediaPurpose, attachment: FileDto?, progress: (com.riento.bije.kit.presentation.UploadProgress) -> Unit): UploadResponse {
        record("upload:${purpose.wire}")
        uploadAttachments += attachment
        val handler = uploadHandler ?: throw unscripted
        progress(com.riento.bije.kit.presentation.UploadProgress(1, 2))
        val result = handler(file, purpose)
        progress(com.riento.bije.kit.presentation.UploadProgress(2, 2))
        return result
    }
    override suspend fun uploadVideo(video: java.io.File, poster: ByteArray?, progress: (com.riento.bije.kit.presentation.UploadProgress) -> Unit): UploadResponse {
        record("upload:video")
        val handler = videoUploadHandler ?: throw unscripted
        progress(com.riento.bije.kit.presentation.UploadProgress(1, 2))
        val result = handler(video.readBytes(), poster)
        progress(com.riento.bije.kit.presentation.UploadProgress(2, 2))
        return result
    }
    override suspend fun summary(conversationId: String): SummaryResponse { record("summary"); return summaryResult.getOrThrow() }
    override suspend fun history(conversationId: String, before: Long, limit: Int): MessagesPage {
        record("history:$conversationId:$before"); historyCalls += conversationId to before
        historyHandler?.let { return it(conversationId, before, limit) }
        return historyResult.getOrThrow()
    }
    override suspend fun quickReactions(): QuickReactionsResponse {
        record("quickReactions")
        return synchronized(this) { quickReactionsResults.removeFirstOrNull() }?.getOrThrow() ?: QuickReactionsResponse()
    }
    override suspend fun setQuickReactions(emojis: List<String>?) { record("setQuickReactions:$emojis"); voidResult.getOrThrow() }
    override suspend fun setQuickReactions(emojis: List<String>?, conversationId: String) { record("setQuickReactions:$conversationId:$emojis"); voidResult.getOrThrow() }
    override suspend fun setGroupQuickReactions(emojis: List<String>?, conversationId: String): ConversationDto {
        record("setGroupQuickReactions:$conversationId:$emojis")
        return groupQuickReactionsHandler?.invoke(conversationId, emojis) ?: Make.conversation(conversationId).copy(quickReactions = emojis)
    }
    override suspend fun leaderboard(conversationId: String): LeaderboardResponse { record("leaderboard"); return leaderboardResult.getOrThrow() }
    override suspend fun myStats(period: StatsPeriod): MyStatsResponse { record("stats:${period.wire}"); return myStatsResult.getOrThrow() }
    override suspend fun aiMemory(conversationId: String): AiMemoryResponse { record("aiMemory:$conversationId"); return aiMemoryResult.getOrThrow() }
    private fun bijouCall(name: String, id: String?, body: JsonObject? = null): BijouDto {
        record(if (id == null) "bijou:$name" else "bijou:$name:$id")
        body?.let { bijouBodies += name to it }
        return bijouAction?.invoke(name, id) ?: bijouResult.getOrThrow()
    }

    override suspend fun bijoux(whenParam: String, before: String?): BijouPage {
        record("bijoux:$whenParam:${before ?: ""}")
        return (bijouxHandler ?: throw unscripted)(whenParam, before)
    }
    override suspend fun bijou(id: String): BijouDto { record("bijou:get:$id"); return (bijouHandler ?: throw unscripted)(id) }
    override suspend fun conversationBijoux(conversationId: String): List<BijouDto> {
        record("conversationBijoux:$conversationId")
        return (conversationBijouxHandler ?: throw unscripted)(conversationId)
    }
    override suspend fun createBijou(body: JsonObject): BijouDto = bijouCall("create", null, body)
    override suspend fun updateBijou(id: String, body: JsonObject): BijouDto = bijouCall("update", id, body)
    override suspend fun respondBijou(id: String, status: String): BijouDto = bijouCall("respond:$status", id)
    override suspend fun inviteToBijou(id: String, userIds: List<String>): BijouDto =
        bijouCall("invite", id, kotlinx.serialization.json.buildJsonObject { put("count", kotlinx.serialization.json.JsonPrimitive(userIds.size)) })
    override suspend fun uninviteFromBijou(id: String, userId: String): BijouDto = bijouCall("uninvite:$userId", id)
    override suspend fun shareBijou(id: String, conversationId: String, clientId: String, inviteMembers: Boolean?): MessageDto {
        record("bijou:share:$id:$conversationId:$clientId:$inviteMembers"); return shareResult.getOrThrow()
    }
    override suspend fun cancelBijou(id: String): BijouDto = bijouCall("cancel", id)
    override suspend fun bijouSuggestions(): List<BijouSuggestionDto> { record("suggestions"); return suggestionsResult.getOrThrow() }
    override suspend fun dismissBijouSuggestion(id: String) { record("dismissSuggestion:$id"); dismissSuggestionResult.getOrThrow() }
    override suspend fun calendarFeed(): CalendarFeedDto { record("calendarFeed"); return calendarFeedResult.getOrThrow() }
    override suspend fun resetCalendarFeed(): CalendarFeedDto { record("calendarFeed:reset"); return calendarFeedResult.getOrThrow() }

    override suspend fun commands(): List<SlashCommand> = commandsResult.getOrThrow()
    override suspend fun bijouDraft(text: String): BijouDraftDto { record("bijouDraft:$text"); return bijouDraftResult.getOrThrow() }
    override suspend fun createReminder(conversationId: String, clientId: String, text: String, replyToId: String?): ReminderDto {
        record("reminder:$conversationId:$text:$replyToId")
        return (reminderHandler ?: throw unscripted)(conversationId, clientId, text, replyToId)
    }
    override suspend fun myReminders(): List<ReminderDto> { record("myReminders"); return myRemindersResult.getOrThrow() }
    override suspend fun deleteReminder(id: String) { record("deleteReminder:$id"); deleteReminderResult.getOrThrow() }
    override suspend fun createInvite(uses: Int, days: Int?): InviteDto {
        record("createInvite:$uses:${days ?: "default"}")
        return (createInviteHandler ?: throw unscripted)(uses)
    }
    override suspend fun invites(): List<InviteDto> { record("invites"); return invitesResult.getOrThrow() }
    override suspend fun revokeInvite(code: String) { record("revokeInvite:$code"); revokeInviteResult.getOrThrow() }

    override suspend fun settings(): SettingsDto {
        record("settings")
        return synchronized(this) { settingsResults.removeFirstOrNull() }?.getOrThrow() ?: serverSettings
    }
    override suspend fun updateSettings(body: JsonObject): SettingsDto {
        record("updateSettings:$body"); settingsBodies += body
        updateSettingsResult.getOrThrow()
        fun flag(key: String) = body[key]?.takeIf { key !in settingsPatchIgnores }?.jsonPrimitive?.booleanOrNull
        return synchronized(this) {
            serverSettings = serverSettings.copy(
                showOthersStyles = flag("show_others_styles") ?: serverSettings.showOthersStyles,
                autoSavePhotos = flag("auto_save_photos") ?: serverSettings.autoSavePhotos,
                autoSaveVideos = flag("auto_save_videos") ?: serverSettings.autoSaveVideos,
            )
            serverSettings
        }
    }
    override suspend fun updateConversationSettings(conversationId: String, body: JsonObject): SettingsDto {
        record("updateConversationSettings:$conversationId:$body"); conversationSettingsBodies += conversationId to body
        conversationSettingsGate?.await()
        updateSettingsResult.getOrThrow()
        // An absent field leaves my choice; `null` removes it.
        val field = body["show_others_styles"] ?: return serverSettings
        return synchronized(this) {
            serverSettings = serverSettings.withOthersStylesChoice(conversationId, field.jsonPrimitive.booleanOrNull)
            serverSettings
        }
    }
    override suspend fun setConversationAutoSave(conversationId: String, value: Boolean?) {
        record("autoSave:$conversationId:$value"); autoSaveCalls += conversationId to value
        autoSaveResult.getOrThrow()
        synchronized(this) {
            serverSettings = serverSettings.copy(
                autoSavePhotosOverrides = SavePhotos.withOverride(serverSettings.autoSavePhotosOverrides, conversationId, value),
            )
        }
    }
    override suspend fun shared(conversationId: String, tab: SharedTab, before: Long?, limit: Int): SharedPage {
        val key = "${tab.wire}:${before ?: "newest"}"
        record("shared:$conversationId:$key:$limit")
        return (sharedPages[key] ?: Result.failure(unscripted)).getOrThrow()
    }
    override suspend fun searchMessages(query: String, conversationId: String?, before: String?, limit: Int, includeBijoux: Boolean): SearchPage {
        record("search:$query:${conversationId ?: "all"}:${before ?: "newest"}:$limit" + if (includeBijoux) ":bijoux" else "")
        return (searchHandler ?: throw unscripted)(query, conversationId, before)
    }
    override suspend fun askAi(question: String, conversationId: String?): AskAnswer {
        record("ask:$question:${conversationId ?: "all"}")
        return (askHandler ?: throw unscripted)(question, conversationId)
    }
    override suspend fun translateMessage(id: String, lang: String?, locale: String?): PrivateTranslationDto {
        record("translate:$id:${lang ?: "device"}:${locale ?: "none"}")
        return (translateHandler ?: throw unscripted)(id, lang, locale)
    }
    override suspend fun translationLanguages(): List<TranslationLanguage> {
        record("translationLanguages")
        return translationLanguagesResult.getOrThrow()
    }
}

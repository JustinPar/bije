package com.riento.bije.kit.model

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** A field of a PATCH: left out, set, or removed with an explicit `null`. */
sealed interface Change<out T> {
    data object Unchanged : Change<Nothing>
    data class Set<T>(val value: T) : Change<T>
    data object Remove : Change<Nothing>
}

/**
 * What the Bijou form holds (docs/superpowers/specs/2026-10-20-bijoux-design.md). Texts are trimmed when sent; a
 * blank description or place is absent.
 */
data class BijouForm(
    val title: String,
    val startsAt: java.time.Instant,
    val endsAt: java.time.Instant? = null,
    val location: String? = null,
    val description: String? = null,
    val visibility: String = Visibility.PRIVATE,
    val guestsCanInvite: Boolean = false,
) {
    val trimmedTitle: String get() = title.trim()
    val trimmedLocation: String? get() = location?.trim()?.takeIf { it.isNotEmpty() }
    val trimmedDescription: String? get() = description?.trim()?.takeIf { it.isNotEmpty() }
}

/** `{"bubble_color","text_color","font"}` of `PATCH /users/me`. */
data class StyleBody(val bubbleColor: String, val textColor: String, val font: String)

/**
 * Request bodies (BijeKit `Requests.swift`), built as JSON objects so that "absent" and "null"
 * stay distinct: a null optional is left out unless the route reads `null` as "remove".
 */
object Requests {
    /** [acceptedTerms]: « J'accepte les conditions d'utilisation » ticked (#3); left out otherwise. */
    fun register(inviteCode: String, displayName: String, password: String, deviceName: String?, acceptedTerms: Boolean = false): JsonObject =
        buildJsonObject {
            put("invite_code", inviteCode)
            put("display_name", displayName)
            put("password", password)
            deviceName?.let { put("device_name", it) }
            if (acceptedTerms) put("accepted_terms", true)
        }

    /** `POST /messages/{id}/report` (#3): the reason trimmed, null when blank. */
    fun report(reason: String?): JsonObject = buildJsonObject {
        put("reason", reason?.trim()?.takeIf { it.isNotEmpty() })
    }

    fun login(displayName: String, password: String, deviceName: String?): JsonObject = buildJsonObject {
        put("display_name", displayName)
        put("password", password)
        deviceName?.let { put("device_name", it) }
    }

    /** `POST /devices/push-token` from Android: the Firebase registration token. */
    fun pushToken(fcmToken: String): JsonObject = buildJsonObject { put("fcm_token", fcmToken) }

    /**
     * `POST /devices/push-token` for the push relay (#13): the token, this account's X25519 public key and its id, and
     * `computes_badge` (the app adds up the unread of all its accounts, multi-server), sent only with a key (rule 5).
     */
    fun pushToken(fcmToken: String, key: com.riento.bije.kit.push.PushKey?): JsonObject = buildJsonObject {
        put("fcm_token", fcmToken)
        if (key != null) {
            put("computes_badge", true)
            put("push_key", key.publicKey)
            put("key_id", key.keyId)
        }
    }

    /** `PATCH /server/info` (server admin): only the fields given; [color] `null` inside [Change.Remove] clears it. */
    fun serverInfo(name: String? = null, shortName: String? = null, color: Change<String> = Change.Unchanged): JsonObject = buildJsonObject {
        name?.let { put("name", it.trim()) }
        shortName?.let { put("short_name", it.trim()) }
        when (color) {
            is Change.Set -> put("color", color.value)
            Change.Remove -> put("color", JsonNull)
            Change.Unchanged -> Unit
        }
    }

    /** `PUT /server/icon`: the logo sent first by `POST /media` `purpose=avatar`. */
    fun serverIcon(mediaId: String): JsonObject = buildJsonObject { put("media_id", mediaId) }

    /** `PATCH /conversations/{id}` (group admins): the AI memory switch; the backfill is sent only when switching on. */
    fun aiMemory(enabled: Boolean, backfill: Boolean): JsonObject = buildJsonObject {
        put("ai_memory_enabled", enabled)
        if (enabled && backfill) put("ai_memory_backfill", true)
    }

    /** `PATCH /conversations/{id}`: hide the conversation from external AI agents (group admins, or either side of a direct one). */
    fun agentsBlocked(blocked: Boolean): JsonObject = buildJsonObject { put("agents_blocked", blocked) }

    /** `PUT /conversations/{id}/nickname` (#261): the full state of both fields; null or empty removes. */
    fun nickname(nickname: String?, title: String?): JsonObject = buildJsonObject {
        put("nickname", nickname)
        put("title", title)
    }

    /** `DELETE /users/me`: the password confirms the deletion. */
    fun deleteAccount(password: String): JsonObject = buildJsonObject { put("password", password) }

    fun updateProfile(
        displayName: String? = null,
        avatar: Change<String> = Change.Unchanged,
        style: Change<StyleBody> = Change.Unchanged,
    ): JsonObject = buildJsonObject {
        displayName?.let { put("display_name", it) }
        change("avatar_media_id", avatar) { JsonPrimitive(it) }
        change("message_style", style) {
            buildJsonObject {
                put("bubble_color", it.bubbleColor)
                put("text_color", it.textColor)
                put("font", it.font)
            }
        }
    }

    /** [visibility] (groups, #15): left out when null, which the server reads as private. */
    fun createConversation(kind: String, title: String?, memberIds: List<String>, visibility: String? = null): JsonObject =
        buildJsonObject {
            put("kind", kind)
            title?.let { put("title", it) }
            put("member_ids", strings(memberIds))
            visibility?.let { put("visibility", it) }
        }

    /**
     * `PATCH /conversations/{id}` (group admins): rename, group photo or emoji, description, AI instructions and visibility
     * (the owner only). Photo and emoji exclude each other: the server removes one when the other is set.
     */
    fun updateConversation(
        title: String? = null,
        avatar: Change<String> = Change.Unchanged,
        emoji: Change<String> = Change.Unchanged,
        description: Change<String> = Change.Unchanged,
        aiInstructions: Change<String> = Change.Unchanged,
        visibility: String? = null,
    ): JsonObject = buildJsonObject {
        title?.let { put("title", it) }
        change("avatar_media_id", avatar) { JsonPrimitive(it) }
        change("avatar_emoji", emoji) { JsonPrimitive(it) }
        change("description", description) { JsonPrimitive(it) }
        change("ai_instructions", aiInstructions) { JsonPrimitive(it) }
        visibility?.let { put("visibility", it) }
    }

    fun addMember(userId: String): JsonObject = buildJsonObject { put("user_id", userId) }

    /** `PATCH /conversations/{id}/members/{user_id}` (group admins): "admin" or "member". */
    fun memberRole(role: String): JsonObject = buildJsonObject { put("role", role) }

    /** `PUT /conversations/{id}/owner` (the owner): the member who becomes owner. */
    fun transferOwner(userId: String): JsonObject = buildJsonObject { put("user_id", userId) }

    /** `PATCH /conversations/{id}` carrying only the role of members added from now on ("admin" or "member"). */
    fun newMemberRole(role: String): JsonObject = buildJsonObject { put("new_member_role", role) }

    /** RFC 3339 instant, or null to unmute (empty body, as BijeKit sends it). */
    fun mute(mutedUntil: String?): JsonObject = buildJsonObject { mutedUntil?.let { put("muted_until", it) } }

    /** [locale]: the device's language (`fr`, `pt-BR`), read only by `/traduire` in reply without a language (2026-11-04). */
    fun sendMessage(clientId: String, kind: String, body: String?, mediaId: String?, replyToId: String?, locale: String? = null): JsonObject =
        buildJsonObject {
            put("client_id", clientId)
            put("kind", kind)
            body?.let { put("body", it) }
            mediaId?.let { put("media_id", it) }
            replyToId?.let { put("reply_to_id", it) }
            locale?.let { put("locale", it) }
        }

    fun editMessage(body: String): JsonObject = buildJsonObject { put("body", body) }

    /** A poll send (docs/superpowers/specs/2026-10-17-polls-design.md); [closesAt] RFC 3339, null: never. */
    fun sendPoll(
        clientId: String, question: String, options: List<String>, multiple: Boolean, anonymous: Boolean, allowAdd: Boolean,
        closesAt: String?,
    ): JsonObject = buildJsonObject {
        put("client_id", clientId)
        put("kind", "poll")
        put("poll", buildJsonObject {
            put("question", question)
            put("options", strings(options))
            put("multiple", multiple)
            put("anonymous", anonymous)
            put("allow_add", allowAdd)
            put("closes_at", closesAt?.let(::JsonPrimitive) ?: JsonNull)
        })
    }

    fun votePoll(optionIds: List<String>): JsonObject = buildJsonObject { put("option_ids", strings(optionIds)) }

    fun addPollOption(text: String): JsonObject = buildJsonObject { put("text", text) }

    fun read(seq: Long): JsonObject = buildJsonObject { put("seq", seq) }

    /**
     * `POST /bijoux`. [clientId] makes every send of the same form one Bijou (a double tap, a retry); the card goes in
     * [originConversationId]; [inviteOriginMembers] also invites its humans.
     */
    fun createBijou(
        clientId: String, form: BijouForm, bannerMediaId: String?, originConversationId: String?, inviteUserIds: List<String>,
        inviteOriginMembers: Boolean, suggestionId: String?,
    ): JsonObject = buildJsonObject {
        put("client_id", clientId)
        put("title", form.trimmedTitle)
        form.trimmedDescription?.let { put("description", it) }
        form.trimmedLocation?.let { put("location", it) }
        put("starts_at", Timestamp.format(form.startsAt))
        form.endsAt?.let { put("ends_at", Timestamp.format(it)) }
        bannerMediaId?.let { put("banner_media_id", it) }
        put("visibility", form.visibility)
        put("guests_can_invite", form.guestsCanInvite)
        originConversationId?.let { put("origin_conversation_id", it) }
        put("invite_user_ids", strings(inviteUserIds))
        put("invite_origin_members", inviteOriginMembers)
        suggestionId?.let { put("suggestion_id", it) }
    }

    /**
     * `PATCH /bijoux/{id}` with only what differs from [original] (a new start or place posts a line in the discussion
     * and notifies, so an untouched one is never sent); null clears the description, the place and the end.
     */
    fun updateBijou(original: BijouDto, form: BijouForm, banner: Change<String> = Change.Unchanged): JsonObject = buildJsonObject {
        if (form.trimmedTitle != original.title) put("title", form.trimmedTitle)
        if (form.trimmedDescription != original.description) put("description", form.trimmedDescription?.let(::JsonPrimitive) ?: JsonNull)
        if (form.trimmedLocation != original.location) put("location", form.trimmedLocation?.let(::JsonPrimitive) ?: JsonNull)
        if (form.startsAt != original.startsAt) put("starts_at", Timestamp.format(form.startsAt))
        if (form.endsAt != original.endsAt) put("ends_at", form.endsAt?.let { JsonPrimitive(Timestamp.format(it)) } ?: JsonNull)
        change("banner_media_id", banner) { JsonPrimitive(it) }
        if (form.visibility != original.visibility) put("visibility", form.visibility)
        if (form.guestsCanInvite != original.guestsCanInvite) put("guests_can_invite", form.guestsCanInvite)
    }

    /** `PUT /bijoux/{id}/response`: going, maybe or declined. */
    fun respondBijou(status: String): JsonObject = buildJsonObject { put("status", status) }

    /** `POST /bijoux/{id}/invitations`: at most 200 ids per call. */
    fun inviteToBijou(userIds: List<String>): JsonObject = buildJsonObject { put("user_ids", strings(userIds)) }

    /** `POST /bijoux/{id}/share`; [inviteMembers] (a private Bijou only) also invites the humans of the conversation. */
    fun shareBijou(conversationId: String, clientId: String, inviteMembers: Boolean?): JsonObject = buildJsonObject {
        put("conversation_id", conversationId)
        put("client_id", clientId)
        inviteMembers?.let { put("invite_members", it) }
    }

    /** `POST /conversations/{id}/reminders` (#285): the composer's text as typed, the quoted message or null. */
    fun createReminder(clientId: String, text: String, replyToId: String?): JsonObject = buildJsonObject {
        put("client_id", clientId)
        put("text", text)
        put("reply_to_id", replyToId?.let(::JsonPrimitive) ?: JsonNull)
    }

    /** `POST /invites`: [uses] sign-ups (1 to 20); [days] (1 to 30) left out for the server's 7 days. */
    fun createInvite(uses: Int, days: Int? = null): JsonObject = buildJsonObject {
        put("uses", uses)
        days?.let { put("days", it) }
    }

    /** `POST /commands/bijou-draft` (#319): the composer's whole text. */
    fun bijouDraft(text: String): JsonObject = buildJsonObject { put("text", text) }

    /**
     * `POST /messages/{id}/translation`: [lang] a code of the list (null: the device's language), [locale] the device's
     * (`fr-FR`), the server's fallback.
     */
    fun privateTranslation(lang: String?, locale: String?): JsonObject = buildJsonObject {
        put("lang", lang?.let(::JsonPrimitive) ?: JsonNull)
        put("locale", locale?.let(::JsonPrimitive) ?: JsonNull)
    }

    /** `POST /search/ask`: the question, about one conversation or, null, all of mine. */
    fun askAi(question: String, conversationId: String?): JsonObject = buildJsonObject {
        put("question", question)
        put("conversation_id", conversationId?.let(::JsonPrimitive) ?: JsonNull)
    }

    /** `PUT /quick-reactions` and `PUT /conversations/{id}/quick-reactions`: null removes the list. */
    fun quickReactions(emojis: List<String>?): JsonObject = buildJsonObject { put("emojis", emojis?.let(::strings) ?: JsonNull) }

    /** `PATCH /conversations/{id}` carrying only the group's quick reactions; null removes them. */
    fun groupQuickReactions(emojis: List<String>?): JsonObject =
        buildJsonObject { put("quick_reactions", emojis?.let(::strings) ?: JsonNull) }

    /** `PATCH /settings` carrying only the settings to change (null leaves one out). */
    fun settings(showOthersStyles: Boolean? = null, autoSavePhotos: Boolean? = null, autoSaveVideos: Boolean? = null): JsonObject = buildJsonObject {
        showOthersStyles?.let { put("show_others_styles", it) }
        autoSavePhotos?.let { put("auto_save_photos", it) }
        autoSaveVideos?.let { put("auto_save_videos", it) }
    }

    /**
     * `PATCH /conversations/{id}/settings`: my choice for the conversation, always sent, as an absent
     * field would change nothing; `null` removes it (the general setting applies again).
     */
    fun conversationSettings(showOthersStyles: Boolean?): JsonObject = buildJsonObject {
        put("show_others_styles", if (showOthersStyles == null) JsonNull else JsonPrimitive(showOthersStyles))
    }

    /**
     * `PUT /conversations/{id}/auto-save-photos`: null (« comme le réglage du compte ») is written as an explicit
     * `null`, like [quickReactions] (a built object keeps it; `explicitNulls` only concerns encoded classes).
     */
    fun autoSavePhotos(value: Boolean?): JsonObject = buildJsonObject { put("auto_save_photos", value?.let(::JsonPrimitive) ?: JsonNull) }

    private fun strings(values: List<String>) = buildJsonArray { values.forEach { add(JsonPrimitive(it)) } }

    private fun <T> kotlinx.serialization.json.JsonObjectBuilder.change(key: String, change: Change<T>, encode: (T) -> JsonElement) {
        when (change) {
            Change.Unchanged -> Unit
            Change.Remove -> put(key, JsonNull)
            is Change.Set -> put(key, encode(change.value))
        }
    }
}

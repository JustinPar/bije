package com.riento.bije.kit.model

import com.riento.bije.kit.net.ServerFrame
import com.riento.bije.kit.net.SocketEvent
import com.riento.bije.kit.store.UserRecord
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.Duration
import java.time.Instant

/** Every example of `contract/fixtures/` decodes into the app's types (same cases as BijeKit's tests). */
class ContractFixturesTest {
    private val lea = "8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b"
    private val tom = "9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c"
    private val famille = "c0000000-0000-4000-8000-00000000000a"

    private val dir = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
    private fun text(name: String) = File(dir, "$name.json").readText()
    private inline fun <reified T> decode(name: String): T = BijeJson.decodeFromString(text(name))

    /** One decoder per fixture: a new fixture without an entry fails here. */
    private val decoders: Map<String, (String) -> Any?> = mapOf(
        "session" to { BijeJson.decodeFromString<SessionResponse>(it) },
        "devices" to { BijeJson.decodeFromString<DevicesResponse>(it) },
        "users" to { BijeJson.decodeFromString<UsersResponse>(it) },
        "user" to { BijeJson.decodeFromString<UserDto>(it) },
        "upload" to { BijeJson.decodeFromString<UploadResponse>(it) },
        "upload_voice" to { BijeJson.decodeFromString<UploadResponse>(it) },
        "upload_file" to { BijeJson.decodeFromString<UploadResponse>(it) },
        "upload_gif" to { BijeJson.decodeFromString<UploadResponse>(it) },
        "upload_video" to { BijeJson.decodeFromString<UploadResponse>(it) },
        "conversation_with_members" to { BijeJson.decodeFromString<ConversationWithMembers>(it) },
        "conversation" to { BijeJson.decodeFromString<ConversationDto>(it) },
        "public_conversations" to { BijeJson.decodeFromString<PublicConversationsResponse>(it) },
        "message" to { BijeJson.decodeFromString<MessageDto>(it) },
        "voice_message_pending" to { BijeJson.decodeFromString<MessageDto>(it) },
        "voice_message" to { BijeJson.decodeFromString<MessageDto>(it) },
        "file_message" to { BijeJson.decodeFromString<MessageDto>(it) },
        "video_message" to { BijeJson.decodeFromString<MessageDto>(it) },
        "gif_message" to { BijeJson.decodeFromString<MessageDto>(it) },
        "poll_message" to { BijeJson.decodeFromString<MessageDto>(it) },
        "translated_message" to { BijeJson.decodeFromString<MessageDto>(it) },
        "private_translation" to { BijeJson.decodeFromString<PrivateTranslationDto>(it) },
        "translation_languages" to { BijeJson.decodeFromString<List<TranslationLanguage>>(it) },
        "poll_message_anonymous" to { BijeJson.decodeFromString<MessageDto>(it) },
        "messages_page" to { BijeJson.decodeFromString<MessagesPage>(it) },
        "read" to { BijeJson.decodeFromString<ReadResponse>(it) },
        "summary" to { BijeJson.decodeFromString<SummaryResponse>(it) },
        "quick_reactions" to { BijeJson.decodeFromString<QuickReactionsResponse>(it) },
        "leaderboard" to { BijeJson.decodeFromString<LeaderboardResponse>(it) },
        "my_stats" to { BijeJson.decodeFromString<MyStatsResponse>(it) },
        "settings" to { BijeJson.decodeFromString<SettingsDto>(it) },
        "shared_page" to { BijeJson.decodeFromString<SharedPage>(it) },
        "search_page" to { BijeJson.decodeFromString<SearchPage>(it) },
        "search_ask" to { BijeJson.decodeFromString<AskAnswer>(it) },
        "ai_memory" to { BijeJson.decodeFromString<AiMemoryResponse>(it) },
        "gif_search" to { BijeJson.decodeFromString<GifPage>(it) },
        "sync_snapshot" to { BijeJson.decodeFromString<SyncResponse>(it) },
        "sync_events" to { BijeJson.decodeFromString<SyncResponse>(it) },
        "ws_frames" to { Json.parseToJsonElement(it).jsonArray.map { f -> ServerFrame.decode(f.toString()) } },
        "error" to { BijeJson.decodeFromString<ErrorEnvelope>(it) },
        // Cookie session of the web client: the Android app uses the token routes.
        "web_session" to { _: String -> null },
        // Web Push key of the web client (#70): Android pushes through FCM.
        "web_push_key" to { _: String -> null },
        "bijou" to { BijeJson.decodeFromString<BijouDto>(it) },
        "bijoux_page" to { BijeJson.decodeFromString<BijouPage>(it) },
        "conversation_bijoux" to { BijeJson.decodeFromString<ConversationBijouxResponse>(it) },
        "calendar_feed" to { BijeJson.decodeFromString<CalendarFeedDto>(it) },
        "commands" to { BijeJson.decodeFromString<List<SlashCommand>>(it) },
        "bijou_message" to { BijeJson.decodeFromString<MessageDto>(it) },
        "bijou_message_hidden" to { BijeJson.decodeFromString<MessageDto>(it) },
        "bijou_suggestion" to { BijeJson.decodeFromString<BijouSuggestionsResponse>(it) },
        "bijou_draft" to { BijeJson.decodeFromString<BijouDraftDto>(it) },
        "reminder" to { BijeJson.decodeFromString<ReminderDto>(it) },
        "reminders" to { BijeJson.decodeFromString<List<ReminderDto>>(it) },
        "invite" to { BijeJson.decodeFromString<InviteDto>(it) },
        "invite_list" to { BijeJson.decodeFromString<InvitesResponse>(it) },
        // A new server's state, read by the web only: the apps send the setup code as an invite code.
        "auth_setup" to { _: String -> null },
        // The server's AI, chosen on the web only for now (https://github.com/JustinPar/bije/issues/33).
        "server_ai" to { _: String -> null },
        "server_ai_test" to { _: String -> null },
        "server_info" to { BijeJson.decodeFromString<ServerInfoDto>(it) },
        "invite_info" to { BijeJson.decodeFromString<InviteInfoDto>(it) },
    )

    /** `GET /server/info` (multi-server) and `MeDto.server_admin` in `/users/me` and the session. */
    @Test
    fun serverInfoAndAdminRight() {
        val info = decode<ServerInfoDto>("server_info")
        assertEquals("Asso du quartier", info.name)
        assertEquals("Asso", info.shortName)
        assertEquals("#7c3aed", info.color)
        assertTrue(info.iconUrl!!.contains("/server/icon?v="))
        assertTrue(decode<MeDto>("user").serverAdmin)
        assertTrue(decode<SessionResponse>("session").user.serverAdmin)
    }

    /** « Rejoindre »: `GET /auth/invite/{code}` (rule 11). */
    @Test
    fun inviteInfoNamesWhoInvites() {
        val info = decode<InviteInfoDto>("invite_info")
        assertTrue(info.valid)
        assertEquals("Léa", info.inviterName)
    }

    @Test
    fun everyFixtureDecodes() {
        val names = dir.listFiles { f -> f.extension == "json" }!!.map { it.nameWithoutExtension }.sorted()
        assertTrue(names.contains("session"))
        for (name in names) {
            val decoder = decoders[name] ?: throw AssertionError("no decoder for contract fixture $name")
            decoder(text(name))
        }
    }

    /** `GET /conversations/{id}/bijoux` (spec 2026-11-20-conversation-bijoux-design.md): the Bijoux born in Famille. */
    @Test
    fun conversationBijoux() {
        val bijoux = decode<ConversationBijouxResponse>("conversation_bijoux").bijoux
        assertEquals(1, bijoux.size)
        assertEquals("Les 30 ans de Rob", bijoux.first().title)
        assertEquals(famille, bijoux.first().originConversationId)
        assertEquals(BijouStatus.GOING, bijoux.first().myStatus)
    }

    @Test
    fun aiMemory() {
        val memory = decode<AiMemoryResponse>("ai_memory")
        assertTrue(memory.enabled)
        assertEquals(AiMemoryBackfill(1200, 2000), memory.backfill)
        assertEquals(tom, memory.people.first().userId)
        assertEquals("Tom est végétarien et n'aime pas la coriandre.", memory.people.first().items.first().text)
        assertEquals(1, memory.topics.size)
        assertEquals(1, memory.dynamics.size)
        assertEquals(false, decode<ConversationDto>("conversation").aiMemoryEnabled)
    }

    @Test
    fun timestampsWithAnyFractionLength() {
        val base = Timestamp.parse("2026-09-30T14:03:22Z")!!
        assertEquals(Duration.ofNanos(123_456_000), Duration.between(base, Timestamp.parse("2026-09-30T14:03:22.123456Z")))
        assertEquals(Duration.ofMillis(500), Duration.between(base, Timestamp.parse("2026-09-30T14:03:22.5Z")))
        assertNull(Timestamp.parse("30/09/2026"))
        assertEquals("2026-09-30T14:03:22Z", Timestamp.format(base))
    }

    @Test
    fun sessionResponse() {
        val session = decode<SessionResponse>("session")
        assertEquals(64, session.token.length)
        assertEquals("Léa", session.user.displayName)
        assertNull(session.user.avatarMediaId)
        assertEquals("0c9e8d7f-6a5b-4c3d-8e2f-1a0b9c8d7e6f", session.deviceId)
    }

    @Test
    fun snapshot() {
        val response = decode<SyncResponse>("sync_snapshot")
        assertEquals(57L, response.cursor)
        assertFalse(response.hasMore)
        assertTrue(response.events.isEmpty())
        val snapshot = response.snapshot!!
        assertEquals("bot", snapshot.users.first().kind)
        assertEquals(BotUser.ID, snapshot.users.first().id)
        assertEquals(listOf("group", "direct"), snapshot.conversations.map { it.kind })
        assertNull(snapshot.conversations[1].title)
        assertEquals(Timestamp.parse("2026-10-01T10:00:00Z"), snapshot.members[1].mutedUntil)
        assertEquals("a0000000-0000-4000-8000-000000000001", snapshot.messages[1].replyToId)
        assertEquals("image", snapshot.messages[1].kind)
        assertNotNull(snapshot.messages[1].editedAt)
        assertEquals("", snapshot.messages[2].body)
        assertNotNull(snapshot.messages[2].deletedAt)
        assertNull(snapshot.messages[2].clientId)
        assertEquals("👍", snapshot.reactions.first().emoji)
        assertEquals("rounded", snapshot.users[1].font)
        assertEquals(listOf("👍", "🎉"), snapshot.conversations[0].quickReactions)
        assertEquals(tom, snapshot.conversations[0].kingUserId)
        assertNull(snapshot.conversations[1].kingUserId)
        assertEquals(lea, snapshot.conversations[0].ownerUserId)
        assertEquals("admin", snapshot.conversations[0].newMemberRole)
        assertNull("a direct conversation has no owner", snapshot.conversations[1].ownerUserId)
        assertNull(snapshot.conversations[1].newMemberRole)
    }

    @Test
    fun everyEventType() {
        val response = decode<SyncResponse>("sync_events")
        assertNull(response.snapshot)
        assertTrue(response.hasMore)
        assertEquals(118L, response.cursor)
        assertEquals(
            listOf(
                "message.new", "message.updated", "reaction.set", "reaction.unset", "read.updated",
                "conversation.updated", "member.added", "conversation.updated", "member.updated",
                "member.removed", "user.updated", "ai_memory.changed", "quick_reactions.changed", "settings.changed",
                "poll.voted", "bijou.changed", "bijou_suggestion.changed", "public_groups.changed", "server.updated",
            ),
            response.events.map { it.type },
        )
        val e = response.events.map { it.payload }
        assertEquals(3L, (e[0] as EventPayload.MessageNew).message.seq)
        assertEquals("👨‍👩‍👧", (e[2] as EventPayload.ReactionSet).reaction.emoji)
        assertEquals(3L, (e[4] as EventPayload.ReadUpdated).read.seq)
        assertNull((e[5] as EventPayload.ConversationUpdated).bundle.members)
        assertEquals(tom, (e[5] as EventPayload.ConversationUpdated).bundle.conversation.ownerUserId)
        val bundle = (e[7] as EventPayload.ConversationUpdated).bundle
        assertEquals(1, bundle.members?.size)
        assertEquals(emptyList<MessageDto>(), bundle.messages)
        assertEquals("Léa", (e[6] as EventPayload.MemberAdded).added.user.displayName)
        assertEquals(tom, (e[9] as EventPayload.MemberRemoved).removed.userId)
        assertEquals("Thomas", (e[10] as EventPayload.UserUpdated).user.displayName)
        assertNull(response.events[10].conversationId)
        assertEquals("ai_memory.changed", response.events[11].type)
        assertEquals(EventPayload.AiMemoryChanged(famille), e[11])
        assertEquals(EventPayload.QuickReactionsChanged, e[12])
        assertEquals(EventPayload.SettingsChanged, e[13])
        assertNull(response.events[13].conversationId)
        val voted = (e[14] as EventPayload.PollVoted).voted
        assertEquals(1, voted.optionIds.size)
        assertNull("poll.voted is private, sent to the voter only", response.events[14].conversationId)
        assertEquals(EventPayload.BijouChanged("b0000000-0000-4000-8000-000000000001"), e[15])
        assertEquals(EventPayload.BijouSuggestionChanged(famille), e[16])
        assertEquals(EventPayload.PublicGroupsChanged, e[17])
        assertNull(response.events[15].conversationId)
    }

    @Test
    fun unknownEventTypeAndKeysAreKept() {
        val json = """
            {"events":[{"id":7,"conversation_id":null,"type":"server.future_thing","payload":{"anything":true},
            "created_at":"2026-09-30T14:10:00Z","future_key":1}],"snapshot":null,"cursor":7,"has_more":false,"later":[]}
        """
        val response = BijeJson.decodeFromString<SyncResponse>(json)
        assertEquals(EventPayload.Unknown("server.future_thing"), response.events.first().payload)
    }

    /** Reminders (#285) and the `/bijou` draft (#319). */
    @Test
    fun invites() {
        val invite = decode<InviteDto>("invite")
        assertEquals("9f86d081884c7d65", invite.code)
        assertEquals("https://bije.example.org/invite/9f86d081884c7d65", invite.link)
        assertEquals(10, invite.usesLeft)
        assertEquals(Instant.parse("2027-01-03T09:15:00.123456Z"), invite.expiresAt)
        assertEquals(Instant.parse("2026-12-27T09:15:00.123456Z"), invite.createdAt)
        val list = decode<InvitesResponse>("invite_list").invites
        assertEquals(listOf(invite, invite.copy(code = "2c26b46b68ffc68f", link = "https://bije.example.org/invite/2c26b46b68ffc68f", usesLeft = 1,
            expiresAt = Instant.parse("2027-01-02T18:40:12Z"), createdAt = Instant.parse("2026-12-26T18:40:12Z"))), list)
    }

    @Test
    fun remindersAndBijouDraft() {
        val reminder = decode<ReminderDto>("reminder")
        assertEquals(ReminderDto.SHARED, reminder.kind)
        assertEquals(famille, reminder.conversationId)
        assertEquals(Instant.parse("2026-10-24T12:00:00Z"), reminder.dueAt)
        assertEquals("a0000000-0000-4000-8000-000000000001", reminder.replyToId)
        assertNull(reminder.messageId)
        val list = decode<List<ReminderDto>>("reminders")
        assertEquals(listOf(ReminderDto.SHARED, ReminderDto.PERSONAL, ReminderDto.QUOTED), list.map { it.kind })
        assertEquals("a0000000-0000-4000-8000-000000000005", list[2].messageId)
        val draft = decode<BijouDraftDto>("bijou_draft")
        assertEquals("Soirée chez Max", draft.title)
        assertEquals(Instant.parse("2026-10-24T19:00:00Z"), draft.startsAt)
        assertNull(BijeJson.decodeFromString<BijouDraftDto>("""{"title":"","starts_at":null}""").startsAt)
    }

    @Test
    fun otherResponses() {
        val devices = decode<DevicesResponse>("devices").devices
        assertEquals(listOf(true, false), devices.map { it.current })
        assertNull(devices[1].name)
        assertTrue(devices[0].hasPush)
        val summary = decode<SummaryResponse>("summary")
        assertEquals(18L, summary.unreadCount)
        assertEquals(41L, summary.fromSeq)
        assertEquals(2048, decode<UploadResponse>("upload").width)
        assertNull(decode<UploadResponse>("upload").durationMs)
        val voiceUpload = decode<UploadResponse>("upload_voice")
        assertEquals(42_000L, voiceUpload.durationMs)
        assertEquals("audio/mp4", voiceUpload.mime)
        assertEquals("sync_reset", decode<ErrorEnvelope>("error").error.code)
    }

    @Test
    fun profileConversationAndMessageAnswers() {
        assertEquals(listOf(BotUser.ID, "00000000-0000-4000-8000-000000000007", SystemUser.ID, lea, tom), decode<UsersResponse>("users").users.map { it.id })
        assertEquals("the system account bije_app (#213)", listOf("bije_app"), decode<UsersResponse>("users").users.filter { UserRecord.of(it).isSystem }.map { it.displayName })
        assertEquals("an AI persona is a bot like ia", listOf("ia", "venAIr"), decode<UsersResponse>("users").users.filter { it.kind == "bot" }.map { it.displayName })
        assertTrue(decode<UsersResponse>("users").users.none { it.deleted })
        val me = decode<UserDto>("user")
        assertFalse(me.deleted)
        assertEquals("#1E3A5F", me.bubbleColor)
        assertEquals("rounded", me.font)
        val created = decode<ConversationWithMembers>("conversation_with_members")
        assertEquals("Voisins", created.conversation.title)
        assertEquals(listOf("admin", "member"), created.members.map { it.role })
        assertEquals(lea, created.conversation.ownerUserId)
        assertEquals("member", created.conversation.newMemberRole)
        val conversation = decode<ConversationDto>("conversation")
        assertEquals(listOf("👍", "🎉"), conversation.quickReactions)
        assertEquals(lea, conversation.kingUserId)
        assertEquals("Les nouvelles de la famille", conversation.description)
        assertEquals("Réponds avec un emoji à la fin.", conversation.aiInstructions)
        assertEquals(lea, conversation.ownerUserId)
        assertEquals("member", conversation.newMemberRole)
        val message = decode<MessageDto>("message")
        assertEquals(4L, message.seq)
        assertNull(message.voice)
        val pending = decode<MessageDto>("voice_message_pending")
        assertEquals("voice", pending.kind)
        assertEquals("pending", pending.voice?.status)
        assertNull(pending.voice?.transcript)
        val voice = decode<MessageDto>("voice_message").voice!!
        assertEquals(90_000L, voice.durationMs)
        assertEquals("done", voice.status)
        assertNotNull(voice.transcript)
        assertNotNull(voice.summary)
        assertFalse(voice.audioExpired)
        assertEquals("a0000000-0000-4000-8000-000000000001", message.replyToId)
        assertEquals(4L, decode<ReadResponse>("read").seq)
        assertEquals(1, decode<MessagesPage>("messages_page").messages.size)
        assertNull(decode<MessagesPage>("messages_page").messages.first().linkPreview)
    }

    /** GIF messages (#13): `image` on the message, the search page, the upload of a GIF. */
    @Test
    fun gifMessageSearchAndUpload() {
        val message = decode<MessageDto>("gif_message")
        assertEquals("image", message.kind)
        assertEquals("", message.body)
        assertEquals("a0000000-0000-4000-8000-000000000005", message.replyToId)
        assertEquals(ImageDto("image/webp", 498, 280, animated = true), message.image)
        val upload = decode<UploadResponse>("upload_gif")
        assertEquals(message.mediaId, upload.id)
        assertEquals("image/webp", upload.mime)
        val page = decode<GifPage>("gif_search")
        assertTrue(page.hasNext)
        assertEquals(
            listOf(GifItem("chat-qui-danse-7Hx2", "Chat qui danse", 220, 124), GifItem("bravo-applaudissements-k3Lm", "Bravo", 200, 200)),
            page.items,
        )
        assertNull(decode<MessageDto>("message").image)
        val partial = BijeJson.decodeFromString<MessageDto>(
            """{"id":"m","conversation_id":"c","seq":1,"author_id":"a","kind":"image","created_at":"2026-09-30T15:00:00Z","image":{"mime":"image/jpeg","width":2048,"height":1536}}""",
        )
        assertEquals(ImageDto("image/jpeg", 2048, 1536, animated = false), partial.image)
    }

    /** File messages: `file` on the message, `file_name` on the upload; null everywhere else, absent from older servers. */

    /** `via_agent`: a message the author's AI agent sent; false when an older server leaves it out. */
    @Test
    fun viaAgentDecodesAndIsStored() {
        assertFalse(decode<MessageDto>("message").viaAgent)
        val sent = BijeJson.decodeFromString<MessageDto>(
            """{"id":"m","conversation_id":"c","seq":1,"author_id":"a","created_at":"2026-09-30T15:00:00Z","via_agent":true}""",
        )
        assertTrue(sent.viaAgent)
        assertTrue(com.riento.bije.kit.store.MessageRecord.of(sent).viaAgent)
        val old = BijeJson.decodeFromString<MessageDto>("""{"id":"m","conversation_id":"c","seq":1,"author_id":"a","created_at":"2026-09-30T15:00:00Z"}""")
        assertFalse(old.viaAgent)
    }

    /** `/traduire` (2026-11-04): `translation` on the message, null on the others, absent from older servers. */
    @Test
    fun translatedMessage() {
        val message = decode<MessageDto>("translated_message")
        assertEquals("See you Saturday?", message.body)
        assertEquals(TranslationDto(TranslationDto.OWN, "fr", "en", "🌐 Traduit du français", "On se voit samedi ?"), message.translation)
        assertEquals(message.translation, com.riento.bije.kit.store.MessageRecord.of(message).translation)
        assertNull(decode<MessageDto>("message").translation)
        val quoted = BijeJson.decodeFromString<MessageDto>(
            """{"id":"m","conversation_id":"c","seq":1,"author_id":"a","created_at":"2026-09-30T15:00:00Z",""" +
                """"translation":{"kind":"quoted","from":"es","to":"fr","label":"🌐 Traduction du message de Ana, de l'espagnol","original":null}}""",
        )
        assertEquals(TranslationDto.QUOTED, quoted.translation?.kind)
        assertNull(quoted.translation?.original)
        val old = BijeJson.decodeFromString<MessageDto>("""{"id":"m","conversation_id":"c","seq":1,"author_id":"a","created_at":"2026-09-30T15:00:00Z"}""")
        assertNull(old.translation)
    }

    /** « Traduire » (2026-11-07): the translation made for me alone, and the languages « Traduire en… » offers. */
    @Test
    fun privateTranslationAndLanguages() {
        assertEquals(
            PrivateTranslationDto("a0000000-0000-4000-8000-000000000005", "fr", "en", "🌐 Traduit de l'anglais", "On se voit samedi ?"),
            decode<PrivateTranslationDto>("private_translation"),
        )
        val unknownSource = BijeJson.decodeFromString<PrivateTranslationDto>(
            """{"message_id":"m","to":"fr","from":null,"label":"🌐 Traduit","text":"Salut"}""",
        )
        assertNull(unknownSource.from)
        val languages = decode<List<TranslationLanguage>>("translation_languages")
        assertEquals(TranslationLanguage("fr", "français"), languages.first())
        assertEquals(listOf("fr", "en", "es"), languages.map { it.code })
    }

    @Test
    fun fileMessageAndUpload() {
        val message = decode<MessageDto>("file_message")
        assertEquals("file", message.kind)
        assertEquals("Le compte rendu de la réunion", message.body)
        assertEquals(FileDto("Compte rendu été 2026.pdf", 1_234_567, "application/pdf"), message.file)
        assertEquals("7b6a5f4e-3d2c-4b1a-8f0e-9d8c7b6a5f4e", message.mediaId)
        val upload = decode<UploadResponse>("upload_file")
        assertEquals("Compte rendu été 2026.pdf", upload.fileName)
        assertEquals(1_234_567, upload.size)
        assertEquals("application/pdf", upload.mime)
        assertEquals(0, upload.width)
        assertNull(upload.durationMs)
        assertNull(decode<UploadResponse>("upload").fileName)
        assertNull(decode<UploadResponse>("upload_voice").fileName)
        assertNull(decode<MessageDto>("message").file)
        assertNull(decode<MessageDto>("voice_message").file)
        assertTrue(decode<SyncResponse>("sync_snapshot").snapshot!!.messages.all { it.file == null })
        val older = BijeJson.decodeFromString<MessageDto>(
            """{"id":"m","conversation_id":"c","seq":1,"author_id":"a","kind":"file","created_at":"2026-09-30T15:00:00Z"}""",
        )
        assertNull(older.file)
    }

    @Test
    fun linkPreview() {
        val preview = decode<MessageDto>("message").linkPreview!!
        assertEquals("https://www.exemple.fr/article", preview.url)
        assertEquals("Exemple", preview.siteName)
        assertEquals("Titre de la page", preview.title)
        assertEquals("Début de la description.", preview.description)
        assertEquals("d0000000-0000-4000-8000-000000000007", preview.imageMediaId)
        assertEquals(1200, preview.imageWidth)
        assertEquals(630, preview.imageHeight)
        val bare = BijeJson.decodeFromString<MessageDto>(
            """{"id":"m","conversation_id":"c","seq":1,"author_id":"a","created_at":"2026-09-30T15:00:00Z"}""",
        )
        assertNull(bare.linkPreview)
    }

    @Test
    fun quickReactionsAndStats() {
        val quick = decode<QuickReactionsResponse>("quick_reactions")
        assertEquals(listOf("❤️", "😂"), quick.global)
        assertEquals(listOf("🎉"), quick.conversations.first().emojis)
        val board = decode<LeaderboardResponse>("leaderboard")
        assertEquals(listOf(3, 1), board.entries.map { it.score })
        assertEquals(lea, board.kingUserId)
        val stats = decode<MyStatsResponse>("my_stats")
        assertEquals(3, stats.received)
        assertEquals(2, stats.receivedPrevious)
        assertEquals(tom, stats.fans.first().userId)
        assertEquals("Je viens !", stats.starMessage?.body)
        assertEquals(listOf(famille), stats.crowns)
    }

    /** Public groups (#15): `visibility` on every conversation, private when an older server leaves it out; the tag and activity (2026-10-20). */
    @Test
    fun visibilityAndPublicGroups() {
        assertEquals(Visibility.PRIVATE, decode<ConversationDto>("conversation").visibility)
        assertEquals(Visibility.PUBLIC, decode<ConversationWithMembers>("conversation_with_members").conversation.visibility)
        assertEquals(listOf(Visibility.PRIVATE, Visibility.PRIVATE), decode<SyncResponse>("sync_snapshot").snapshot!!.conversations.map { it.visibility })
        val updated = decode<SyncResponse>("sync_events").events.mapNotNull { (it.payload as? EventPayload.ConversationUpdated)?.bundle?.conversation }
        assertEquals(listOf(Visibility.PRIVATE, Visibility.PRIVATE), updated.map { it.visibility })
        val older = BijeJson.decodeFromString<ConversationDto>(
            """{"id":"c","kind":"group","title":"Famille","last_seq":0,"created_at":"2026-09-30T14:06:00Z"}""",
        )
        assertEquals(Visibility.PRIVATE, older.visibility)

        val page = decode<PublicConversationsResponse>("public_conversations")
        assertEquals("2026-10-20T09:15:02.123456Z", page.listedAt)
        val group = page.conversations.single()
        assertEquals("c0000000-0000-4000-8000-00000000000c", group.id)
        assertEquals("Voisins", group.title)
        assertEquals("7b6a5f4e-3d2c-4b1a-9f0e-8d7c6b5a4f3e", group.avatarMediaId)
        assertEquals("Entraide et apéros de l'immeuble", group.description)
        assertEquals(2, group.memberCount)
        assertFalse(group.isMember)
        // Finding the public groups (2026-10-20): the « Nouveau » tag and the activity.
        assertTrue(group.isNew)
        assertEquals(Instant.parse("2026-10-19T18:42:07.512345Z"), group.lastMessageAt)
        assertEquals(13, group.messagesPerMonth)
        assertEquals(listOf(0, 3, 1, 0, 5, 2, 8, 4), group.activity)

        // An older server: no tag, no activity at all.
        val olderGroup = BijeJson.decodeFromString<PublicConversationsResponse>(
            """{"conversations":[{"id":"c","title":"Voisins","avatar_media_id":null,"description":null,"member_count":1,"is_member":true}]}""",
        ).conversations.single()
        assertFalse(olderGroup.isNew)
        assertNull(BijeJson.decodeFromString<PublicConversationsResponse>("""{"conversations":[]}""").listedAt)
        assertNull(olderGroup.lastMessageAt)
        assertNull(olderGroup.messagesPerMonth)
        assertEquals(emptyList<Int>(), olderGroup.activity)
        // A group without any message.
        val silent = BijeJson.decodeFromString<PublicConversationDto>(
            """{"id":"c","title":"Voisins","member_count":1,"is_member":false,"is_new":false,"last_message_at":null,"messages_per_month":0,"activity":[0,0,0,0,0,0,0,0]}""",
        )
        assertNull(silent.lastMessageAt)
        assertEquals(0, silent.messagesPerMonth)
        assertEquals(8, silent.activity.size)
    }

    @Test
    fun settings() {
        // `conversations_by_folder`, still sent by the server, is ignored (#155).
        val settings = decode<SettingsDto>("settings")
        val chosen = "c0000000-0000-4000-8000-00000000000a"
        // `auto_save_videos` (#358): what the example says, false when it leaves it out (a server older than it).
        val videos = Json.parseToJsonElement(text("settings")).jsonObject["auto_save_videos"]?.let { it.jsonPrimitive.boolean } ?: false
        assertEquals(
            SettingsDto(
                showOthersStyles = false, conversations = listOf(ConversationSettingsDto(chosen, true)),
                autoSavePhotos = true, autoSavePhotosOverrides = listOf(AutoSaveOverride(chosen, false)), autoSaveVideos = videos,
                termsAccepted = true, blockedUserIds = listOf("9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c"),
            ),
            settings,
        )
        // Two levels: my choice for the conversation, else my general one.
        assertTrue(settings.showOthersStyles(chosen))
        assertFalse(settings.showOthersStyles("c0000000-0000-4000-8000-00000000000b"))
        // The server's defaults (off since 2026-10-20), also for a field a future answer would leave out,
        // and no `conversations` from a server older than them.
        assertEquals(SettingsDto(showOthersStyles = false, conversations = null), BijeJson.decodeFromString<SettingsDto>("{}"))
        val older = BijeJson.decodeFromString<SettingsDto>("""{"show_others_styles":true}""")
        assertEquals(SettingsDto(showOthersStyles = true), older)
        assertFalse("no choice per conversation to offer", older.supportsConversationChoices)
        assertTrue(settings.supportsConversationChoices)
        assertTrue(BijeJson.decodeFromString<SettingsDto>("""{"show_others_styles":true,"conversations":[]}""").supportsConversationChoices)
    }

    /** A server older than 2026-10-20 sends neither auto-save field: off, no conversation's choice. */
    @Test
    fun settingsFromAnOlderServer() {
        val old = BijeJson.decodeFromString<SettingsDto>("""{"show_others_styles":false,"conversations_by_folder":false}""")
        assertEquals(SettingsDto(showOthersStyles = false), old)
        assertFalse(old.autoSavePhotos)
        assertTrue(old.autoSavePhotosOverrides.isEmpty())
        assertFalse("nor the videos' switch (#358)", old.autoSaveVideos)
        // Nor the terms of use and blocks (#3): nothing to accept (the route is not there), nobody blocked.
        assertTrue(old.termsAccepted)
        assertTrue(old.blocked.isEmpty())
        assertFalse(old.supportsBlocks)
    }

    /** #3: a group created without the people who blocked me; an older server leaves the list out. */
    @Test
    fun skippedMembers() {
        assertEquals(emptyList<String>(), decode<ConversationWithMembers>("conversation_with_members").skippedMemberIds)
        val json = text("conversation_with_members").trim().removeSuffix("}").trimEnd()
        val withSkipped = BijeJson.decodeFromString<ConversationWithMembers>(json + ""","skipped_member_ids":["u9"]}""")
        assertEquals(listOf("u9"), withSkipped.skippedMemberIds)
    }

    /** #3: the sign-up says the terms were accepted; a report's reason, trimmed, or null. */
    @Test
    fun reportAndTermsBodies() {
        fun parse(s: String) = Json.parseToJsonElement(s)
        assertEquals(
            parse("""{"invite_code":"C","display_name":"Ana","password":"p","accepted_terms":true}"""),
            Requests.register("C", "Ana", "p", null, acceptedTerms = true),
        )
        assertEquals(parse("""{"invite_code":"C","display_name":"Ana","password":"p"}"""), Requests.register("C", "Ana", "p", null))
        assertEquals(parse("""{"reason":"Insultes"}"""), Requests.report("  Insultes "))
        assertEquals("""{"reason":null}""", Requests.report("   ").toString())
        assertEquals("""{"reason":null}""", Requests.report(null).toString())
    }

    /** « Médias, liens et fichiers »: messages as everywhere else, newest first. */
    @Test
    fun sharedPage() {
        val page = decode<SharedPage>("shared_page")
        val photo = page.messages.single()
        assertEquals("image", photo.kind)
        assertEquals(famille, photo.conversationId)
        assertEquals(11L, photo.seq)
        assertNull(page.nextBefore)
        assertEquals(42L, BijeJson.decodeFromString<SharedPage>("""{"messages":[],"next_before":42}""").nextBefore)
        assertEquals("d0000000-0000-4000-8000-00000000000c", photo.mediaId)
        assertEquals(ImageDto("image/jpeg", 1600, 1200, animated = false), photo.image)
        assertTrue(BijeJson.decodeFromString<SharedPage>("""{"messages":[]}""").messages.isEmpty())
        assertEquals(listOf("media", "links", "files"), SharedTab.entries.map { it.wire })
    }

    /** Message search (#31): messages as everywhere else, newest first, and the id that asks for the next page. */
    @Test
    fun searchPage() {
        val page = decode<SearchPage>("search_page")
        val message = page.messages.single()
        assertEquals("On se retrouve au Café de la gare ?", message.body)
        assertEquals(famille, message.conversationId)
        assertEquals(tom, message.authorId)
        assertEquals(12L, message.seq)
        assertEquals("a0000000-0000-4000-8000-00000000000d", page.nextBefore)
        assertNull(BijeJson.decodeFromString<SearchPage>("""{"messages":[],"next_before":null}""").nextBefore)
        assertTrue(BijeJson.decodeFromString<SearchPage>("""{"messages":[]}""").messages.isEmpty())
    }

    /** « Demander à l'IA »: the answer, the messages it cites as everywhere else, the searches it made. */
    @Test
    fun searchAsk() {
        val ask = decode<AskAnswer>("search_ask")
        assertEquals("Le 12 novembre, chez Tom.", ask.answer)
        val source = ask.sources.single()
        assertEquals("On fait ça le 12 chez Tom", source.body)
        assertEquals(famille, source.conversationId)
        assertEquals(13L, source.seq)
        assertEquals(listOf("anniv", "anniversaire Léa"), ask.queries)
        assertEquals("gemma4:31b", ask.model)
        val bare = BijeJson.decodeFromString<AskAnswer>("""{"answer":"Je n'ai trouvé aucun message sur ce sujet.","sources":[],"queries":[],"model":"m"}""")
        assertTrue(bare.sources.isEmpty())
    }

    /** `deleted` (#86): read when present, false from a server older than the field. */
    @Test
    fun deletedUser() {
        val gone = BijeJson.decodeFromString<UserDto>(
            """{"id":"$tom","display_name":"Compte supprimé","avatar_media_id":null,"kind":"human","bubble_color":null,
            "text_color":null,"font":null,"deleted":true}""",
        )
        assertTrue(gone.deleted)
        assertEquals("Compte supprimé", gone.displayName)
        assertFalse(BijeJson.decodeFromString<UserDto>("""{"id":"$tom","display_name":"Tom","kind":"human"}""").deleted)
    }

    /** « Marquer comme non lu »: `marked_unread` read when present (`member.updated` sets it), false from a server older than the field. */
    @Test
    fun memberMarkedUnread() {
        assertTrue(decode<SyncResponse>("sync_snapshot").snapshot!!.members.none { it.markedUnread })
        assertTrue(decode<ConversationWithMembers>("conversation_with_members").members.none { it.markedUnread })
        val updated = decode<SyncResponse>("sync_events").events.map { it.payload }.filterIsInstance<EventPayload.MemberUpdated>().single()
        assertEquals(tom, updated.updated.member.userId)
        assertTrue(updated.updated.member.markedUnread)
        val old = BijeJson.decodeFromString<MemberDto>(
            """{"conversation_id":"$famille","user_id":"$tom","role":"member","joined_at":"2026-09-28T10:00:00Z","last_read_seq":2,"muted_until":null}""",
        )
        assertFalse(old.markedUnread)
        assertEquals(2L, old.lastReadSeq)
    }

    /** Group emoji (2026-10-30): on every conversation and public group, null with a photo, for a direct one and from an older server. */
    @Test
    fun groupEmoji() {
        val snapshot = decode<SyncResponse>("sync_snapshot").snapshot!!
        assertEquals(listOf("👨‍👩‍👧", null), snapshot.conversations.map { it.avatarEmoji })
        assertNull(snapshot.conversations[0].avatarMediaId)
        assertEquals("🏡", decode<ConversationWithMembers>("conversation_with_members").conversation.avatarEmoji)
        val updated = decode<SyncResponse>("sync_events").events.mapNotNull { (it.payload as? EventPayload.ConversationUpdated)?.bundle?.conversation }
        assertEquals(listOf("🏡", "🏡"), updated.map { it.avatarEmoji })
        assertNull("a photo, no emoji", decode<ConversationDto>("conversation").avatarEmoji)
        assertNull(decode<PublicConversationsResponse>("public_conversations").conversations.single().avatarEmoji)
        val older = BijeJson.decodeFromString<ConversationDto>(
            """{"id":"$famille","kind":"group","title":"Famille","avatar_media_id":null,"last_seq":4,"created_at":"2026-09-28T10:00:00Z"}""",
        )
        assertNull(older.avatarEmoji)
    }

    /** Group owners: a server older than the feature omits both keys. */
    @Test
    fun conversationFromAnOlderServerHasNoOwner() {
        val old = BijeJson.decodeFromString<ConversationDto>(
            """{"id":"$famille","kind":"group","title":"Famille","last_seq":4,"created_at":"2026-09-28T10:00:00Z"}""",
        )
        assertNull(old.ownerUserId)
        assertNull(old.newMemberRole)
    }

    /** `period=all` omits the previous-period keys instead of sending null. */
    @Test
    fun statsForAllHaveNoPreviousPeriod() {
        val json = """{"period":"all","received":3,"given":1,"fans":[],"favorites":[],"top_received_emoji":null,
            "top_given_emoji":null,"star_message":null,"crowns":[]}"""
        val stats = BijeJson.decodeFromString<MyStatsResponse>(json)
        assertNull(stats.receivedPrevious)
        assertNull(stats.givenPrevious)
    }

    @Test
    fun webSocketFrames() {
        val frames = Json.parseToJsonElement(text("ws_frames")) as JsonArray
        assertEquals(
            listOf(null, SocketEvent.Presence(tom, true), SocketEvent.Typing(famille, tom), SocketEvent.Poke),
            frames.map { ServerFrame.decode((it as JsonObject).toString()) },
        )
    }

    @Test
    fun requestsEncodeSnakeCase() {
        fun parse(s: String) = Json.parseToJsonElement(s)
        assertEquals(parse("""{"description":"D","ai_instructions":null}"""), Requests.updateConversation(description = Change.Set("D"), aiInstructions = Change.Remove))
        assertEquals(
            parse("""{"device_name":"Android","display_name":"Léa","invite_code":"9f86d081884c7d65","password":"12345678"}"""),
            Requests.register("9f86d081884c7d65", "Léa", "12345678", "Android"),
        )
        assertEquals(
            parse("""{"body":"Salut","client_id":"c1","kind":"text","reply_to_id":"m1"}"""),
            Requests.sendMessage(clientId = "c1", kind = "text", body = "Salut", mediaId = null, replyToId = "m1"),
        )
        assertEquals(
            parse("""{"body":"/traduire","client_id":"c1","kind":"text","reply_to_id":"m1","locale":"pt-BR"}"""),
            Requests.sendMessage(clientId = "c1", kind = "text", body = "/traduire", mediaId = null, replyToId = "m1", locale = "pt-BR"),
        )
        assertEquals(
            parse("""{"client_id":"c1","text":"/rappel 2h Appeler","reply_to_id":null}"""),
            Requests.createReminder("c1", "/rappel 2h Appeler", null),
        )
        assertEquals(parse("""{"text":"Ciné demain /bijou"}"""), Requests.bijouDraft("Ciné demain /bijou"))
        assertEquals(
            parse("""{"kind":"group","member_ids":["u1"],"title":"Famille"}"""),
            Requests.createConversation("group", "Famille", listOf("u1")),
        )
        assertEquals(
            parse("""{"kind":"group","member_ids":[],"title":"Voisins","visibility":"public"}"""),
            Requests.createConversation("group", "Voisins", emptyList(), Visibility.PUBLIC),
        )
        assertEquals(parse("""{"visibility":"private"}"""), Requests.updateConversation(visibility = Visibility.PRIVATE))
        assertEquals(parse("""{"avatar_emoji":"🏡"}"""), Requests.updateConversation(emoji = Change.Set("🏡")))
        // « Retirer » clears both with explicit nulls: whichever the group has goes.
        assertEquals(
            """{"avatar_media_id":null,"avatar_emoji":null}""",
            Requests.updateConversation(avatar = Change.Remove, emoji = Change.Remove).toString(),
        )
        assertEquals(parse("""{"avatar_media_id":null}"""), Requests.updateProfile(avatar = Change.Remove))
        assertEquals(parse("""{"display_name":"Léa"}"""), Requests.updateProfile(displayName = "Léa"))
        assertEquals(parse("""{"password":"12345678"}"""), Requests.deleteAccount("12345678"))
        assertEquals(parse("{}"), Requests.mute(null))
        assertEquals(parse("""{"emojis":null}"""), Requests.quickReactions(null))
        assertEquals(parse("""{"quick_reactions":["👍"]}"""), Requests.groupQuickReactions(listOf("👍")))
        assertEquals(parse("""{"role":"admin"}"""), Requests.memberRole("admin"))
        assertEquals(parse("""{"user_id":"u1"}"""), Requests.transferOwner("u1"))
        assertEquals(parse("""{"new_member_role":"member"}"""), Requests.newMemberRole("member"))
        assertEquals(parse("""{"show_others_styles":false}"""), Requests.settings(showOthersStyles = false))
        // Reset is an explicit null: an absent field would leave my choice as it is.
        assertEquals("""{"show_others_styles":null}""", Requests.conversationSettings(null).toString())
        assertEquals(parse("""{"show_others_styles":true}"""), Requests.conversationSettings(true))
        assertEquals(parse("""{"auto_save_photos":true}"""), Requests.settings(autoSavePhotos = true))
        assertEquals(parse("""{"auto_save_videos":true}"""), Requests.settings(autoSaveVideos = true))
        // « Comme le réglage du compte »: an explicit null, which the server reads like an absent field.
        assertEquals(parse("""{"auto_save_photos":null}"""), Requests.autoSavePhotos(null))
        assertEquals("""{"auto_save_photos":null}""", Requests.autoSavePhotos(null).toString())
        assertEquals(parse("""{"auto_save_photos":false}"""), Requests.autoSavePhotos(false))
        assertEquals(
            parse("""{"message_style":{"bubble_color":"#112233","text_color":"#FFFFFF","font":"serif"}}"""),
            Requests.updateProfile(style = Change.Set(StyleBody("#112233", "#FFFFFF", "serif"))),
        )
    }

    @Test
    fun instantsRoundTrip() {
        assertEquals(Instant.parse("2026-09-30T15:00:00.25Z"), decode<MessagesPage>("messages_page").messages[0].createdAt)
    }
}

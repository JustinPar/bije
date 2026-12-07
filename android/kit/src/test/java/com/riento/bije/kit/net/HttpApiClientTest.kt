package com.riento.bije.kit.net

import com.riento.bije.kit.model.Requests
import com.riento.bije.kit.model.Timestamp
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.io.File

class HttpApiClientTest {
    private val server = MockWebServer()
    private val unauthorized = mutableListOf<String>()
    private val network = mutableListOf<Boolean>()

    @Before fun start() = server.start()

    @After fun stop() = server.close()

    private fun base() = server.url("/").toString().trimEnd('/')

    private fun client(token: String? = "tok") = HttpApiClient(
        baseUrl = { base() },
        token = { token },
        http = OkHttpClient(),
        hooks = ApiHooks(onNetworkResult = { network += it }, onUnauthorized = { unauthorized += it }),
    )

    private fun respond(code: Int, body: String) = server.enqueue(MockResponse.Builder().code(code).body(body).build())
    private fun fixture(name: String) = File(System.getProperty("bije.contractFixtures"), "$name.json").readText()
    private fun RecordedRequest.text() = body?.utf8() ?: ""
    private fun RecordedRequest.path() = url.encodedPath + (url.encodedQuery?.let { "?$it" } ?: "")

    /** `/traduire` waits for the AI (up to 60 + 120 s on the server): only these sends get the longer timeout. */
    @Test
    fun translationSendsGetTheLongerTimeout() {
        assertTrue(HttpApiClient.isTranslationSend(Requests.sendMessage("c1", "text", "/traduire anglais Salut", null, null)))
        assertTrue(HttpApiClient.isTranslationSend(Requests.sendMessage("c1", "text", "/rewrite de Salut", null, null)))
        assertTrue(HttpApiClient.isTranslationSend(Requests.sendMessage("c1", "text", "/translate", null, "m1", "fr")))
        assertFalse(HttpApiClient.isTranslationSend(Requests.sendMessage("c1", "text", "salut /traduire anglais", null, null)))
        assertFalse(HttpApiClient.isTranslationSend(Requests.sendMessage("c1", "text", "Salut", null, null)))
        assertFalse(HttpApiClient.isTranslationSend(Requests.sendMessage("c1", "image", "/traduire anglais", "p1", null)))
        assertTrue(HttpApiClient.TRANSLATION_TIMEOUT_SECONDS > 180)
    }

    @Test
    fun authenticatedRequestCarriesBearerAndSnakeCaseBody() = runBlocking<Unit> {
        respond(201, """{"id":"m1","conversation_id":"g","seq":1,"author_id":"me","kind":"text","body":"Salut","media_id":null,"reply_to_id":null,"client_id":"c1","created_at":"2026-09-30T14:03:22Z","edited_at":null,"deleted_at":null}""")
        val message = client().sendMessage("g", Requests.sendMessage("c1", "text", "Salut", null, null))
        assertEquals(1L, message.seq)
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/conversations/g/messages", request.path())
        assertEquals("Bearer tok", request.headers["Authorization"])
        assertTrue(request.headers["Content-Type"]!!.startsWith("application/json"))
        assertEquals(
            kotlinx.serialization.json.Json.parseToJsonElement("""{"body":"Salut","client_id":"c1","kind":"text"}"""),
            kotlinx.serialization.json.Json.parseToJsonElement(request.text()),
        )
        assertEquals(listOf(true), network)
    }

    @Test
    fun registerSendsNoToken() = runBlocking<Unit> {
        respond(201, fixture("session"))
        client().register(Requests.register("9f86d081884c7d65", "Léa", "12345678", null))
        assertNull(server.takeRequest().headers["Authorization"])
    }

    @Test
    fun errorBodyBecomesTypedErrorAnd401FiresHook() = runBlocking<Unit> {
        respond(401, """{"error":{"code":"invalid_credentials","message":"invalid or missing token"}}""")
        try {
            client().sync(5)
            fail("expected an error")
        } catch (e: ApiError) {
            assertEquals(ApiError.Http(401, "invalid_credentials", "invalid or missing token"), e)
        }
        assertEquals("/sync?since=5", server.takeRequest().path())
        assertEquals(listOf("tok"), unauthorized)
    }

    @Test
    fun badLoginDoesNotFireUnauthorizedHook() = runBlocking<Unit> {
        respond(401, """{"error":{"code":"invalid_credentials","message":"invalid name or password"}}""")
        runCatching { client(token = null).login(Requests.login("x", "y", null)) }
        assertEquals(emptyList<String>(), unauthorized)
    }

    @Test
    fun transportFailureIsReported() = runBlocking<Unit> {
        server.close()
        try {
            client().users()
            fail("expected an error")
        } catch (e: ApiError) {
            assertTrue(e is ApiError.Transport)
        }
        assertEquals(listOf(false), network)
    }

    @Test
    fun aBodyCutShortIsATransportError() = runBlocking<Unit> {
        server.enqueue(MockResponse.Builder().code(200).body("{\"summary\": \"" + "x".repeat(100_000) + "\"}").onResponseBody(mockwebserver3.SocketEffect.CloseSocket()).build())
        try {
            client().summary("g")
            fail("expected an error")
        } catch (e: ApiError) {
            assertTrue("got $e", e is ApiError.Transport)
        }
    }

    @Test
    fun syncResetIs409WithCode() = runBlocking<Unit> {
        respond(409, fixture("error"))
        try {
            client().sync(3)
            fail("expected an error")
        } catch (e: ApiError) {
            assertEquals("sync_reset", e.code)
            assertTrue(e.isDefinitive)
        }
    }

    @Test
    fun emojiIsPercentEncodedInPath() = runBlocking<Unit> {
        respond(204, "")
        client().setReaction("m1", "👨‍👩‍👧")
        val request = server.takeRequest()
        assertEquals("/messages/m1/reactions/%F0%9F%91%A8%E2%80%8D%F0%9F%91%A9%E2%80%8D%F0%9F%91%A7", request.path())
        assertEquals("PUT", request.method)
    }

    @Test
    fun summaryUsesLongTimeout() = runBlocking<Unit> {
        respond(200, fixture("summary"))
        assertEquals(58L, client().summary("g").toSeq)
        assertEquals("/conversations/g/ai/summary", server.takeRequest().path())
        assertTrue(HttpApiClient.SUMMARY_TIMEOUT_SECONDS >= 300)
    }

    @Test
    fun pushTokenPostsTheFcmToken() = runBlocking<Unit> {
        respond(204, "")
        client().registerPushToken("fcm-abc")
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/devices/push-token", request.path())
        assertEquals("Bearer tok", request.headers["Authorization"])
        assertEquals("""{"fcm_token":"fcm-abc"}""", request.text())
    }

    @Test
    fun muteSendsRfc3339OrEmptyBody() = runBlocking<Unit> {
        respond(204, "")
        respond(204, "")
        client().mute("g", Timestamp.parse("2026-10-01T10:00:00Z"))
        client().mute("g", null)
        assertEquals("""{"muted_until":"2026-10-01T10:00:00Z"}""", server.takeRequest().text())
        assertEquals("{}", server.takeRequest().text())
    }

    @Test
    fun markUnreadIsABodilessPut() = runBlocking<Unit> {
        respond(204, "")
        client().markUnread("g")
        val request = server.takeRequest()
        assertEquals("PUT", request.method)
        assertEquals("/conversations/g/unread", request.path())
        assertEquals("Bearer tok", request.headers["Authorization"])
        assertEquals("", request.text())
    }

    @Test
    fun deleteMeSendsThePasswordInADeleteBody() = runBlocking<Unit> {
        respond(204, "")
        client().deleteMe("12345678")
        val request = server.takeRequest()
        assertEquals("DELETE", request.method)
        assertEquals("/users/me", request.path())
        assertEquals("Bearer tok", request.headers["Authorization"])
        assertTrue(request.headers["Content-Type"]!!.startsWith("application/json"))
        assertEquals("""{"password":"12345678"}""", request.text())
    }

    @Test
    fun deleteMeWithAWrongPasswordIsInvalidCredentials() = runBlocking<Unit> {
        respond(401, """{"error":{"code":"invalid_credentials","message":"invalid password"}}""")
        try {
            client().deleteMe("nope")
            fail("expected an error")
        } catch (e: ApiError) {
            assertEquals(ApiError.Http(401, "invalid_credentials", "invalid password"), e)
        }
    }

    @Test
    fun memberRoleAndOwnerRoutes() = runBlocking<Unit> {
        respond(204, "")
        respond(204, "")
        client().setMemberRole("g", "u1", "admin")
        client().transferOwner("g", "u2")
        val role = server.takeRequest()
        assertEquals("PATCH", role.method)
        assertEquals("/conversations/g/members/u1", role.path())
        assertEquals("Bearer tok", role.headers["Authorization"])
        assertEquals("""{"role":"admin"}""", role.text())
        val owner = server.takeRequest()
        assertEquals("PUT", owner.method)
        assertEquals("/conversations/g/owner", owner.path())
        assertEquals("""{"user_id":"u2"}""", owner.text())
    }

    /** My choice for one conversation: removing it sends an explicit `null`, and the answer is all my settings. */
    @Test
    fun conversationSettingsRouteSendsTheNull() = runBlocking<Unit> {
        respond(200, fixture("settings"))
        val settings = client().updateConversationSettings("g", Requests.conversationSettings(null))
        assertEquals(1, settings.conversations?.size)
        val request = server.takeRequest()
        assertEquals("PATCH", request.method)
        assertEquals("/conversations/g/settings", request.path())
        assertEquals("""{"show_others_styles":null}""", request.text())
    }

    /** An older server: `PATCH` on a path that only has `DELETE`, without an error body. */
    @Test
    fun methodNotAllowedKeepsItsStatus() = runBlocking<Unit> {
        respond(405, "")
        try {
            client().setMemberRole("g", "u1", "member")
            fail("expected an error")
        } catch (e: ApiError) {
            assertEquals(405, e.status)
        }
    }

    @Test
    fun conversationAutoSaveSendsTheChoiceOrAnExplicitNull() = runBlocking<Unit> {
        respond(204, "")
        respond(204, "")
        client().setConversationAutoSave("g", true)
        client().setConversationAutoSave("g", null)
        val first = server.takeRequest()
        assertEquals("PUT", first.method)
        assertEquals("/conversations/g/auto-save-photos", first.path())
        assertEquals("""{"auto_save_photos":true}""", first.text())
        assertEquals("""{"auto_save_photos":null}""", server.takeRequest().text())
    }

    @Test
    fun sharedAsksForATabFromTheNewestThenOlder() = runBlocking<Unit> {
        respond(200, fixture("shared_page"))
        respond(200, """{"messages":[]}""")
        assertEquals(1, client().shared("g", com.riento.bije.kit.model.SharedTab.MEDIA).messages.size)
        assertEquals(0, client().shared("g", com.riento.bije.kit.model.SharedTab.LINKS, before = 11, limit = 20).messages.size)
        val first = server.takeRequest()
        assertEquals("GET", first.method)
        assertEquals("/conversations/g/shared?tab=media&limit=50", first.path())
        assertEquals("/conversations/g/shared?tab=links&before=11&limit=20", server.takeRequest().path())
    }

    @Test
    fun messageSearchAsksEverywhereOrInOneConversationThenTheNextPage() = runBlocking<Unit> {
        respond(200, fixture("search_page"))
        respond(200, """{"messages":[],"next_before":null}""")
        val page = client().searchMessages("café & gare")
        assertEquals("a0000000-0000-4000-8000-00000000000d", page.nextBefore)
        assertEquals(0, client().searchMessages("gare", conversationId = "g", before = "m12", limit = 30).messages.size)
        val first = server.takeRequest()
        assertEquals("GET", first.method)
        assertEquals("/search/messages?q=caf%C3%A9%20%26%20gare&limit=30", first.path())
        assertEquals("/search/messages?q=gare&conversation_id=g&before=m12&limit=30", server.takeRequest().path())
    }

    /** Spec 2026-11-20-conversation-bijoux-design.md: a conversation's search takes in its Bijoux' discussions. */
    @Test
    fun aConversationsSearchAsksForItsBijouxToo() = runBlocking<Unit> {
        respond(200, fixture("search_page"))
        respond(200, fixture("search_page"))
        client().searchMessages("gare", conversationId = "g", before = "m12", limit = 30, includeBijoux = true)
        assertEquals("/search/messages?q=gare&conversation_id=g&include_bijoux=true&before=m12&limit=30", server.takeRequest().path())
        // Ignored without a conversation: never sent.
        client().searchMessages("gare", includeBijoux = true)
        assertEquals("/search/messages?q=gare&limit=30", server.takeRequest().path())
    }

    @Test
    fun theBijouxOfAConversation() = runBlocking<Unit> {
        respond(200, fixture("conversation_bijoux"))
        val bijoux = client().conversationBijoux("c0000000-0000-4000-8000-00000000000a")
        assertEquals(listOf("Les 30 ans de Rob"), bijoux.map { it.title })
        val request = server.takeRequest()
        assertEquals("GET", request.method)
        assertEquals("/conversations/c0000000-0000-4000-8000-00000000000a/bijoux", request.path())
    }

    @Test
    fun askingTheAiPostsTheQuestionAndWaitsLong() = runBlocking<Unit> {
        respond(200, fixture("search_ask"))
        respond(200, fixture("search_ask"))
        assertEquals("Le 12 novembre, chez Tom.", client().askAi("anniv de Léa ?").answer)
        assertEquals(1, client().askAi("anniv de Léa ?", conversationId = "g").sources.size)
        val everywhere = server.takeRequest()
        assertEquals("POST", everywhere.method)
        assertEquals("/search/ask", everywhere.path())
        assertEquals(
            kotlinx.serialization.json.Json.parseToJsonElement("""{"question":"anniv de Léa ?","conversation_id":null}"""),
            kotlinx.serialization.json.Json.parseToJsonElement(everywhere.text()),
        )
        assertEquals(
            kotlinx.serialization.json.Json.parseToJsonElement("""{"question":"anniv de Léa ?","conversation_id":"g"}"""),
            kotlinx.serialization.json.Json.parseToJsonElement(server.takeRequest().text()),
        )
        // Two AI calls, each after the wait for a free slot (60 s) and up to 120 s for the AI.
        assertTrue(HttpApiClient.SUMMARY_TIMEOUT_SECONDS >= 360)
    }

    /** « Traduire » (2026-11-07): the message translated for me, with the language picked or the device's locale. */
    @Test
    fun translatingAMessagePostsTheLanguageAndTheLocale() = runBlocking<Unit> {
        respond(200, fixture("private_translation"))
        respond(200, fixture("private_translation"))
        val translation = client().translateMessage("m1", null, "fr-FR")
        assertEquals("On se voit samedi ?", translation.text)
        client().translateMessage("m1", "es", "fr-FR")
        val device = server.takeRequest()
        assertEquals("POST", device.method)
        assertEquals("/messages/m1/translation", device.path())
        assertEquals(
            kotlinx.serialization.json.Json.parseToJsonElement("""{"lang":null,"locale":"fr-FR"}"""),
            kotlinx.serialization.json.Json.parseToJsonElement(device.text()),
        )
        assertEquals(
            kotlinx.serialization.json.Json.parseToJsonElement("""{"lang":"es","locale":"fr-FR"}"""),
            kotlinx.serialization.json.Json.parseToJsonElement(server.takeRequest().text()),
        )
    }

    @Test
    fun translationLanguagesAreRead() = runBlocking<Unit> {
        respond(200, fixture("translation_languages"))
        assertEquals(listOf("fr", "en", "es"), client().translationLanguages().map { it.code })
        val request = server.takeRequest()
        assertEquals("GET", request.method)
        assertEquals("/translation/languages", request.path())
    }

    @Test
    fun historyAsksForOlderMessages() = runBlocking<Unit> {
        respond(200, fixture("messages_page"))
        assertEquals(1, client().history("g", before = 10, limit = 50).messages.size)
        assertEquals("/conversations/g/messages?before=10&limit=50", server.takeRequest().path())
    }

    @Test
    fun publicGroupsAreListedAndJoined() = runBlocking<Unit> {
        respond(200, fixture("public_conversations"))
        respond(200, fixture("conversation_with_members"))
        val page = client().publicConversations()
        assertEquals(listOf("Voisins"), page.conversations.map { it.title })
        assertEquals("2026-10-20T09:15:02.123456Z", page.listedAt)
        val list = server.takeRequest()
        assertEquals("GET", list.method)
        assertEquals("/conversations/public", list.path())
        assertEquals("public", client().joinConversation("c1").conversation.visibility)
        val join = server.takeRequest()
        assertEquals("POST", join.method)
        assertEquals("/conversations/c1/join", join.path())
        assertEquals("Bearer tok", join.headers["Authorization"])
        assertEquals("", join.text())
    }

    @Test
    fun aVisitOfThePublicGroupsIsABodilessPut() = runBlocking<Unit> {
        respond(204, "")
        client().markPublicGroupsSeen()
        val request = server.takeRequest()
        assertEquals("PUT", request.method)
        assertEquals("/conversations/public/seen", request.path())
        assertEquals("Bearer tok", request.headers["Authorization"])
        assertEquals("", request.text())
    }

    @Test
    fun aVisitAsOfTheListSeenSendsItsListedAt() = runBlocking<Unit> {
        respond(204, "")
        client().markPublicGroupsSeen("2026-10-20T09:15:02.123456Z")
        val request = server.takeRequest()
        assertEquals("PUT", request.method)
        assertEquals("/conversations/public/seen", request.path())
        assertEquals("""{"listed_at":"2026-10-20T09:15:02.123456Z"}""", request.text())
    }

    @Test
    fun definitiveErrorRule() {
        assertTrue(ApiError.Http(400, "bad_request", "").isDefinitive)
        assertTrue(ApiError.Http(413, "media_too_large", "").isDefinitive)
        assertFalse(ApiError.Http(401, "invalid_credentials", "").isDefinitive)
        assertFalse(ApiError.Http(408, "timeout", "").isDefinitive)
        assertFalse(ApiError.Http(429, "rate_limited", "").isDefinitive)
        assertFalse(ApiError.Http(503, "ai_unavailable", "").isDefinitive)
        assertFalse(ApiError.Transport("timeout").isDefinitive)
    }

    @Test
    fun multipartBody() {
        val body = Multipart.body(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte()), MediaPurpose.AVATAR, "XYZ")
        assertEquals("multipart/form-data; boundary=XYZ", body.contentType)
        val text = String(body.data, Charsets.ISO_8859_1)
        assertTrue(text.startsWith("--XYZ\r\nContent-Disposition: form-data; name=\"purpose\"\r\n\r\navatar\r\n--XYZ\r\n"))
        assertTrue(text.contains("Content-Disposition: form-data; name=\"file\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n"))
        assertTrue(text.endsWith("\r\n--XYZ--\r\n"))
    }

    @Test
    fun mediaAuthOnlyForMediaPathsOnOurHost() {
        val base = "http://localhost:8080"
        assertEquals("http://localhost:8080/media/abc/thumb", MediaAuth.url(base, "abc", thumbnail = true))
        assertTrue(MediaAuth.shouldAuthorize("http://localhost:8080/media/abc/thumb", base))
        assertFalse(MediaAuth.shouldAuthorize("http://example.com/media/abc", base))
        assertFalse(MediaAuth.shouldAuthorize("http://localhost:8080/sync", base))
        assertFalse(MediaAuth.shouldAuthorize("http://localhost:9999/media/abc", base))
    }

    /** #355: a video's upload counts the bytes written, up to the whole multipart body, never past it. */
    @Test
    fun videoUploadCountsTheBytesWritten() = runBlocking<Unit> {
        respond(201, fixture("upload"))
        val mp4 = File.createTempFile("video", ".mp4").apply { writeBytes(ByteArray(300_000) { it.toByte() }); deleteOnExit() }
        val progress = mutableListOf<com.riento.bije.kit.presentation.UploadProgress>()
        client().uploadVideo(mp4, byteArrayOf(1, 2, 3)) { progress += it }
        val received = server.takeRequest().body!!.size.toLong()
        assertTrue("several steps", progress.size > 1)
        assertEquals(progress.map { it.sent }.sorted(), progress.map { it.sent })
        assertTrue(progress.all { it.total == received })
        assertEquals(100, progress.last().percent)
        assertTrue(progress.last().isComplete)
    }

    @Test
    fun uploadCarriesBearerMultipartAndBody() = runBlocking<Unit> {
        respond(201, fixture("upload"))
        val progress = mutableListOf<Double>()
        client().uploadMedia(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte()), MediaPurpose.AVATAR) { progress += it.fraction }
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/media", request.path())
        assertEquals("Bearer tok", request.headers["Authorization"])
        val contentType = request.headers["Content-Type"]!!
        val prefix = "multipart/form-data; boundary="
        assertTrue(contentType.startsWith(prefix))
        val body = request.body!!.string(Charsets.ISO_8859_1)
        assertTrue(body.contains("name=\"purpose\"\r\n\r\navatar\r\n"))
        assertTrue(body.contains("name=\"file\"; filename=\"photo.jpg\""))
        assertTrue(body.startsWith("--" + contentType.removePrefix(prefix)))
        assertEquals(1.0, progress.last(), 0.0)
    }

    @Test
    fun uploadTooLargeMapsToTypedError() = runBlocking<Unit> {
        respond(413, """{"error":{"code":"media_too_large","message":"file too large"}}""")
        try {
            client().uploadMedia(byteArrayOf(0xFF.toByte()), MediaPurpose.AVATAR) {}
            fail("expected an error")
        } catch (e: ApiError) {
            assertEquals(ApiError.Http(413, "media_too_large", "file too large"), e)
        }
    }

    @Test
    fun gifRoutesAndTheGifUpload() = runBlocking<Unit> {
        respond(200, fixture("gif_search"))
        assertEquals(2, client().gifsTrending(1).items.size)
        assertEquals("/gifs/trending?page=1", server.takeRequest().path())
        respond(200, fixture("gif_search"))
        client().gifsSearch("chat qui danse & co", 3)
        assertEquals("/gifs/search?q=chat%20qui%20danse%20%26%20co&page=3", server.takeRequest().path())
        respond(201, fixture("upload_gif"))
        assertEquals("image/webp", client().uploadGif("chat-qui-danse-7Hx2").mime)
        val upload = server.takeRequest()
        assertEquals("/media", upload.path())
        assertTrue(upload.text().contains("name=\"purpose\"\r\n\r\ngif\r\n"))
        assertTrue(upload.text().contains("name=\"gif_id\"\r\n\r\nchat-qui-danse-7Hx2\r\n"))
        assertFalse(upload.text().contains("name=\"file\""))
        assertTrue(MediaAuth.shouldAuthorize(MediaAuth.gifPreviewUrl(base(), "a"), base()))
        assertEquals("${base()}/gifs/preview/chat%20qui%2Fdanse", MediaAuth.gifPreviewUrl(base(), "chat qui/danse"))
    }

    @Test
    fun bijouRoutes() = runBlocking<Unit> {
        val api = client()
        respond(200, fixture("bijoux_page"))
        val page = api.bijoux("past", "c+1")
        assertEquals(1, page.bijoux.size)
        assertEquals("/bijoux?when=past&before=c%2B1", server.takeRequest().path())
        respond(200, fixture("bijou"))
        api.respondBijou("b1", "going")
        server.takeRequest().let {
            assertEquals("PUT", it.method)
            assertEquals("/bijoux/b1/response", it.path())
            assertEquals("""{"status":"going"}""", it.text())
        }
        respond(201, fixture("bijou_message"))
        val card = api.shareBijou("b1", "g", "c1", true)
        assertEquals("bijou", card.kind)
        assertEquals("""{"conversation_id":"g","client_id":"c1","invite_members":true}""", server.takeRequest().text())
        respond(200, fixture("bijou"))
        api.uninviteFromBijou("b1", "zoe")
        server.takeRequest().let {
            assertEquals("DELETE", it.method)
            assertEquals("/bijoux/b1/invitations/zoe", it.path())
        }
        respond(200, fixture("bijou"))
        api.cancelBijou("b1")
        assertEquals("/bijoux/b1/cancel", server.takeRequest().path())
        respond(200, fixture("bijou_suggestion"))
        assertEquals(1, api.bijouSuggestions().size)
        assertEquals("/bijoux/suggestions", server.takeRequest().path())
        respond(204, "")
        api.dismissBijouSuggestion("s1")
        assertEquals("DELETE", server.takeRequest().method)
        respond(200, fixture("calendar_feed"))
        assertFalse(api.resetCalendarFeed().offered)
        assertEquals("/me/calendar-feed/reset", server.takeRequest().path())
    }

    @Test
    fun bijouBodiesSendOnlyWhatChanged() {
        val original = com.riento.bije.kit.model.BijeJson.decodeFromString(com.riento.bije.kit.model.BijouDto.serializer(), fixture("bijou"))
        val same = com.riento.bije.kit.model.BijouForm(
            title = " Les 30 ans de Rob ", startsAt = original.startsAt, endsAt = original.endsAt, location = "Le Perchoir",
            description = "Apportez un gâteau.", visibility = "public", guestsCanInvite = false,
        )
        assertEquals("{}", Requests.updateBijou(original, same).toString())
        val changed = same.copy(location = "  ", endsAt = null, visibility = "private")
        assertEquals("""{"location":null,"ends_at":null,"visibility":"private"}""", Requests.updateBijou(original, changed).toString())
        val created = Requests.createBijou("c1", same, "m1", "g", listOf("u1"), inviteOriginMembers = true, suggestionId = null)
        assertEquals(
            """{"client_id":"c1","title":"Les 30 ans de Rob","description":"Apportez un gâteau.","location":"Le Perchoir","starts_at":"2026-11-14T18:00:00Z","ends_at":"2026-11-14T23:00:00Z","banner_media_id":"m1","visibility":"public","guests_can_invite":false,"origin_conversation_id":"g","invite_user_ids":["u1"],"invite_origin_members":true}""",
            created.toString(),
        )
    }

    /** #289: R8 renames exception classes, so a message-less failure never exposes the class name. */
    @Test
    fun transportErrorWithoutAMessageUsesAFixedReason() {
        assertEquals("connection refused", transportError(java.io.IOException("connection refused")).reason)
        assertEquals(NETWORK_ERROR_REASON, transportError(object : java.io.IOException() {}).reason)
        assertEquals("timeout", transportError(java.net.SocketTimeoutException()).reason)
    }
}

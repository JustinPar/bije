package com.riento.bije.kit.net

import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouForm
import com.riento.bije.kit.model.Change
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.Requests
import com.riento.bije.kit.model.SharedTab
import com.riento.bije.kit.model.StatsPeriod
import com.riento.bije.kit.model.StyleBody
import com.riento.bije.kit.model.Visibility
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.time.Instant
import java.util.concurrent.TimeUnit

/**
 * Every request [HttpApiClient] can send, checked against the server's description (`contract/openapi.json`, generated
 * from the server's code, see [OpenApiOracle]): its route, its query, its body, built by [Requests] as the app builds
 * them. The answers are checked elsewhere (`ContractFixturesTest`); here every call gets an empty 204.
 */
class ContractRequestsTest {
    private val server = MockWebServer()
    private val oracle = OpenApiOracle.load()

    @Before fun start() = server.start()

    @After fun stop() = server.close()

    private val client by lazy {
        HttpApiClient(baseUrl = { server.url("/").toString().trimEnd('/') }, token = { "tok" }, http = OkHttpClient())
    }

    private class Case(val method: String, val call: suspend ApiClient.() -> Any?)

    private fun case(method: String, call: suspend ApiClient.() -> Any?) = Case(method, call)

    private val bijou: BijouDto by lazy {
        BijeJson.decodeFromString(BijouDto.serializer(), File(System.getProperty("bije.contractFixtures"), "bijou.json").readText())
    }

    private val form = BijouForm(
        title = " Pique-nique ", startsAt = Instant.parse("2026-12-05T11:00:00Z"), endsAt = Instant.parse("2026-12-05T15:00:00Z"),
        location = "Parc", description = "Apportez à boire", visibility = Visibility.PUBLIC, guestsCanInvite = true,
    )

    private val cases = listOf(
        case("register") { register(Requests.register("INVITE", "Ana", "un mot de passe", "Pixel 9")) },
        case("register") { register(Requests.register("INVITE", "Ana", "un mot de passe", null)) },
        case("register") { register(Requests.register("INVITE", "Ana", "un mot de passe", "Pixel 9", acceptedTerms = true)) },
        case("acceptTerms") { acceptTerms() },
        case("blockUser") { blockUser(U) },
        case("unblockUser") { unblockUser(U) },
        case("reportMessage") { reportMessage(M, "Insultes") },
        case("reportMessage") { reportMessage(M, null) },
        case("login") { login(Requests.login("Ana", "un mot de passe", "Pixel 9")) },
        case("logout") { logout() },
        case("registerPushToken") { registerPushToken("fcm-token") },
        case("registerPushKey") { registerPushKey("fcm-token", com.riento.bije.kit.push.PushKey("X47Aen+Z2CbbrR019kgfHqSUCLmMgnEDGwr9YS5NHWc=", "k-1_A")) },
        case("registerPushKey") { registerPushKey("fcm-token", null) },
        case("me") { me() },
        case("serverInfo") { serverInfo() },
        case("deletePushToken") { deletePushToken() },
        case("inviteInfo") { inviteInfo("9f86d081884c7d65") },
        case("updateServerInfo") { updateServerInfo(Requests.serverInfo("Asso du quartier", "Asso", Change.Set("#7c3aed"))) },
        case("updateServerInfo") { updateServerInfo(Requests.serverInfo(color = Change.Remove)) },
        case("setServerIcon") { setServerIcon(M) },
        case("deleteServerIcon") { deleteServerIcon() },
        case("devices") { devices() },
        case("revokeDevice") { revokeDevice(D) },
        case("users") { users() },
        case("updateProfile") {
            updateProfile(Requests.updateProfile("Ana", Change.Set(M), Change.Set(StyleBody("#112233", "#FFFFFF", "serif"))))
        },
        case("updateProfile") { updateProfile(Requests.updateProfile(avatar = Change.Remove, style = Change.Remove)) },
        case("deleteMe") { deleteMe("un mot de passe") },
        case("sync") { sync(0) },
        case("sync") { sync(1234) },
        case("createConversation") { createConversation(Requests.createConversation("group", "Famille", listOf(U), Visibility.PUBLIC)) },
        case("createConversation") { createConversation(Requests.createConversation("direct", null, listOf(U))) },
        case("updateConversation") {
            updateConversation(
                C,
                Requests.updateConversation("Famille", Change.Set(M), Change.Remove, Change.Set("Le groupe"), Change.Remove, Visibility.PRIVATE),
            )
        },
        case("updateConversation") { updateConversation(C, Requests.updateConversation(emoji = Change.Set("🌻"), aiInstructions = Change.Set("Tutoie"))) },
        case("updateConversation") { updateConversation(C, Requests.aiMemory(enabled = true, backfill = true)) },
        case("updateConversation") { updateConversation(C, Requests.agentsBlocked(true)) },
        case("updateConversation") { updateConversation(C, Requests.newMemberRole("admin")) },
        case("publicConversations") { publicConversations() },
        case("markPublicGroupsSeen") { markPublicGroupsSeen() },
        case("markPublicGroupsSeen") { markPublicGroupsSeen("2026-11-01T10:00:00Z") },
        case("joinConversation") { joinConversation(C) },
        case("addMember") { addMember(C, U) },
        case("removeMember") { removeMember(C, U) },
        case("setMemberRole") { setMemberRole(C, U, "admin") },
        case("transferOwner") { transferOwner(C, U) },
        case("mute") { mute(C, Instant.parse("2026-12-01T00:00:00Z")) },
        case("mute") { mute(C, null) },
        case("sendMessage") { sendMessage(C, Requests.sendMessage("client-1", "text", "Salut", null, M, "pt-BR")) },
        case("sendMessage") { sendMessage(C, Requests.sendMessage("client-2", "image", null, M, null)) },
        case("editMessage") { editMessage(M, "Salut !") },
        case("deleteMessage") { deleteMessage(M) },
        case("sendPoll") { sendPoll(C, Requests.sendPoll("client-3", "Quand ?", listOf("Samedi", "Dimanche"), true, false, true, "2026-12-01T00:00:00Z")) },
        case("sendPoll") { sendPoll(C, Requests.sendPoll("client-4", "Qui ?", listOf("Moi", "Toi"), false, true, false, null)) },
        case("votePoll") { votePoll(M, listOf(O)) },
        case("votePoll") { votePoll(M, emptyList()) },
        case("addPollOption") { addPollOption(M, "Lundi") },
        case("closePoll") { closePoll(M) },
        case("markRead") { markRead(C, 42) },
        case("markUnread") { markUnread(C) },
        case("setReaction") { setReaction(M, "👍🏽") },
        case("setNickname") { setNickname(C, "Nana", null) },
        case("setNickname") { setNickname(C, null, "Cheffe") },
        case("unsetReaction") { unsetReaction(M, "❤️") },
        case("uploadMedia") { uploadMedia(byteArrayOf(1, 2, 3), MediaPurpose.MESSAGE) },
        case("uploadMedia") { uploadMedia(byteArrayOf(1, 2, 3), MediaPurpose.VOICE) },
        case("uploadMedia") { uploadMedia(byteArrayOf(1, 2, 3), MediaPurpose.FILE, FileDto("Compte rendu.pdf", 3, "application/pdf")) },
        case("uploadMedia") { uploadMedia(byteArrayOf(1, 2, 3), MediaPurpose.AVATAR) },
        case("uploadMedia") { uploadMedia(byteArrayOf(1, 2, 3), MediaPurpose.BANNER) },
        case("uploadVideo") {
            val video = File.createTempFile("contract", ".mp4").apply { writeBytes(byteArrayOf(1, 2, 3)); deleteOnExit() }
            uploadVideo(video, byteArrayOf(4, 5, 6))
        },
        case("uploadVideo") {
            val video = File.createTempFile("contract", ".mp4").apply { writeBytes(byteArrayOf(1, 2, 3)); deleteOnExit() }
            uploadVideo(video, null)
        },
        case("gifsTrending") { gifsTrending(2) },
        case("gifsSearch") { gifsSearch("chat drôle", 1) },
        case("uploadGif") { uploadGif("klipy-123") },
        case("summary") { summary(C) },
        case("history") { history(C, 100) },
        case("quickReactions") { quickReactions() },
        case("setQuickReactions") { setQuickReactions(listOf("👍", "😂")) },
        case("setQuickReactions") { setQuickReactions(null) },
        case("setQuickReactions") { setQuickReactions(listOf("🔥"), C) },
        case("setGroupQuickReactions") { setGroupQuickReactions(listOf("🎉"), C) },
        case("setGroupQuickReactions") { setGroupQuickReactions(null, C) },
        case("leaderboard") { leaderboard(C) },
        case("myStats") { myStats(StatsPeriod.WEEK) },
        case("myStats") { myStats(StatsPeriod.MONTH) },
        case("myStats") { myStats(StatsPeriod.ALL) },
        case("settings") { settings() },
        case("updateSettings") { updateSettings(Requests.settings(showOthersStyles = false, autoSavePhotos = true)) },
        case("updateConversationSettings") { updateConversationSettings(C, Requests.conversationSettings(true)) },
        case("updateConversationSettings") { updateConversationSettings(C, Requests.conversationSettings(null)) },
        case("setConversationAutoSave") { setConversationAutoSave(C, false) },
        case("setConversationAutoSave") { setConversationAutoSave(C, null) },
        case("shared") { shared(C, SharedTab.MEDIA) },
        case("shared") { shared(C, SharedTab.FILES, before = 300, limit = 20) },
        case("shared") { shared(C, SharedTab.LINKS) },
        case("aiMemory") { aiMemory(C) },
        case("searchMessages") { searchMessages("pique-nique") },
        case("searchMessages") { searchMessages("à demain", C, M, 10) },
        case("searchMessages") { searchMessages("apéro", C, null, 30, includeBijoux = true) },
        case("askAi") { askAi("Qui vient samedi ?") },
        case("askAi") { askAi("Qui vient samedi ?", C) },
        case("bijoux") { bijoux("upcoming", null) },
        case("bijoux") { bijoux("past", "2026-10-01T00:00:00Z") },
        case("bijou") { bijou(B) },
        case("conversationBijoux") { conversationBijoux(C) },
        case("createBijou") { createBijou(Requests.createBijou("client-5", form, M, C, listOf(U), true, S)) },
        case("createBijou") { createBijou(Requests.createBijou("client-6", BijouForm("Apéro", Instant.parse("2026-12-01T18:00:00Z")), null, null, emptyList(), false, null)) },
        case("updateBijou") { updateBijou(B, Requests.updateBijou(bijou, form, Change.Set(M))) },
        case("updateBijou") { updateBijou(B, Requests.updateBijou(bijou.copy(description = "x", location = "y", endsAt = form.startsAt), form.copy(description = null, location = null, endsAt = null), Change.Remove)) },
        case("respondBijou") { respondBijou(B, "maybe") },
        case("inviteToBijou") { inviteToBijou(B, listOf(U)) },
        case("uninviteFromBijou") { uninviteFromBijou(B, U) },
        case("shareBijou") { shareBijou(B, C, "client-7", true) },
        case("shareBijou") { shareBijou(B, C, "client-8", null) },
        case("cancelBijou") { cancelBijou(B) },
        case("bijouSuggestions") { bijouSuggestions() },
        case("dismissBijouSuggestion") { dismissBijouSuggestion(S) },
        case("calendarFeed") { calendarFeed() },
        case("resetCalendarFeed") { resetCalendarFeed() },
        case("commands") { commands() },
        case("bijouDraft") { bijouDraft("/bijou pique-nique samedi midi") },
        case("createReminder") { createReminder(C, "client-9", "/rappel demain 9h appeler mamie", M) },
        case("createReminder") { createReminder(C, "client-10", "/rappelperso dans 2 heures", null) },
        case("myReminders") { myReminders() },
        case("deleteReminder") { deleteReminder(R) },
        case("createInvite") { createInvite(1) },
        case("createInvite") { createInvite(10) },
        case("createInvite") { createInvite(10, days = 30) },
        case("invites") { invites() },
        case("revokeInvite") { revokeInvite("9f86d081884c7d65") },
        case("translateMessage") { translateMessage(M, "anglais", "fr-FR") },
        case("translateMessage") { translateMessage(M, null, null) },
        case("translationLanguages") { translationLanguages() },
    )

    @Test
    fun everyRequestIsOneTheServerDescribes() = runBlocking<Unit> {
        val problems = mutableListOf<String>()
        val used = sortedSetOf<String>()
        for (case in cases) {
            server.enqueue(MockResponse.Builder().code(204).build())
            // The 204 does not decode into most answers: only the request matters here.
            runCatching { case.call(client) }
            val request = server.takeRequest(5, TimeUnit.SECONDS)
            if (request == null) {
                problems += "${case.method}: sent nothing"
                continue
            }
            val url = request.url
            val verdict = oracle.check(
                method = request.method,
                encodedPath = url.encodedPath,
                query = url.queryParameterNames.flatMap { name -> url.queryParameterValues(name).map { name to it } },
                contentType = request.headers["Content-Type"],
                body = request.body?.toByteArray() ?: ByteArray(0),
                authorized = request.headers["Authorization"] == "Bearer tok",
            )
            verdict.operation?.let(used::add)
            problems += verdict.problems.map { "${case.method}: $it" }
        }
        assertTrue("requests the server's description does not allow:\n" + problems.joinToString("\n"), problems.isEmpty())
        // Not a failure: the routes this app does not call (agents, OAuth, the web session…), for the record.
        println("Routes Android does not call:\n" + (oracle.operations - used).sorted().joinToString("\n") { "  $it" })
    }

    /** A method added to [ApiClient] without a case here would go unchecked. */
    @Test
    fun everyMethodHasACase() {
        // Without the compiler's own methods (the `name$default` of default arguments).
        val methods = ApiClient::class.java.declaredMethods.filterNot { it.isSynthetic || '$' in it.name }.map { it.name }.toSortedSet()
        assertEquals(sortedSetOf<String>(), methods - cases.map { it.method }.toSet())
    }

    /** The oracle itself refuses what the server would not take. */
    @Test
    fun theOracleRefusesWhatTheServerWouldNotTake() {
        fun problems(method: String, path: String, body: String = "", query: List<Pair<String, String?>> = emptyList(), authorized: Boolean = true) =
            oracle.check(method, path, query, if (body.isEmpty()) null else "application/json", body.toByteArray(), authorized).problems

        assertEquals(emptyList<String>(), problems("PUT", "/conversations/$C/read", """{"seq":3}"""))
        assertTrue(problems("GET", "/nope").isNotEmpty())
        assertTrue(problems("DELETE", "/sync").isNotEmpty())
        assertTrue(problems("GET", "/sync", query = listOf("since" to "0", "after" to "1")).isNotEmpty())
        assertTrue(problems("GET", "/sync", query = listOf("since" to "soon")).isNotEmpty())
        assertTrue(problems("GET", "/sync").isNotEmpty())
        assertTrue(problems("PUT", "/conversations/$C/read", """{"seq":3,"extra":true}""").isNotEmpty())
        assertTrue(problems("PUT", "/conversations/$C/read", """{"seq":"3"}""").isNotEmpty())
        assertTrue(problems("PUT", "/conversations/$C/read", "{}").isNotEmpty())
        assertTrue(problems("POST", "/auth/logout", "{}").isNotEmpty())
        assertTrue(problems("GET", "/devices", authorized = false).isNotEmpty())
    }

    private companion object {
        const val C = "c0000000-0000-4000-8000-000000000001"
        const val M = "a0000000-0000-4000-8000-000000000002"
        const val U = "b0000000-0000-4000-8000-000000000003"
        const val D = "d0000000-0000-4000-8000-000000000004"
        const val B = "e0000000-0000-4000-8000-000000000005"
        const val O = "f0000000-0000-4000-8000-000000000006"
        const val S = "a1000000-0000-4000-8000-000000000007"
        const val R = "a2000000-0000-4000-8000-000000000008"
    }
}

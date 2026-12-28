package com.riento.bije.kit.presentation

import android.graphics.Bitmap
import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.UploadResponse
import com.riento.bije.kit.net.MediaPurpose
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.session.InMemoryTokenStore
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.ShareRefusal
import com.riento.bije.kit.session.SharedMessage
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.shareSuggestions
import com.riento.bije.kit.waitUntil
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Base64
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

/** Sharing to Bije from another app: shared rules (`contract/cases/share.json`), preparation and queueing. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ShareTest {
    private val cases = Json.parseToJsonElement(
        File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/share.json").readText(),
    ).jsonObject

    private fun list(key: String) = cases.getValue(key).jsonArray.map { it.jsonObject }
    private fun strings(o: JsonObject, key: String) = o.getValue(key).jsonArray.map { it.jsonPrimitive.content }

    /** `text`, or `text_repeat` (`unit` written `count` times) for the long ones. */
    private fun text(o: JsonObject, key: String): String {
        o[key]?.let { return it.jsonPrimitive.content }
        val repeat = o.getValue("${key}_repeat").jsonObject
        return repeat.getValue("unit").jsonPrimitive.content.repeat(repeat.getValue("count").jsonPrimitive.int)
    }

    @Test
    fun initialTextMatchesTheSharedCases() {
        val items = list("initial_text")
        assertTrue(items.isNotEmpty())
        for (case in items) {
            assertEquals(case.toString(), case.getValue("text").jsonPrimitive.content, ShareText.initial(strings(case, "texts"), strings(case, "urls")))
        }
    }

    @Test
    fun kindsMatchTheSharedCases() {
        for (case in list("kinds")) {
            val expected = ShareKind.valueOf(case.getValue("kind").jsonPrimitive.content.uppercase())
            assertEquals(case.toString(), expected, ShareKind.of(case.getValue("mime").jsonPrimitive.content))
        }
    }

    @Test
    fun plansMatchTheSharedCases() {
        val plans = list("plans")
        assertTrue(plans.size >= 10)
        for (case in plans) {
            val name = case.getValue("name").jsonPrimitive.content
            val attachments = case.getValue("attachments").jsonArray.map {
                val o = it.jsonObject
                ShareAttachment(o.getValue("name").jsonPrimitive.content, o.getValue("size").jsonPrimitive.long,
                    ShareKind.valueOf(o.getValue("kind").jsonPrimitive.content.uppercase()))
            }
            val text = text(case, "text")
            val refusal = SharePlan.refusal(text, attachments)
            if (case.containsKey("refusal")) {
                assertEquals(name, case.getValue("refusal").jsonPrimitive.content, refusal)
                continue
            }
            assertNull(name, refusal)
            val expected = case.getValue("messages").jsonArray.map {
                val o = it.jsonObject
                when (o.getValue("kind").jsonPrimitive.content) {
                    "text" -> SharePlan.Message.Text(text(o, "body"))
                    else -> SharePlan.Message.Attachment(o.getValue("index").jsonPrimitive.int, o.getValue("caption").jsonPrimitive.content)
                }
            }
            assertEquals(name, expected, SharePlan.messages(text, attachments.size))
        }
    }

    private fun string(o: JsonObject, key: String) = o[key]?.jsonPrimitive?.contentOrNull

    @Test
    fun theSheetOpensOnTheSuggestionLikeTheSharedCases() {
        val items = list("suggested")
        assertTrue(items.isNotEmpty())
        for (case in items) {
            val conversations = strings(case, "conversations").map { ConversationListItem(it, true, it, null, 0, false, null, Make.t0) }
            val opening = ShareSuggestions.opening(conversations, string(case, "suggested"))
            assertEquals(case.toString(), string(case, "selected"), opening.selected)
            assertEquals(case.toString(), strings(case, "order"), opening.conversations.map { it.id })
        }
    }

    @Test
    fun placeholdersMatchTheSharedCases() {
        val items = list("placeholders")
        assertTrue(items.isNotEmpty())
        for (case in items) {
            val expected = string(case, "initials")?.let(ShareSuggestions.Placeholder::Initials)
                ?: string(case, "drawn_emoji")?.let(ShareSuggestions.Placeholder::Emoji)
                ?: ShareSuggestions.Placeholder.Group
            val drawn = ShareSuggestions.placeholder(case.getValue("group").jsonPrimitive.boolean, string(case, "title")!!, string(case, "emoji"))
            assertEquals(case.toString(), expected, drawn)
        }
    }

    /** The system's share sheet: the most recent conversations, never the one with a person I blocked (#3). */
    @Test
    fun theMostRecentConversationsAreOfferedWithoutTheBlockedOnes() {
        val store = Store.inMemory()
        val groups = (1..9).map { Make.conversation("g$it", lastSeq = 0, createdAt = Make.t0.plusSeconds(it.toLong())) }
        val direct = Make.conversation("d", kind = "direct", createdAt = Make.t0.plusSeconds(60))
        val snapshot = Make.snapshot()
        store.applySnapshot(
            snapshot.copy(
                conversations = groups + direct,
                members = groups.map { Make.member(it.id, Make.ME) } + Make.member("d", Make.ME) + Make.member("d", "tom"),
            ),
            cursor = 1,
        )
        assertEquals(listOf("d", "g9", "g8", "g7", "g6", "g5", "g4", "g3"), store.shareSuggestions(Make.ME).map { it.id })
        store.replaceSettings(SettingsDto(blockedUserIds = listOf("tom")))
        assertEquals(listOf("g9", "g8", "g7", "g6", "g5", "g4", "g3", "g2"), store.shareSuggestions(Make.ME).map { it.id })
    }

    private fun png(width: Int, height: Int): ByteArray =
        ByteArrayOutputStream().also { Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()

    /** « GIF animé, 2 images » of `contract/cases/animated_images.json`: the server keeps it as is. */
    private val animatedGif = Base64.getDecoder().decode(
        "R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7",
    )

    @Test
    fun aPhotoIsPreparedAsAJpeg() {
        val message = SharedMessage.attachment(png(3000, 1000), "IMG_1.png", "image/png", "Les vacances")
        message as SharedMessage.Photo
        assertEquals(0xFF.toByte(), message.jpeg[0])
        assertEquals(0xD8.toByte(), message.jpeg[1])
        assertEquals("Les vacances", message.caption)
    }

    @Test
    fun anAnimatedGifLeavesAsIs() {
        val message = SharedMessage.attachment(animatedGif, "chat.gif", "image/gif", "")
        message as SharedMessage.Animated
        assertArrayEquals(animatedGif, message.data)
        assertEquals("image/gif", message.info.mime)
    }

    @Test
    fun aPhotoThePhotoPathRefusesLeavesAsAFile() {
        val garbage = byteArrayOf(1, 2, 3, 4)
        val message = SharedMessage.attachment(garbage, "cassée.heic", "image/heic", "Légende")
        message as SharedMessage.File
        assertArrayEquals(garbage, message.data)
        assertEquals("cassée.heic", message.name)
        assertEquals("image/heic", message.mime)
        assertEquals("Légende", message.caption)
    }

    @Test
    fun anotherTypeOfVideoAndAFileLeaveAsTheyAreWithinTheLimits() {
        val video = SharedMessage.attachment(byteArrayOf(9, 9), "clip.webm", "video/webm", "")
        assertTrue(video is SharedMessage.File)
        try {
            SharedMessage.attachment(ByteArray(25_000_001), "clip.webm", "video/webm", "")
            fail("over 25 Mo")
        } catch (e: ShareRefusal) {
            assertEquals("« clip.webm » est trop gros : 25 Mo au plus.", UserFacingError.message(e))
        }
        try {
            SharedMessage.attachment(ByteArray(0), "notes.txt", "text/plain", "")
            fail("empty")
        } catch (e: ShareRefusal) {
            assertEquals("« notes.txt » est vide.", e.text)
        }
    }

    /** #356: a shared MP4, MOV or M4V is refused in the sheet while it is prepared, by its name. */
    @Test
    fun videoRefusalsNameTheVideo() {
        assertEquals("« IMG_0042.MOV » est trop longue : 5 minutes au plus.", SharePlan.videoRefusal(SharePlan.VideoProblem.TOO_LONG, "IMG_0042.MOV"))
        assertEquals("Impossible de préparer « IMG_0042.MOV ».", SharePlan.videoRefusal(SharePlan.VideoProblem.FAILED, "IMG_0042.MOV"))
        assertEquals("« IMG_0042.MOV » est trop lourde : 100 Mo au plus.", SharePlan.videoRefusal(SharePlan.VideoProblem.TOO_HEAVY, "IMG_0042.MOV"))
        assertEquals("an empty video", "« IMG_0.MOV » est vide.", SharePlan.refusal("", listOf(ShareAttachment("IMG_0.MOV", 0, ShareKind.VIDEO))))
    }

    /** #356: a prepared shared video goes through the outbox as a `video` message, its file and poster uploaded. */
    @Test
    fun aSharedVideoLeavesAsAVideoMessage() {
        val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
        val api = FakeApiClient()
        val mp4 = File.createTempFile("shared", ".mp4").apply { writeBytes(byteArrayOf(1, 2, 3)) }
        val poster = byteArrayOf(7, 7)
        var uploaded: Pair<ByteArray, ByteArray?>? = null
        api.videoUploadHandler = { data, sentPoster -> uploaded = data to sentPoster; UploadResponse("v1", 720, 1280, data.size, "video/mp4") }
        api.sendHandler = { sent ->
            MessageDto(id = "s1", conversationId = sent.conversationId, seq = 1, authorId = Make.ME, kind = sent.kind,
                body = sent.body ?: "", mediaId = sent.mediaId, clientId = sent.clientId, createdAt = Make.t0)
        }
        val live = LiveSession(Make.ME, "http://localhost:8080", store, api, InMemoryTokenStore("tok"), FakeSocketClient())
        try {
            val dto = com.riento.bije.kit.model.VideoDto(42_000, 720, 1280, 3, "video/mp4", poster = true)
            runBlocking { live.queueShared(SharedMessage.Video(mp4.absolutePath, poster, dto, " Le premier pas "), "g") }
            assertTrue("nothing leaves before sendQueued", api.sent.isEmpty())
            live.sendQueued()
            waitUntil("the video is sent") { api.sent.size == 1 }
            assertEquals("video", api.sent.single().kind)
            assertEquals("Le premier pas", api.sent.single().body)
            assertEquals("v1", api.sent.single().mediaId)
            assertArrayEquals(byteArrayOf(1, 2, 3), uploaded!!.first)
            assertArrayEquals(poster, uploaded!!.second)
        } finally {
            live.stop()
            mp4.delete()
        }
    }

    @Test
    fun queuedSharesLeaveInTheirOrderOnlyWhenSent() {
        val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
        val api = FakeApiClient()
        var media = 0
        api.uploadHandler = { data, purpose -> media += 1; UploadResponse("m$media", 0, 0, data.size, if (purpose == MediaPurpose.FILE) "application/pdf" else "image/jpeg") }
        var seq = 0L
        api.sendHandler = { sent ->
            seq += 1
            MessageDto(id = "s$seq", conversationId = sent.conversationId, seq = seq, authorId = Make.ME, kind = sent.kind,
                body = sent.body ?: "", mediaId = sent.mediaId, clientId = sent.clientId, createdAt = Make.t0)
        }
        val live = LiveSession(Make.ME, "http://localhost:8080", store, api, InMemoryTokenStore("tok"), FakeSocketClient())
        try {
            runBlocking {
                live.queueShared(SharedMessage.Photo(png(10, 10), " Trois "), "g")
                live.queueShared(SharedMessage.File(byteArrayOf(1), "devis.pdf", "application/pdf", ""), "g")
                live.queueShared(SharedMessage.Text("  "), "g")
                live.queueShared(SharedMessage.Text("Fin"), "g")
            }
            assertTrue("nothing leaves before sendQueued", api.sent.isEmpty())
            live.sendQueued()
            waitUntil("three sends") { api.sent.size == 3 }
            assertEquals(listOf("image", "file", "text"), api.sent.map { it.kind })
            assertEquals(listOf("Trois", "", "Fin"), api.sent.map { it.body })
            assertEquals(listOf("m1", "m2", null), api.sent.map { it.mediaId })
        } finally {
            live.stop()
        }
    }
}


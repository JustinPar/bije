package com.riento.bije.kit.sync

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.UploadResponse
import com.riento.bije.kit.model.VideoDto
import com.riento.bije.kit.net.Multipart
import com.riento.bije.kit.presentation.LocalAlert
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.presentation.MessageText
import com.riento.bije.kit.presentation.SharedItems
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.runBlocking
import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Video messages in the kit (spec 2026-11-12): decoding, store, outbox (poster then file) and texts. */
@RunWith(RobolectricTestRunner::class)
class VideoSendTest {
    private val video = VideoDto(42_000, 720, 1280, 8_421_337, "video/mp4", poster = true)
    private val dir: File = Files.createTempDirectory("bije-videos").toFile()

    private fun file(bytes: ByteArray = byteArrayOf(0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70)) =
        File.createTempFile("video", ".mp4", dir).apply { writeBytes(bytes) }

    @Test
    fun decodesTheContractExample() {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        val message = BijeJson.decodeFromString(MessageDto.serializer(), File(fixtures, "video_message.json").readText())
        assertEquals("video", message.kind)
        assertEquals("Le premier pas de Jules", message.body)
        assertEquals(video, message.video)
        val upload = BijeJson.decodeFromString(UploadResponse.serializer(), File(fixtures, "upload_video.json").readText())
        assertEquals(UploadResponse("6c5b4a3f-2e1d-4c0b-9a8f-7e6d5c4b3a2f", 720, 1280, 8_421_337, "video/mp4", 42_000), upload)
        assertEquals("the message carries the uploaded media", upload.id, message.mediaId)
        // Every other example says `"video": null`.
        assertNull(BijeJson.decodeFromString(MessageDto.serializer(), File(fixtures, "file_message.json").readText()).video)
    }

    @Test
    fun videoSurvivesTheStoreAndPreviews() {
        val store = Store.inMemory()
        val message = Make.message("v1", "g", seq = 1, body = "", kind = "video").copy(mediaId = "a1", video = video)
        val reply = Make.message("t1", "g", seq = 2, body = "Trop bien", replyTo = "v1")
        val newest = message.copy(id = "v2", seq = 3, body = "Le premier pas")
        store.applySnapshot(Make.snapshot(listOf(message, reply, newest)), cursor = 3)
        assertEquals(video, store.message("v1")?.video)
        assertEquals("🎬 Le premier pas", store.db.read { Queries.conversationList(it, Make.ME) }.single().lastMessage?.text)
        val quote = store.db.read { Queries.messagePage(it, "g", Make.ME, 50) }.first { it.message.id == "t1" }.reply
        assertEquals("🎬 Vidéo (0:42)", quote?.text)
    }

    @Test
    fun videoIsUploadedWithItsPosterThenSent() = runBlocking<Unit> {
        val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
        val mp4 = file()
        val poster = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1)
        val clientId = store.enqueueVideo("g", mp4.absolutePath, poster, video, "Le premier pas", null, Make.ME)
        val pending = store.message(MessageRecord.localId(clientId))!!
        assertEquals("video", pending.kind)
        assertEquals(video, pending.video)
        assertEquals(DeliveryStatus.PENDING, pending.status)
        assertArrayEquals("the pending bubble shows the poster", poster, store.db.read { Queries.messagePage(it, "g", Make.ME, 50) }.single().pendingImage)
        val api = FakeApiClient()
        api.videoUploadHandler = { data, sentPoster ->
            assertArrayEquals(mp4.readBytes(), data)
            assertArrayEquals(poster, sentPoster)
            UploadResponse("a1", 720, 1280, data.size, "video/mp4", durationMs = 42_000)
        }
        api.sendHandler = { sent ->
            MessageDto(id = "s1", conversationId = sent.conversationId, seq = 1, authorId = Make.ME, kind = sent.kind,
                body = sent.body ?: "", mediaId = sent.mediaId, clientId = sent.clientId, createdAt = Make.t0, video = video)
        }
        val progress = mutableListOf<Double?>()
        Outbox(api, store, onProgress = { _, value -> progress += value?.fraction }).flush()
        assertTrue(api.calls.contains("upload:video"))
        assertEquals("video", api.sent.single().kind)
        assertEquals("a1", api.sent.single().mediaId)
        assertEquals("Le premier pas", api.sent.single().body)
        assertEquals(listOf(0.5, 1.0, null), progress)
        assertEquals(DeliveryStatus.SENT, store.message("s1")?.status)
        assertNull(store.outboxItem(clientId))
        assertFalse("the copy is deleted once sent", mp4.exists())
    }

    @Test
    fun aMissingCopyFailsTheMessageAndDiscardDeletesTheCopy() = runBlocking<Unit> {
        val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
        val gone = file().also { it.delete() }
        val lost = store.enqueueVideo("g", gone.absolutePath, null, video, "", null, Make.ME)
        val api = FakeApiClient()
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.FAILED, store.message(MessageRecord.localId(lost))?.status)
        assertFalse(api.calls.contains("upload:video"))

        val kept = file()
        val other = store.enqueueVideo("g", kept.absolutePath, null, video, "", null, Make.ME)
        val orphan = file()
        store.pruneOutboxVideos(dir)
        assertTrue("a queued video stays", kept.exists())
        assertFalse("a file no entry needs goes", orphan.exists())
        store.discardOutbox(other)
        assertFalse(kept.exists())
    }

    @Test
    fun multipartSendsPurposeThenPosterThenFile() {
        val mp4 = file(byteArrayOf(9, 8, 7))
        val body = Multipart.video(mp4, byteArrayOf(1, 2), "XYZ")
        val text = Buffer().also { body.writeTo(it) }.readByteArray().toString(Charsets.ISO_8859_1)
        val purpose = text.indexOf("name=\"purpose\"\r\n")
        val poster = text.indexOf("name=\"poster\"; filename=\"poster.jpg\"")
        val video = text.indexOf("name=\"file\"; filename=\"video.mp4\"")
        assertTrue(text, purpose in 0 until poster && poster < video)
        assertTrue(text, text.contains("\r\n\r\nvideo\r\n"))
        assertTrue(text, text.contains("Content-Type: image/jpeg"))
        assertTrue(text, text.contains("Content-Type: video/mp4"))
        assertFalse("no poster part without a poster", Buffer().also { Multipart.video(mp4, null, "XYZ").writeTo(it) }.readUtf8().contains("poster"))
    }

    @Test
    fun textsElsewhere() {
        val message = Make.message("v1", "g", seq = 1, body = "", kind = "video", createdAt = Make.t0).copy(mediaId = "a1", video = video)
        val alert = LocalAlert.content(
            message, Make.ME, "Moi", listOf("Tom"), "Tom", true, LocalAlert.Conversation("direct", null, null), now = Make.t0.plusSeconds(5),
        )
        assertEquals("🎬 Vidéo (0:42)", alert?.body)
        assertEquals("🎬", MessageSearch.pictogram(message, ""))
        val label = MessageText.accessibilityLabel("Léa", false, Make.t0, "video", "Jules", false, DeliveryStatus.SENT, video = video)
        assertTrue(label, label.endsWith(" : Vidéo, 0:42. Jules"))
        assertTrue(SharedItems.mediaLabel(message, "Léa").startsWith("Vidéo (0:42) de Léa, "))
    }
}

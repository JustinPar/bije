package com.riento.bije.kit.presentation

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.UploadResponse
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.MediaPurpose
import com.riento.bije.kit.net.Multipart
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.sync.Outbox
import java.io.File
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** File messages in the kit: shared display rules, store, outbox and texts. */
@RunWith(RobolectricTestRunner::class)
class FileAttachmentTest {
    private val pdf = FileDto("rapport.pdf", 1_234_567, "application/pdf")

    private fun cases(key: String) =
        Json.parseToJsonElement(
            File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/files.json").readText(),
        ).jsonObject.getValue(key).jsonArray.map { it.jsonObject }

    /** Shared cases (`contract/cases/files.json`): every client shows the same size. */
    @Test
    fun sizesMatchTheSharedCases() {
        val sizes = cases("sizes")
        assertTrue(sizes.isNotEmpty())
        for (case in sizes) {
            val bytes = case.getValue("bytes").jsonPrimitive.long
            assertEquals("$bytes", case.getValue("label").jsonPrimitive.content, FileAttachment.size(bytes))
        }
    }

    /** Shared cases (`contract/cases/files.json`): every client shows the same type. */
    @Test
    fun typesMatchTheSharedCases() {
        val types = cases("types")
        assertTrue(types.isNotEmpty())
        for (case in types) {
            val name = case.getValue("name").jsonPrimitive.content
            assertEquals(name, case.getValue("label").jsonPrimitive.content, FileAttachment.type(name))
        }
    }

    @Test
    fun refusals() {
        assertEquals("Ce fichier est vide.", FileAttachment.refusal(0))
        assertNull(FileAttachment.refusal(1))
        assertNull(FileAttachment.refusal(FileAttachment.MAX_FILE_BYTES))
        assertEquals("Ce fichier est trop gros : 25 Mo au plus.", FileAttachment.refusal(FileAttachment.MAX_FILE_BYTES + 1))
    }

    @Test
    fun detailsAndShownName() {
        assertEquals("PDF · 1,2 Mo", FileAttachment.details(pdf))
        assertEquals("rapport.pdf", FileAttachment.shownName("rapport.pdf"))
        val long = "a".repeat(100) + ".pdf"
        val shown = FileAttachment.shownName(long)
        assertEquals(FileAttachment.SHOWN_NAME_MAX, shown.length)
        assertTrue(shown.contains("…"))
        assertTrue("the type stays visible", shown.endsWith("aaa.pdf"))
        assertEquals("cut between characters, never inside one", "😀".repeat(4) + "…" + "😀".repeat(2), FileAttachment.shownName("😀".repeat(10), 7))
    }

    @Test
    fun localNames() {
        assertEquals("Compte rendu été 2026.pdf", FileAttachment.localName("Compte rendu été 2026.pdf"))
        assertEquals("a_b_c.txt", FileAttachment.localName("a/b\\c.txt"))
        assertEquals("fichier", FileAttachment.localName(".."))
        assertEquals("fichier", FileAttachment.localName(" "))
        val long = FileAttachment.localName("é".repeat(200) + ".docx")
        assertTrue(long.toByteArray().size <= 120)
        assertTrue(long.endsWith("é.docx"))
        assertEquals(120, FileAttachment.localName("x".repeat(300)).length)
    }

    @Test
    fun previews() {
        assertEquals("📎 rapport.pdf", Queries.previewText("file", "la légende", false, fileName = "rapport.pdf"))
        assertEquals("📎 fichier", Queries.previewText("file", "", false))
        assertEquals("Message supprimé", Queries.previewText("file", "", true, fileName = "rapport.pdf"))
        assertEquals("📎 Le devis", ReactionStats.starText("file", " Le devis "))
        assertEquals("📎 Fichier", ReactionStats.starText("file", ""))
    }

    @Test
    fun spokenLabel() {
        val label = MessageText.accessibilityLabel(
            "Léa", false, Make.t0, "file", "Le **compte rendu**", false, DeliveryStatus.SENT, file = pdf,
        )
        assertTrue(label, label.endsWith(" : Fichier rapport.pdf, PDF, 1,2 Mo. Le compte rendu"))
        val bare = MessageText.accessibilityLabel("Léa", false, Make.t0, "file", "", false, DeliveryStatus.SENT, file = pdf)
        assertTrue(bare, bare.endsWith(" : Fichier rapport.pdf, PDF, 1,2 Mo"))
        val deleted = MessageText.accessibilityLabel("Léa", false, Make.t0, "file", "", true, DeliveryStatus.SENT)
        assertTrue(deleted, deleted.endsWith(" : Message supprimé"))
    }

    @Test
    fun localAlertShowsTheNameNotTheCaption() {
        val message = Make.message("f1", "g", seq = 1, body = "la légende", kind = "file", createdAt = Make.t0).copy(file = pdf)
        val content = LocalAlert.content(
            message, Make.ME, "Moi", listOf("Tom"), "Tom", true,
            LocalAlert.Conversation("direct", null, null), now = Make.t0.plusSeconds(5),
        )
        assertEquals("📎 rapport.pdf", content?.body)
        val long = message.copy(file = pdf.copy(name = "x".repeat(200)))
        val body = LocalAlert.content(
            long, Make.ME, "Moi", listOf("Tom"), "Tom", true,
            LocalAlert.Conversation("direct", null, null), now = Make.t0.plusSeconds(5),
        )?.body
        assertEquals("📎 " + "x".repeat(LocalAlert.BODY_MAX_CHARS - 2) + "…", body)
    }

    @Test
    fun multipartForAFile() {
        val body = Multipart.body(byteArrayOf(0x25, 0x50), MediaPurpose.FILE, "XYZ", FileDto("Été \"2026\".pdf", 2, "application/pdf"))
        val text = String(body.data, Charsets.UTF_8)
        assertTrue(text.contains("name=\"purpose\"\r\n\r\nfile\r\n"))
        assertTrue(text, text.contains("--XYZ\r\nContent-Disposition: form-data; name=\"file_name\"\r\n\r\nÉté \"2026\".pdf\r\n--XYZ\r\n"))
        assertTrue(text, text.contains("name=\"file\"; filename=\"_t_ _2026_.pdf\"\r\nContent-Type: application/pdf\r\n\r\n%P\r\n--XYZ--\r\n"))
        // A type that does not look like `type/subtype` never reaches the header.
        val odd = String(Multipart.body(byteArrayOf(1), MediaPurpose.FILE, "XYZ", FileDto("a", 1, "text/plain\r\nX: y")).data)
        assertTrue(odd.contains("Content-Type: application/octet-stream\r\n"))
        // Photos and voice messages keep their parts as before.
        assertFalse(String(Multipart.body(byteArrayOf(1), MediaPurpose.MESSAGE, "XYZ").data).contains("file_name"))
    }

    @Test
    fun fileSurvivesTheStoreAndPreviews() {
        val store = Store.inMemory()
        val message = Make.message("f1", "g", seq = 1, body = "la légende", kind = "file").copy(mediaId = "a1", file = pdf)
        val reply = Make.message("t1", "g", seq = 2, body = "Merci", replyTo = "f1")
        val newest = message.copy(id = "f2", seq = 3)
        store.applySnapshot(Make.snapshot(listOf(message, reply, newest)), cursor = 3)
        assertEquals(pdf, store.message("f1")?.file)
        val preview = store.db.read { Queries.conversationList(it, Make.ME) }.single().lastMessage?.text
        assertEquals("📎 rapport.pdf", preview)
        val quote = store.db.read { Queries.messagePage(it, "g", Make.ME, 50) }.first { it.message.id == "t1" }.reply
        assertEquals("📎 rapport.pdf", quote?.text)
    }

    @Test
    fun fileIsUploadedAsAFileThenSent() = runBlocking<Unit> {
        val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
        val bytes = byteArrayOf(0x25, 0x50, 0x44, 0x46)
        val clientId = store.enqueueFile("g", bytes, "rapport.pdf", "application/pdf", "Le compte rendu", null, Make.ME)
        val pending = store.message(MessageRecord.localId(clientId))!!
        assertEquals("file", pending.kind)
        assertEquals("Le compte rendu", pending.body)
        assertEquals(FileDto("rapport.pdf", 4, "application/pdf"), pending.file)
        assertNull("a file has no pending thumbnail", store.db.read { Queries.messagePage(it, "g", Make.ME, 50) }.single().pendingImage)
        val api = FakeApiClient()
        api.uploadHandler = { data, purpose ->
            assertEquals(MediaPurpose.FILE, purpose)
            assertArrayEquals(bytes, data)
            UploadResponse("a1", 0, 0, 4, "application/pdf", fileName = "rapport.pdf")
        }
        api.sendHandler = { sent ->
            MessageDto(id = "s1", conversationId = sent.conversationId, seq = 1, authorId = Make.ME, kind = sent.kind,
                body = sent.body ?: "", mediaId = sent.mediaId, clientId = sent.clientId, createdAt = Make.t0, file = FileDto("rapport.pdf", 4, "application/pdf"))
        }
        val progress = mutableListOf<Double?>()
        Outbox(api, store, onProgress = { _, value -> progress += value?.fraction }).flush()
        assertEquals(FileDto("rapport.pdf", 4, "application/pdf"), api.uploadAttachments.single())
        assertEquals("file", api.sent.single().kind)
        assertEquals("a1", api.sent.single().mediaId)
        assertEquals("Le compte rendu", api.sent.single().body)
        assertEquals(listOf(0.5, 1.0, null), progress)
        assertEquals(DeliveryStatus.SENT, store.message("s1")?.status)
        assertEquals("rapport.pdf", store.message("s1")?.file?.name)
        assertNull("the copy leaves the outbox once sent", store.outboxItem(clientId))
    }

    @Test
    fun uploadedFileIsNotReuploadedAndTooLargeFails() = runBlocking<Unit> {
        val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
        store.enqueueFile("g", byteArrayOf(1), "a.bin", "application/octet-stream", "", null, Make.ME)
        val api = FakeApiClient()
        api.uploadHandler = { _, _ -> UploadResponse("a1", 0, 0, 1, "application/octet-stream", fileName = "a.bin") }
        api.sendHandler = { throw ApiError.Transport("offline") }
        Outbox(api, store).flush()
        api.sendHandler = { sent ->
            MessageDto(id = "s1", conversationId = sent.conversationId, seq = 1, authorId = Make.ME, kind = sent.kind,
                mediaId = sent.mediaId, clientId = sent.clientId, createdAt = Make.t0)
        }
        Outbox(api, store).flush()
        assertEquals(1, api.calls.count { it.startsWith("upload") })
        assertEquals("a1", api.sent.last().mediaId)

        val big = store.enqueueFile("g", byteArrayOf(2), "b.bin", "application/octet-stream", "", null, Make.ME)
        api.uploadHandler = { _, _ -> throw ApiError.Http(413, "media_too_large", "") }
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.FAILED, store.message(MessageRecord.localId(big))?.status)
    }
}

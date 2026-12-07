package com.riento.bije.kit.sync

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.UploadResponse
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.MediaPurpose
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.all
import com.riento.bije.kit.store.longOf
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import java.util.UUID

@RunWith(RobolectricTestRunner::class)
class OutboxTest {
    private val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
    private val api = FakeApiClient()

    /** A server that honours client_id idempotency like the real one (API contract section 9). */
    private val serverMessages = mutableMapOf<String, MessageDto>()
    private var nextSeq = 1L
    private val working: (com.riento.bije.kit.SentMessage) -> MessageDto = { request ->
        serverMessages.getOrPut(request.clientId) {
            MessageDto(
                id = "s$nextSeq", conversationId = request.conversationId, seq = nextSeq, authorId = Make.ME, kind = request.kind,
                body = request.body ?: "", mediaId = request.mediaId, replyToId = request.replyToId, clientId = request.clientId,
                createdAt = Make.t0,
            ).also { nextSeq++ }
        }
    }

    init {
        api.sendHandler = working
    }

    private fun rows(s: Store = store) = s.db.read { it.all("SELECT * FROM messages ORDER BY localOrder", map = MessageRecord::from) }
    private fun outboxCount() = store.db.read { it.longOf("SELECT COUNT(*) FROM outbox") }

    @Test
    fun enqueueShowsPendingRowImmediately() {
        val clientId = store.enqueueText("g", "Salut", null, Make.ME)
        val row = rows().first()
        assertEquals(DeliveryStatus.PENDING, row.status)
        assertNull(row.seq)
        assertEquals(clientId, row.clientId)
        assertEquals(clientId.lowercase(), clientId)
        UUID.fromString(clientId)
    }

    @Test
    fun flushSendsInOrderAndAcknowledges() = runBlocking<Unit> {
        val a = store.enqueueText("g", "un", null, Make.ME)
        val b = store.enqueueText("g", "deux", null, Make.ME)
        Outbox(api, store).flush()
        assertEquals(listOf(a, b), api.sent.map { it.clientId })
        assertEquals(listOf(DeliveryStatus.SENT, DeliveryStatus.SENT), rows().map { it.status })
        assertEquals(listOf(1L, 2L), rows().map { it.seq })
        assertEquals(0L, outboxCount())
    }

    @Test
    fun transientFailureStopsAndKeepsOrder() = runBlocking<Unit> {
        val a = store.enqueueText("g", "un", null, Make.ME)
        val b = store.enqueueText("g", "deux", null, Make.ME)
        api.sendHandler = { throw ApiError.Transport("offline") }
        Outbox(api, store).flush()
        assertEquals("stops at the first transient failure", listOf(a), api.sent.map { it.clientId })
        assertEquals(listOf(DeliveryStatus.PENDING, DeliveryStatus.PENDING), rows().map { it.status })
        api.sendHandler = working
        Outbox(api, store).flush()
        assertEquals(listOf(a, a, b), api.sent.map { it.clientId })
        assertEquals(listOf(DeliveryStatus.SENT, DeliveryStatus.SENT), rows().map { it.status })
    }

    @Test
    fun serverErrorIsTransientButClientErrorIsDefinitive() = runBlocking<Unit> {
        val bad = store.enqueueText("g", "refusé", null, Make.ME)
        val good = store.enqueueText("g", "ok", null, Make.ME)
        api.sendHandler = { if (it.clientId == bad) throw ApiError.Http(403, "not_member", "") else working(it) }
        Outbox(api, store).flush()
        assertEquals(listOf(DeliveryStatus.FAILED, DeliveryStatus.SENT), rows().map { it.status })
        assertEquals(listOf(bad, good), api.sent.map { it.clientId })
        val later = store.enqueueText("g", "plus tard", null, Make.ME)
        api.sendHandler = { throw ApiError.Http(503, "internal", "") }
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.PENDING, rows().last().status)
        assertEquals(later, rows().last().clientId)
    }

    /** `/traduire` (2026-11-04): each send carries the device's language. */
    @Test
    fun eachSendCarriesTheLocale() = runBlocking<Unit> {
        store.enqueueText("g", "/traduire", "m1", Make.ME)
        Outbox(api, store, locale = { "pt-BR" }).flush()
        assertEquals("pt-BR", api.sent.single().locale)
        store.enqueueText("g", "Salut", null, Make.ME)
        Outbox(api, store).flush()
        assertEquals(java.util.Locale.getDefault().toLanguageTag(), api.sent.last().locale)
    }

    /**
     * The AI could not translate (503 `ai_unavailable`, any 504): the translation fails for good, reported,
     * and the queue moves on. The same 503 on an ordinary text stays transient.
     */
    @Test
    fun aTranslationTheAiCannotMakeFails() = runBlocking<Unit> {
        val translate = store.enqueueText("g", "/traduire anglais Salut", null, Make.ME)
        val rewrite = store.enqueueText("g", "/rewrite de Salut", null, Make.ME)
        // A 504 without a JSON body (a proxy that cut the call): no `ai_timeout` code, the same failure.
        val cut = store.enqueueText("g", "/traduire es Salut", null, Make.ME)
        val good = store.enqueueText("g", "ok", null, Make.ME)
        api.sendHandler = {
            when (it.clientId) {
                translate -> throw ApiError.Http(503, "ai_unavailable", "")
                rewrite -> throw ApiError.Http(504, "ai_timeout", "")
                cut -> throw ApiError.Http(504, "http_504", "")
                else -> working(it)
            }
        }
        val failed = mutableListOf<String>()
        Outbox(api, store, onFailed = { item, _ -> failed += item.clientId }).flush()
        assertEquals(listOf(DeliveryStatus.FAILED, DeliveryStatus.FAILED, DeliveryStatus.FAILED, DeliveryStatus.SENT), rows().map { it.status })
        assertEquals(listOf(translate, rewrite, cut), failed)
        assertEquals(listOf(translate, rewrite, cut, good), api.sent.map { it.clientId })
        // Not a translation: the AI's 503 waits for the next flush like any 5xx.
        store.enqueueText("g", "salut /traduire anglais", null, Make.ME)
        api.sendHandler = { throw ApiError.Http(503, "ai_unavailable", "") }
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.PENDING, rows().last().status)
    }

    @Test
    fun retryResendsWithTheSameClientId() = runBlocking<Unit> {
        val clientId = store.enqueueText("g", "encore", null, Make.ME)
        api.sendHandler = { throw ApiError.Http(400, "bad_request", "") }
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.FAILED, rows().first().status)
        api.sendHandler = working
        store.retryOutbox(clientId)
        Outbox(api, store).flush()
        assertEquals(listOf(clientId, clientId), api.sent.map { it.clientId })
        assertEquals(DeliveryStatus.SENT, rows().first().status)
    }

    /** Killed after the server stored the message but before the answer arrived. */
    @Test
    fun killedMidSendThenRelaunchedReplaysWithoutDuplicate() = runBlocking<Unit> {
        val context = RuntimeEnvironment.getApplication()
        val name = "bije-outbox-${System.nanoTime()}.sqlite"
        val disk = Store.onDisk(context, name)
        disk.applySnapshot(Make.snapshot(), cursor = 1)
        val clientId = disk.enqueueText("g", "Tu es où ?", null, Make.ME)
        api.sendHandler = { working(it); throw ApiError.Transport("connection lost") }
        Outbox(api, disk).flush()
        val relaunched = Store.onDisk(context, name)
        assertEquals("still queued after relaunch", listOf(DeliveryStatus.PENDING), rows(relaunched).map { it.status })
        api.sendHandler = working
        Outbox(api, relaunched).flush()
        assertEquals("replayed with the same client_id", listOf(clientId, clientId), api.sent.map { it.clientId })
        assertEquals("the server kept one message", 1, serverMessages.size)
        val local = rows(relaunched)
        assertEquals("no local duplicate", 1, local.size)
        assertEquals("s1", local.first().id)
        assertEquals(DeliveryStatus.SENT, local.first().status)
        context.deleteDatabase(name)
    }

    @Test
    fun photoIsUploadedThenSentAndProgressReported() = runBlocking<Unit> {
        val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte())
        val clientId = store.enqueueImage("g", jpeg, caption = "Regarde", replyToId = null, authorId = Make.ME)
        assertArrayEquals(jpeg, store.pendingImageData(clientId))
        api.uploadHandler = { data, purpose ->
            assertEquals(MediaPurpose.MESSAGE, purpose)
            assertArrayEquals(jpeg, data)
            UploadResponse("media1", 10, 10, 3)
        }
        val progress = mutableListOf<Double?>()
        Outbox(api, store, onProgress = { _, value -> progress += value?.fraction }).flush()
        assertEquals("media1", api.sent.first().mediaId)
        assertEquals("image", api.sent.first().kind)
        assertEquals("Regarde", api.sent.first().body)
        assertEquals(listOf(0.5, 1.0, null), progress)
        assertNull(store.pendingImageData(clientId))
    }

    @Test
    fun uploadedPhotoIsNotReuploadedAfterSendFailure() = runBlocking<Unit> {
        store.enqueueImage("g", byteArrayOf(1), "", null, Make.ME)
        api.uploadHandler = { _, _ -> UploadResponse("media1", 1, 1, 1) }
        api.sendHandler = { throw ApiError.Transport("timeout") }
        Outbox(api, store).flush()
        api.sendHandler = working
        Outbox(api, store).flush()
        assertEquals(1, api.calls.count { it.startsWith("upload") })
        assertEquals(DeliveryStatus.SENT, rows().first().status)
    }

    private val mediaGone = ApiError.Http(400, "bad_request", "media must be one you uploaded")

    /** The server purges an upload attached to nothing after 24 h: a send retried later uploads again, once. */
    @Test
    fun aPurgedUploadIsUploadedAgainOnce() = runBlocking<Unit> {
        store.enqueueImage("g", byteArrayOf(1), "", null, Make.ME)
        var uploads = 0
        api.uploadHandler = { _, _ -> uploads++; UploadResponse("media$uploads", 1, 1, 1) }
        api.sendHandler = { throw ApiError.Transport("timeout") }
        Outbox(api, store).flush()
        assertEquals(1, uploads)

        api.sendHandler = { request -> if (request.mediaId == "media1") throw mediaGone else working(request) }
        Outbox(api, store).flush()
        assertEquals(2, uploads)
        assertEquals("media2", api.sent.last().mediaId)
        assertEquals(DeliveryStatus.SENT, rows().first().status)
        assertEquals(0L, outboxCount())
    }

    @Test
    fun aMediaStillRefusedAfterTheNewUploadFails() = runBlocking<Unit> {
        store.enqueueImage("g", byteArrayOf(1), "", null, Make.ME)
        var uploads = 0
        api.uploadHandler = { _, _ -> uploads++; UploadResponse("media$uploads", 1, 1, 1) }
        api.sendHandler = { throw ApiError.Transport("timeout") }
        Outbox(api, store).flush()
        api.sendHandler = { throw mediaGone }
        Outbox(api, store).flush()
        assertEquals("one new upload, no loop", 2, uploads)
        assertEquals(DeliveryStatus.FAILED, rows().first().status)
    }

    @Test
    fun aFreshUploadRefusedIsNotUploadedAgain() = runBlocking<Unit> {
        store.enqueueImage("g", byteArrayOf(1), "", null, Make.ME)
        var uploads = 0
        api.uploadHandler = { _, _ -> uploads++; UploadResponse("media$uploads", 1, 1, 1) }
        api.sendHandler = { throw mediaGone }
        Outbox(api, store).flush()
        assertEquals(1, uploads)
        assertEquals(DeliveryStatus.FAILED, rows().first().status)
    }

    @Test
    fun unmarkableFailureStopsInsteadOfLooping() = runBlocking<Unit> {
        store.enqueueText("g", "refusé", null, Make.ME)
        store.db.write {
            it.execSQL("CREATE TRIGGER block_failed BEFORE UPDATE ON messages WHEN NEW.status = 'failed' BEGIN SELECT RAISE(ABORT, 'boom'); END")
        }
        api.sendHandler = { throw ApiError.Http(403, "not_member", "") }
        Outbox(api, store).flush()
        assertEquals("one send, no hot loop", 1, api.sent.size)
        assertEquals(DeliveryStatus.PENDING, rows().first().status)
    }

    @Test
    fun transientStopClearsPhotoProgress() = runBlocking<Unit> {
        store.enqueueImage("g", byteArrayOf(1), "", null, Make.ME)
        api.uploadHandler = { _, _ -> UploadResponse("media1", 1, 1, 1) }
        api.sendHandler = { throw ApiError.Transport("timeout") }
        val progress = mutableListOf<Double?>()
        Outbox(api, store, onProgress = { _, value -> progress += value?.fraction }).flush()
        assertNull(progress.last())
        assertEquals(3, progress.size)
    }

    @Test
    fun tooLargePhotoFailsDefinitively() = runBlocking<Unit> {
        store.enqueueImage("g", byteArrayOf(1), "", null, Make.ME)
        api.uploadHandler = { _, _ -> throw ApiError.Http(413, "media_too_large", "") }
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.FAILED, rows().first().status)
    }

    /** A GIF of the picker (#13): pending at once with its size, uploaded by id once, the reply kept. */
    @Test
    fun aPickerGifIsUploadedByIdOnce() = runBlocking {
        val clientId = store.enqueueGif("g", "chat-qui-danse-7Hx2", 220, 124, replyToId = "m0", authorId = Make.ME)
        val pending = rows().single { it.clientId == clientId }
        assertEquals(ImageDto("image/webp", 220, 124, animated = true), pending.image)
        val row = store.db.read { Queries.messagePage(it, "g", Make.ME, 10) }.single { it.message.clientId == clientId }
        assertEquals("chat-qui-danse-7Hx2", row.pendingGifId)
        api.gifUploadHandler = { UploadResponse("media9", 498, 280, 184_320, "image/webp") }
        api.sendHandler = { throw ApiError.Transport("offline") }
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.PENDING, rows().single { it.clientId == clientId }.status)
        api.sendHandler = working
        Outbox(api, store).flush()
        assertEquals(listOf("upload:gif:chat-qui-danse-7Hx2"), api.calls.filter { it.startsWith("upload") })
        assertEquals("media9", api.sent.last().mediaId)
        assertEquals("m0", api.sent.last().replyToId)
        assertEquals(DeliveryStatus.SENT, rows().single { it.clientId == clientId }.status)
    }

    @Test
    fun anUnknownGifFailsLikeARefusedPhoto() = runBlocking {
        val clientId = store.enqueueGif("g", "inconnu", 1, 1, replyToId = null, authorId = Make.ME)
        api.gifUploadHandler = { throw ApiError.Http(404, "not_found", "unknown gif") }
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.FAILED, rows().single { it.clientId == clientId }.status)
    }

    @Test
    fun aGifAnswering503GifsUnavailableFailsAndTheQueueMovesOn() = runBlocking {
        val gif = store.enqueueGif("g", "klipy-down", 1, 1, replyToId = null, authorId = Make.ME)
        val text = store.enqueueText("g", "après", null, Make.ME)
        api.gifUploadHandler = { throw ApiError.Http(503, "gifs_unavailable", "klipy down") }
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.FAILED, rows().single { it.clientId == gif }.status)
        assertEquals(DeliveryStatus.SENT, rows().single { it.clientId == text }.status)
    }

    /** An own animated GIF (#13): queued as is with its image, uploaded as a photo. */
    @Test
    fun anOwnAnimatedGifIsQueuedAsIs() = runBlocking {
        val gif = java.util.Base64.getDecoder().decode("R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7")
        val image = ImageDto("image/gif", 4, 4, animated = true)
        val clientId = store.enqueueImage("g", gif, "", null, Make.ME, image = image)
        assertEquals(image, rows().single { it.clientId == clientId }.image)
        api.uploadHandler = { data, purpose ->
            assertEquals(MediaPurpose.MESSAGE, purpose)
            assertArrayEquals(gif, data)
            UploadResponse("media1", 4, 4, data.size, "image/gif")
        }
        Outbox(api, store).flush()
        assertEquals("media1", api.sent.last().mediaId)
    }
}

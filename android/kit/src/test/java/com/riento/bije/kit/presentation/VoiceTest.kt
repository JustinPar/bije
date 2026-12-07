package com.riento.bije.kit.presentation

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.Fixture
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.UploadResponse
import com.riento.bije.kit.model.VoiceDto
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.MediaPurpose
import com.riento.bije.kit.net.Multipart
import com.riento.bije.kit.store.ApplyOutcome
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.sync.Outbox
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Voice messages (#14) in the kit: port of BijeKit `VoiceTests`. */
@RunWith(RobolectricTestRunner::class)
class VoiceTest {
    private fun voice(status: String = "pending", transcript: String? = null, summary: String? = null, ms: Long = 42_000, expired: Boolean = false) =
        VoiceDto(ms, status, transcript, summary, expired)

    @Test
    fun playbackStopsWhenItsMessageIsDeleted() {
        val playing = MessageRecord.of(Make.message("v1", "g", seq = 1, body = "", kind = "voice").copy(mediaId = "m1", voice = voice()))
        val before = listOf(playing)
        // Still there, its transcript arrived: playback goes on.
        assertFalse(Voice.playbackLost("m1", before, listOf(playing.copy(voice = voice("done", "Salut")))))
        // Left the loaded page only: playback goes on.
        assertFalse(Voice.playbackLost("m1", before, emptyList()))
        // Another media: not this message's business.
        assertFalse(Voice.playbackLost("m2", before, emptyList()))
        // Deleted: the server empties it.
        assertTrue(Voice.playbackLost("m1", before, listOf(playing.copy(deletedAt = Make.t0, mediaId = null, voice = null))))
    }

    @Test
    fun durationRoundsToTheSecond() {
        assertEquals("0:00", Voice.duration(0))
        assertEquals("0:42", Voice.duration(42_000))
        assertEquals("0:42", Voice.duration(42_499))
        assertEquals("0:43", Voice.duration(42_500))
        assertEquals("1:35", Voice.duration(95_000))
        assertEquals("5:00", Voice.duration(Voice.MAX_MS))
        assertEquals("0:00", Voice.duration(-600))
    }

    @Test
    fun sendableFromOneSecond() {
        assertFalse(Voice.isSendable(999))
        assertTrue(Voice.isSendable(1_000))
    }

    @Test
    fun previews() {
        assertEquals("🎤 Message vocal (0:42)", Voice.preview(42_000))
        assertEquals("🎤 Message vocal", Voice.preview(null))
        assertEquals("🎤 Message vocal (0:42)", Queries.previewText("voice", "", false, 42_000))
        assertEquals("Message supprimé", Queries.previewText("voice", "", true, 42_000))
        assertEquals("🎤 Message vocal", ReactionStats.starText("voice", ""))
    }

    @Test
    fun transcriptStates() {
        assertEquals(VoiceTranscript.Pending, Voice.transcript(null))
        assertEquals(VoiceTranscript.Pending, Voice.transcript(voice()))
        assertEquals(VoiceTranscript.Unavailable, Voice.transcript(voice("failed")))
        assertEquals(VoiceTranscript.NoSpeech, Voice.transcript(voice("done", " \n")))
        assertEquals(VoiceTranscript.Text("Salut"), Voice.transcript(voice("done", "Salut")))
        val long = voice("done", "Tout le texte", "En bref", 95_000)
        assertEquals(VoiceTranscript.Summary("En bref", "Tout le texte"), Voice.transcript(long))
        assertEquals(VoiceTranscript.Text("Tout le texte"), Voice.transcript(long.copy(summary = null)))
        assertEquals(VoiceTranscript.Text("Tout le texte"), Voice.transcript(long.copy(audioExpired = true)))
        assertEquals(VoiceTranscript.Text("Tout le texte"), Voice.transcript(long, expired = true))
        assertEquals("Transcription…", VoiceTranscript.Pending.line)
        assertEquals("Transcription indisponible", VoiceTranscript.Unavailable.line)
        assertEquals("(aucune parole détectée)", VoiceTranscript.NoSpeech.line)
        assertEquals("✨ Résumé : En bref", Voice.transcript(long).line)
    }

    @Test
    fun spokenLabels() {
        assertEquals("Message vocal, 0:42. Transcription : Salut", Voice.spoken(voice("done", "Salut")))
        assertEquals("Message vocal, 1:35. Résumé : Bref", Voice.spoken(voice("done", "Tout", "Bref", 95_000)))
        assertEquals("Message vocal, 0:42, audio expiré. Transcription : Salut", Voice.spoken(voice("done", "Salut", expired = true)))
        assertEquals("Message vocal, 0:03. Transcription indisponible", Voice.spoken(voice("failed", ms = 3_000)))
    }

    @Test
    fun localAlertBody() {
        val message = Make.message("v1", "g", seq = 1, body = "", kind = "voice", createdAt = Make.t0).copy(voice = voice())
        val content = LocalAlert.content(
            message, Make.ME, "Moi", listOf("Tom"), "Tom", true,
            LocalAlert.Conversation("direct", null, null), now = Make.t0.plusSeconds(5),
        )
        assertEquals("🎤 Message vocal (0:42)", content?.body)
    }

    @Test
    fun messageDecodesVoiceAndOlderShapes() {
        val json = """{"id":"m","conversation_id":"g","seq":1,"author_id":"tom","kind":"voice","body":"","media_id":"a","created_at":"2026-10-12T10:00:00Z","voice":{"duration_ms":42000,"status":"done","transcript":"Salut","summary":null,"audio_expired":false}}"""
        assertEquals(voice("done", "Salut"), BijeJson.decodeFromString<MessageDto>(json).voice)
        assertFalse(BijeJson.decodeFromString<VoiceDto>("""{"duration_ms":1000,"status":"pending"}""").audioExpired)
        assertNull(Fixture.decode<MessageDto>("message").voice)
        assertEquals("pending", Fixture.decode<MessageDto>("voice_message_pending").voice?.status)
        assertNotNull(Fixture.decode<MessageDto>("voice_message").voice?.transcript)
        assertNotNull(Fixture.decode<UploadResponse>("upload_voice").durationMs)
    }

    @Test
    fun multipartForVoice() {
        val text = String(Multipart.body(byteArrayOf(0, 1), MediaPurpose.VOICE, "XYZ").data)
        assertTrue(text.contains("name=\"purpose\"\r\n\r\nvoice\r\n"))
        assertTrue(text.contains("filename=\"voice.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n"))
    }

    @Test
    fun voiceSurvivesTheStoreAndPreviews() {
        val store = Store.inMemory()
        val message = Make.message("v1", "g", seq = 1, body = "", kind = "voice").copy(voice = voice("done", "Salut"))
        store.applySnapshot(Make.snapshot(listOf(message)), cursor = 1)
        assertEquals(message.voice, store.message("v1")?.voice)
        val preview = store.db.read { Queries.conversationList(it, Make.ME) }.single().lastMessage?.text
        assertEquals("🎤 Message vocal (0:42)", preview)
    }

    @Test
    fun updatedEventBringsTheTranscript() {
        val store = Store.inMemory()
        val edited = Make.t0.plusSeconds(30)
        val message = Make.message("v1", "g", seq = 1, body = "", kind = "voice").copy(voice = voice(), editedAt = edited)
        store.applySnapshot(Make.snapshot(listOf(message)), cursor = 10)
        val done = message.copy(voice = voice("done", "Salut"))
        assertEquals(ApplyOutcome.APPLIED, store.applyEvents(listOf(Make.event(11, EventPayload.MessageUpdated(done), "g")), 11, me = Make.ME))
        assertEquals(VoiceTranscript.Text("Salut"), Voice.transcript(store.message("v1")?.voice))
        assertEquals("a transcript is not an edit", edited, store.message("v1")?.editedAt)
    }

    @Test
    fun voiceIsUploadedAsVoiceThenSent() = runBlocking<Unit> {
        val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
        val clientId = store.enqueueVoice("g", byteArrayOf(1, 2, 3), 4_200, null, Make.ME)
        val pending = store.message(MessageRecord.localId(clientId))!!
        assertEquals("voice", pending.kind)
        assertEquals(4_200L, pending.voice?.durationMs)
        val api = FakeApiClient()
        api.uploadHandler = { data, purpose ->
            assertEquals(MediaPurpose.VOICE, purpose)
            assertArrayEquals(byteArrayOf(1, 2, 3), data)
            UploadResponse("a1", 0, 0, 3, "audio/mp4", durationMs = 4_180)
        }
        api.sendHandler = { sent ->
            MessageDto(id = "s1", conversationId = sent.conversationId, seq = 1, authorId = Make.ME, kind = sent.kind,
                body = sent.body ?: "", mediaId = sent.mediaId, clientId = sent.clientId, createdAt = Make.t0, voice = VoiceDto(4_180))
        }
        Outbox(api, store).flush()
        assertEquals("voice", api.sent.single().kind)
        assertEquals("a1", api.sent.single().mediaId)
        assertEquals("", api.sent.single().body)
        assertEquals(DeliveryStatus.SENT, store.message("s1")?.status)
        assertEquals(4_180L, store.message("s1")?.voice?.durationMs)
    }

    @Test
    fun uploadedVoiceIsNotReuploaded() = runBlocking<Unit> {
        val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
        store.enqueueVoice("g", byteArrayOf(1), 2_000, null, Make.ME)
        val api = FakeApiClient()
        api.uploadHandler = { _, _ -> UploadResponse("a1", 0, 0, 1, "audio/mp4", durationMs = 2_000) }
        api.sendHandler = { throw ApiError.Transport("offline") }
        Outbox(api, store).flush()
        api.sendHandler = { sent ->
            MessageDto(id = "s1", conversationId = sent.conversationId, seq = 1, authorId = Make.ME, kind = sent.kind,
                mediaId = sent.mediaId, clientId = sent.clientId, createdAt = Make.t0)
        }
        Outbox(api, store).flush()
        assertEquals(1, api.calls.count { it.startsWith("upload") })
        assertEquals("a1", api.sent.last().mediaId)
    }
}

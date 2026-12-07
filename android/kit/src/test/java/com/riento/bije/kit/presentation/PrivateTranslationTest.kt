package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.PrivateTranslationDto
import com.riento.bije.kit.model.TranslationDto
import com.riento.bije.kit.model.TranslationLanguage
import com.riento.bije.kit.model.VoiceDto
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** « Traduire » (spec 2026-11-04-translate-command-design.md, « Traduction privée »): menu, bubble, alerts. */
class PrivateTranslationTest {
    private fun record(kind: String = "text", body: String = "See you Saturday?") = MessageRecord.of(Make.message("m1", "g", 1, kind = kind, body = body))
    private val translation = PrivateTranslationDto("m1", "fr", "en", "🌐 Traduit de l'anglais", "On se voit samedi ?")
    private val languages = listOf(TranslationLanguage("fr", "français"), TranslationLanguage("en", "anglais"))

    @Test
    fun offeredOnATextACaptionOrADoneTranscript() {
        assertTrue(PrivateTranslation.offers(record()))
        assertTrue(PrivateTranslation.offers(record("image", "Vue de la plage")))
        assertTrue(PrivateTranslation.offers(record("file", "Le devis").copy(file = FileDto("devis.pdf", 10))))
        val voice = record("voice", "").copy(voice = VoiceDto(1_000, "done", "See you Saturday"))
        assertTrue(PrivateTranslation.offers(voice))
        // My own messages too.
        assertTrue(PrivateTranslation.offers(MessageRecord.of(Make.message("m2", "g", 2, author = Make.ME))))
    }

    @Test
    fun notOfferedWithoutTextOrOnOtherKinds() {
        assertFalse("a photo without caption", PrivateTranslation.offers(record("image", "")))
        assertFalse("blank text", PrivateTranslation.offers(record(body = "  ")))
        assertFalse(PrivateTranslation.offers(record().copy(deletedAt = Make.t0)))
        assertFalse(PrivateTranslation.offers(record("poll", "Pizza ?")))
        assertFalse(PrivateTranslation.offers(record("bijou", "📅 Apéro")))
        assertFalse(PrivateTranslation.offers(record("system", "Léa a rejoint le groupe")))
        assertFalse("pending transcript", PrivateTranslation.offers(record("voice", "").copy(voice = VoiceDto(1_000))))
        assertFalse("no speech", PrivateTranslation.offers(record("voice", "").copy(voice = VoiceDto(1_000, "done", ""))))
        assertFalse("not sent yet", PrivateTranslation.offers(record().copy(status = DeliveryStatus.PENDING)))
        assertFalse(PrivateTranslation.offers(record().copy(status = DeliveryStatus.FAILED)))
    }

    @Test
    fun theMarkOffersTheOriginalThenTheTranslation() {
        assertEquals("🌐 Traduit de l'anglais · Voir l'original", PrivateTranslation.label(translation, showsOriginal = false))
        assertEquals("🌐 Traduit de l'anglais · Voir la traduction", PrivateTranslation.label(translation, showsOriginal = true))
    }

    @Test
    fun theBubbleShowsTheTranslationInPlaceOfTheText() {
        assertEquals("On se voit samedi ?", PrivateTranslation.shown(record(), translation).body)
        assertEquals("On se voit samedi ?", PrivateTranslation.shown(record("image", "Saturday"), translation).body)
        // `/traduire`'s own mark gives way to mine.
        val own = record().copy(translation = TranslationDto(TranslationDto.OWN, "fr", "en", "🌐 Traduit du français", "On se voit samedi ?"))
        assertNull(PrivateTranslation.shown(own, translation).translation)
        // A voice message: the transcript, whole (no summary).
        val voice = record("voice", "").copy(voice = VoiceDto(90_000, "done", "See you Saturday", summary = "Saturday"))
        val shown = PrivateTranslation.shown(voice, translation)
        assertEquals("On se voit samedi ?", shown.voice?.transcript)
        assertNull(shown.voice?.summary)
        assertEquals("", shown.body)
        assertEquals(90_000L, shown.voice?.durationMs)
    }

    @Test
    fun refusals() {
        fun http(status: Int, code: String, message: String = "") = ApiError.Http(status, code, message)
        assertEquals(PrivateTranslation.UNAVAILABLE, PrivateTranslation.refusal(http(503, "ai_unavailable"), languages))
        assertEquals(PrivateTranslation.UNAVAILABLE, PrivateTranslation.refusal(http(504, "ai_timeout"), languages))
        assertEquals(PrivateTranslation.UNAVAILABLE, PrivateTranslation.refusal(http(504, "http_504"), languages))
        assertEquals("Traduction impossible pour l'instant, réessaie plus tard", PrivateTranslation.UNAVAILABLE)
        assertEquals(
            "Rien à traduire dans ce message",
            PrivateTranslation.refusal(http(400, "bad_request", "nothing to translate in this message"), languages),
        )
        assertEquals("Ce message est déjà en anglais", PrivateTranslation.refusal(http(400, "bad_request", "this message is already in en"), languages))
        assertEquals(
            "Ce message est déjà dans cette langue",
            PrivateTranslation.refusal(http(400, "bad_request", "this message is already in de"), languages),
        )
        assertEquals(
            "Ce message est déjà dans cette langue",
            PrivateTranslation.refusal(http(400, "bad_request", "this message is already in en"), emptyList()),
        )
        assertEquals("Langue inconnue", PrivateTranslation.refusal(http(400, "bad_request", "unknown language"), languages))
        // Anything else: the usual message.
        assertNull(PrivateTranslation.refusal(http(403, "not_member"), languages))
        assertNull(PrivateTranslation.refusal(http(400, "bad_request", "missing lang"), languages))
        assertNull(PrivateTranslation.refusal(ApiError.Transport("offline"), languages))
        assertNull(PrivateTranslation.refusal(http(503, "internal"), languages))
    }

    @Test
    fun theAlreadyInCodeIsReadFromTheServersMessage() {
        assertEquals("en", PrivateTranslation.alreadyInCode("this message is already in en"))
        assertNull(PrivateTranslation.alreadyInCode("unknown language"))
    }
}

package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.TranslationDto
import org.junit.Assert.assertEquals
import org.junit.Test

/** « 🌐 Traduit du français · Voir l'original » under a message sent with `/traduire` (2026-11-04). */
class TranslationLabelTest {
    private val own = TranslationDto(TranslationDto.OWN, "fr", "en", "🌐 Traduit du français", "On se voit samedi ?")

    @Test
    fun theOriginalCanBeShownThenHidden() {
        assertEquals("🌐 Traduit du français · Voir l'original", MessageText.translationLabel(own, showsOriginal = false))
        assertEquals("🌐 Traduit du français · Masquer l'original", MessageText.translationLabel(own, showsOriginal = true))
    }

    @Test
    fun withoutAnOriginalTheLabelAlone() {
        val quoted = TranslationDto(TranslationDto.QUOTED, "es", "fr", "🌐 Traduction du message de Ana, de l'espagnol", null)
        assertEquals("🌐 Traduction du message de Ana, de l'espagnol", MessageText.translationLabel(quoted, showsOriginal = false))
    }
}

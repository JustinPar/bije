package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.AiMemoryBackfill
import com.riento.bije.kit.model.AiMemoryItem
import com.riento.bije.kit.model.AiMemoryPerson
import com.riento.bije.kit.model.AiMemoryResponse
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.Duration
import java.time.Instant

class AiMemoryTest {
    @Test
    fun numbersUseANarrowNoBreakSpace() {
        assertEquals("999", AiMemoryText.grouped(999))
        assertEquals("1 200", AiMemoryText.grouped(1200))
        assertEquals("2 000 000", AiMemoryText.grouped(2_000_000))
        assertEquals("L'IA lit l'historique… 1 200 / 2 000", AiMemoryText.backfill(AiMemoryBackfill(1200, 2000)))
    }

    @Test
    fun theMemoryIsOffText() {
        assertEquals("La mémoire de l'IA est désactivée.", AiMemoryText.DISABLED)
    }

    @Test
    fun agesInWholeDays() {
        val now = Instant.parse("2026-10-15T12:00:00Z")
        fun ago(hours: Long) = AiMemoryText.age(now.minus(Duration.ofHours(hours)), now)
        assertEquals("aujourd'hui", ago(12))
        assertEquals("aujourd'hui", ago(-48))
        assertEquals("hier", ago(29))
        assertEquals("il y a 3 jours", ago(72))
        assertEquals("il y a 1 semaine", ago(8 * 24))
        assertEquals("il y a 2 semaines", ago(15 * 24))
        assertEquals("il y a 2 mois", ago(65 * 24))
        assertEquals("il y a 1 an", ago(400 * 24))
        assertEquals("il y a 2 ans", ago(800 * 24))
    }

    @Test
    fun sectionsGroupPeopleAndHideEmptyOnes() {
        val t = Instant.parse("2026-10-15T09:30:00Z")
        fun item(id: String) = AiMemoryItem(id, "Ligne $id", t)
        val memory = AiMemoryResponse(
            enabled = true,
            people = listOf(AiMemoryPerson("tom", listOf(item("1"), item("2"))), AiMemoryPerson("gone", listOf(item("3")))),
            dynamics = listOf(item("4")),
        )
        val sections = AiMemoryLayout.sections(memory, mapOf("tom" to "Tom"))
        assertEquals(listOf("Les gens", "Ambiance du groupe"), sections.map { it.title })
        assertEquals(listOf<String?>("Tom", "?"), sections[0].groups.map { it.subtitle })
        assertEquals(listOf<String?>(null), sections[1].groups.map { it.subtitle })
        assertEquals(emptyList<AiMemorySection>(), AiMemoryLayout.sections(AiMemoryResponse(enabled = true), emptyMap()))
    }
}

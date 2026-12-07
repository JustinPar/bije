package com.riento.bije.kit.presentation

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.model.ReminderDto
import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.kit.net.ApiError
import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Test

/** The texts of the reminders (#285). */
class RemindersTest {
    private val paris = ZoneId.of("Europe/Paris")
    private val now = Instant.parse("2026-10-23T10:00:00Z")
    private val commands by lazy { Fixture.decode<List<SlashCommand>>("commands") }

    @Test
    fun confirmationUsesTheReviendraFormat() {
        assertEquals("⏰ Rappel programmé pour le 27 octobre à 8 h 00", Reminders.scheduled(Instant.parse("2026-10-27T07:00:00Z"), now, paris))
        assertEquals("⏰ Rappel programmé pour le 2 février 2027 à 14 h 30", Reminders.scheduled(Instant.parse("2027-02-02T13:30:00Z"), now, paris))
        assertEquals("le 24 octobre à 14 h 00", Reminders.due(Instant.parse("2026-10-24T12:00:00Z"), now, paris))
    }

    @Test
    fun eachKindHasItsLabel() {
        assertEquals("Pour la conversation", Reminders.kindLabel(ReminderDto.SHARED))
        assertEquals("Pour toi seul", Reminders.kindLabel(ReminderDto.PERSONAL))
        assertEquals("Message cité", Reminders.kindLabel(ReminderDto.QUOTED))
    }

    @Test
    fun refusals() {
        assertEquals("Tu as déjà 50 rappels en attente.", Reminders.refusal(ApiError.Http(400, "bad_request", "too many pending reminders"), "rappel", commands))
        assertEquals("Commande incomplète : /rappelperso <quand> <texte>", Reminders.refusal(ApiError.Http(400, "bad_request", "usage"), "rappelperso", commands))
        // The list not loaded: the name alone.
        assertEquals("Commande incomplète : /rappel", Reminders.refusal(ApiError.Http(400, "bad_request", "usage"), "rappel", emptyList()))
        assertEquals("Rappel impossible hors ligne.", Reminders.refusal(ApiError.Transport("offline"), "rappel", commands))
        assertEquals(Reminders.FAILED, Reminders.refusal(ApiError.Http(500, "internal", "boom"), "rappel", commands))
    }
}

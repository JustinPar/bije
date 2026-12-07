package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.PublicConversationDto
import java.io.File
import java.time.Instant
import java.time.ZoneId
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Finding the public groups (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md): shared texts and bars. */
class PublicGroupsTest {
    /** `messages_per_month` is the server's: the clients only read the three other sections. */
    private fun cases(key: String) =
        Json.parseToJsonElement(
            File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/public_groups.json").readText(),
        ).jsonObject.getValue(key).jsonArray.map { it.jsonObject }

    private fun instant(text: String) = Instant.parse(text)

    @Test
    fun sharedActivityTextCases() {
        val cases = cases("activity_text")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val last = case.getValue("last_message_at").takeIf { it !is JsonNull }?.jsonPrimitive?.content?.let(::instant)
            assertEquals(
                case.getValue("name").jsonPrimitive.content,
                case.getValue("text").jsonPrimitive.content,
                PublicGroups.activityText(case.getValue("messages_per_month").jsonPrimitive.int, last),
            )
        }
    }

    @Test
    fun sharedLastMessageTextCases() {
        val cases = cases("last_message_text")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            fun text(key: String) = case.getValue(key).jsonPrimitive.content
            assertEquals(
                text("name"), text("text"),
                PublicGroups.lastMessageText(instant(text("last_message_at")), instant(text("now")), ZoneId.of(text("time_zone"))),
            )
        }
    }

    @Test
    fun sharedBarCases() {
        val cases = cases("bars")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val name = case.getValue("name").jsonPrimitive.content
            val heights = PublicGroups.bars(case.getValue("activity").jsonArray.map { it.jsonPrimitive.int })
            val expected = case.getValue("heights").jsonArray.map { it.jsonPrimitive.double }
            assertEquals(name, expected.size, heights.size)
            expected.forEachIndexed { i, h -> assertEquals("$name, bar $i", h, heights[i], 1e-9) }
        }
    }

    @Test
    fun barsOfAnyLength() {
        assertEquals(emptyList<Double>(), PublicGroups.bars(emptyList()))
        assertEquals(listOf(1.0, 0.5, 0.0), PublicGroups.bars(listOf(4, 2, 0)))
    }

    @Test
    fun theButtonSaysWhenThereAreNewGroups() {
        assertEquals("Groupes publics", PublicGroups.buttonLabel(false))
        assertEquals("Groupes publics, nouveaux groupes", PublicGroups.buttonLabel(true))
    }

    /** A row: « 12 membres · dernier message hier » and the activity line, or the member count alone (older server). */
    @Test
    fun aRowShowsTheActivityOnlyWhenTheServerSendsIt() {
        val now = instant("2026-10-20T10:00:00Z")
        val paris = ZoneId.of("Europe/Paris")
        val busy = PublicConversationDto(
            "g", "Voisins", memberCount = 12, lastMessageAt = instant("2026-10-19T08:00:00Z"), messagesPerMonth = 30,
            activity = listOf(1, 2, 3, 4, 5, 6, 7, 8),
        )
        assertEquals("12 membres · dernier message hier", PublicGroups.membersLine(busy, now, paris))
        assertEquals("≈ 30 messages par mois", PublicGroups.activityLine(busy))
        assertTrue(PublicGroups.showsBars(busy))

        val silent = busy.copy(lastMessageAt = null, messagesPerMonth = 0, activity = List(8) { 0 })
        assertEquals("12 membres", PublicGroups.membersLine(silent, now, paris))
        assertEquals("Aucun message pour l'instant", PublicGroups.activityLine(silent))
        assertFalse("no chart without any message", PublicGroups.showsBars(silent))

        val older = PublicConversationDto("g", "Voisins", memberCount = 1)
        assertEquals("1 membre", PublicGroups.membersLine(older, now, paris))
        assertNull(PublicGroups.activityLine(older))
        assertFalse(PublicGroups.showsBars(older))
    }
}

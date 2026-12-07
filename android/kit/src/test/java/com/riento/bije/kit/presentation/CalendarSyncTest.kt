package com.riento.bije.kit.presentation

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.Instant

/** The Bijou followed in the calendar (#255): `decide` of `contract/cases/calendar_sync.json`, and the fingerprint. */
class CalendarSyncTest {
    private val cases: JsonObject = Json.parseToJsonElement(
        File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/calendar_sync.json").readText(),
    ).jsonObject

    private fun JsonObject.objectOrNull(key: String): JsonObject? = this[key]?.takeIf { it !is JsonNull }?.jsonObject
    private fun JsonObject.text(key: String): String? = this[key]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content

    @Test
    fun sharedDecideCases() {
        val rows = cases.getValue("decide").jsonArray.map { it.jsonObject }
        assertTrue(rows.isNotEmpty())
        for (c in rows) {
            val bijou = c.objectOrNull("bijou")?.let {
                CalendarSync.BijouState(it.getValue("cancelled").jsonPrimitive.boolean, it.text("my_status"), it.text("fingerprint")!!)
            }
            val action = CalendarSync.decide(c.objectOrNull("link")?.text("fingerprint"), bijou, c.getValue("event_exists").jsonPrimitive.boolean)
            assertEquals(c.text("name"), c.text("action"), action.wire)
        }
    }

    private val event = BijouRules.CalendarEvent(
        title = "💎 Les 30 ans de Rob", start = Instant.parse("2026-10-24T19:00:00Z"), end = Instant.parse("2026-10-24T23:00:00Z"),
        location = "Le Perchoir", notes = "Venez !\n\nhttps://bije.pariente.org/b/1", url = "https://bije.pariente.org/b/1",
    )

    @Test
    fun theFingerprintFollowsEveryTrackedField() {
        val base = CalendarSync.fingerprint(event)
        assertEquals(base, CalendarSync.fingerprint(event.copy()))
        for (changed in listOf(
            event.copy(title = "💎 Les 31 ans de Rob"), event.copy(start = event.start.plusSeconds(60)), event.copy(end = event.end.plusSeconds(60)),
            event.copy(location = null), event.copy(location = "Le Perchoi"), event.copy(notes = "https://bije.pariente.org/b/1"),
            event.copy(url = "https://bije.pariente.org/b/2"),
        )) assertNotEquals(changed.toString(), base, CalendarSync.fingerprint(changed))
    }

    @Test
    fun fieldsDoNotRunIntoEachOther() {
        assertNotEquals(
            CalendarSync.fingerprint(event.copy(title = "ab", location = "c")),
            CalendarSync.fingerprint(event.copy(title = "a", location = "bc")),
        )
    }
}

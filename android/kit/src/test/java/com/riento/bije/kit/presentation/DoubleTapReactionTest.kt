package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.MessageRow
import java.io.File
import java.time.Instant
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class DoubleTapReactionTest {
    /** Shared cases of the double tap (#131, `contract/cases/double_tap.json`). */
    @Test
    fun matchesTheSharedCases() {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        val cases = Json.parseToJsonElement(fixtures.parentFile.resolve("cases/double_tap.json").readText()).jsonArray
        assertTrue(cases.isNotEmpty())
        for (case in cases.map { it.jsonObject }) {
            val name = case.getValue("name").jsonPrimitive.content
            val m = case.getValue("message").jsonObject
            val kind = m.getValue("kind").jsonPrimitive.content
            val status = m.getValue("status").jsonPrimitive.content
            val message = if (status == "sent") {
                MessageRecord.of(
                    MessageDto(
                        id = "m1", conversationId = "c", seq = 3, authorId = "lea", kind = kind, body = "Salut",
                        createdAt = Instant.now(), deletedAt = if (m.getValue("deleted").jsonPrimitive.boolean) Instant.now() else null,
                    ),
                )
            } else {
                val pending = MessageRecord.pending("abc", "c", "me", kind, "Salut", replyToId = null, createdAt = Instant.now(), localOrder = 1)
                if (status == "failed") pending.copy(status = DeliveryStatus.FAILED) else pending
            }
            val reactions = case.getValue("mine").jsonArray.map { ReactionSummary(it.jsonPrimitive.content, emptyList(), true) } +
                ReactionSummary("😂", emptyList(), false)
            val row = MessageRow(message, author = null, isMine = false, reply = null, reactions = reactions, receipt = null, pendingImage = null)
            val quick = case.getValue("quick").jsonArray.map { it.jsonPrimitive.content }
            val expected = case.getValue("expect").let { e ->
                if (e is JsonNull) {
                    null
                } else {
                    val o = e.jsonObject
                    QuickReactions.DoubleTap(o.getValue("emoji").jsonPrimitive.content, o.getValue("removes").jsonPrimitive.boolean)
                }
            }
            assertEquals(name, expected, QuickReactions.doubleTap(row, quick))
        }
    }
}

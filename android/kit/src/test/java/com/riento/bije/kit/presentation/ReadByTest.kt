package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.Timestamp
import com.riento.bije.kit.store.MemberRecord
import com.riento.bije.kit.store.MemberRow
import com.riento.bije.kit.store.ReadReceipt
import com.riento.bije.kit.store.UserRecord
import java.io.File
import java.time.Instant
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ReadByTest {
    private val t0 = Instant.parse("2026-10-14T10:00:00Z")

    private fun member(id: String, name: String, lastReadSeq: Long, joinedAt: Instant = t0.minusSeconds(3600), kind: String = "human") =
        MemberRow(MemberRecord("g", id, "member", joinedAt, lastReadSeq, null), UserRecord(id, name, null, kind))

    private fun instant(text: String) = Timestamp.parse(text) ?: error("bad timestamp $text")

    /** Shared cases (`contract/cases/read_by.json`): both lists, in display order. */
    @Test
    fun listsMatchTheSharedCases() {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        val cases = Json.parseToJsonElement(fixtures.parentFile.resolve("cases/read_by.json").readText()).jsonArray
        assertTrue(cases.isNotEmpty())
        for (case in cases.map { it.jsonObject }) {
            val name = case.getValue("name").jsonPrimitive.content
            val me = case.getValue("me").jsonPrimitive.content
            val message = case.getValue("message").jsonObject
            val authorId = message.getValue("author_id").jsonPrimitive.content
            val seq = message.getValue("seq").jsonPrimitive.long
            val createdAt = instant(message.getValue("created_at").jsonPrimitive.content)
            val members = case.getValue("members").jsonArray.map { it.jsonObject.toMemberRow() }
            val readBy = ReadBy.of(members, authorId, seq, createdAt, me)
            assertEquals(name, case.ids("read"), readBy.read.map { it.id })
            assertEquals(name, case.ids("unread"), readBy.unread.map { it.id })
            assertEquals(
                "$name: the receipt counts the same lists",
                ReadReceipt(readBy.read.size, readBy.read.size + readBy.unread.size),
                ReadBy.receipt(members, authorId, seq, createdAt),
            )
        }
    }

    private fun JsonObject.ids(key: String) = getValue(key).jsonArray.map { it.jsonPrimitive.content }

    private fun JsonObject.toMemberRow(): MemberRow {
        fun text(key: String) = getValue(key).jsonPrimitive.content
        return member(
            text("user_id"), text("display_name"), getValue("last_read_seq").jsonPrimitive.long, instant(text("joined_at")), text("kind"),
        )
    }

    @Test
    fun theSystemAccountNeverReads() {
        val members = listOf(member("me", "Zoé", 3), member("sys", "bije_app", 3, kind = "system"))
        assertTrue(ReadBy.of(members, "me", 2, t0, "me").isEmpty)
        assertFalse(MemberRow(MemberRecord("g", "sys", "member", t0, 0, null), UserRecord("sys", "bije_app", null, "system")).isPerson)
    }

    @Test
    fun emptyAudienceWhenAloneWithTheAi() {
        val readBy = ReadBy.of(listOf(member("me", "Zoé", 3), member("ia", "ia", 3, kind = "bot")), "me", 2, t0, "me")
        assertTrue(readBy.isEmpty)
        assertEquals("never read by all without an audience", false, ReadBy.receipt(listOf(member("me", "Zoé", 3)), "me", 2, t0).readByAll)
    }

    @Test
    fun nameOrderIsPlainNotACollator() {
        val members = listOf(member("e", "Élodie", 0), member("z", "zoé", 0), member("a", "Anne", 0), member("me", "Moi", 0))
        val readBy = ReadBy.of(members, "tom", 1, t0, "me")
        // "é" sorts after "z" in a plain comparison of the lowercased names.
        assertEquals(listOf("me", "a", "z", "e"), readBy.unread.map { it.id })
        assertFalse(readBy.isEmpty)
    }

    @Test
    fun someoneReadingMovesFromUnreadToRead() {
        val before = ReadBy.of(listOf(member("tom", "Tom", 4), member("lea", "Léa", 5)), "me", 5, t0, "me")
        assertEquals(listOf("lea"), before.read.map { it.id })
        assertEquals(listOf("tom"), before.unread.map { it.id })
        val after = ReadBy.of(listOf(member("tom", "Tom", 6), member("lea", "Léa", 5)), "me", 5, t0, "me")
        assertEquals(listOf("lea", "tom"), after.read.map { it.id })
        assertTrue(after.unread.isEmpty())
        assertEquals(ReadReceipt(2, 2), ReadBy.receipt(listOf(member("tom", "Tom", 6), member("lea", "Léa", 5)), "me", 5, t0))
    }
}

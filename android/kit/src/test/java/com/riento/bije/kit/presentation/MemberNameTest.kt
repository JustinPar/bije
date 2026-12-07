package com.riento.bije.kit.presentation

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Shared cases of `contract/cases/nicknames.json` (#261). */
class MemberNameTest {
    private val cases: JsonObject by lazy {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        Json.parseToJsonElement(fixtures.parentFile.resolve("cases/nicknames.json").readText()).jsonObject
    }

    private fun JsonObject.text(key: String): String? = (get(key) as JsonElement?)?.takeIf { it != JsonNull }?.jsonPrimitive?.content

    @Test
    fun displayMatchesTheSharedCases() {
        val display = cases.getValue("display").jsonArray
        assertTrue(display.isNotEmpty())
        for (case in display.map { it.jsonObject }) {
            val label = case.text("name")
            val name = memberName(case.text("display_name")!!, case.text("nickname"), case.text("title"))
            assertEquals(label, case.text("primary"), name.primary)
            assertEquals(label, case.text("real"), name.real)
            assertEquals(label, case.text("text"), name.text)
            assertEquals(label, case.text("member_subtitle"), name.memberSubtitle)
        }
    }

    @Test
    fun mentionsMatchTheSharedCases() {
        val people = cases.getValue("mentions_members").jsonArray.map { it.jsonObject }
            .associate { it.text("user_id")!! to memberName(it.text("display_name")!!, it.text("nickname"), null) }
        val mentions = cases.getValue("mentions").jsonArray
        assertTrue(mentions.isNotEmpty())
        for (case in mentions.map { it.jsonObject }) {
            val expected = case.getValue("mentioned").jsonArray.map { it.jsonPrimitive.content }
            assertEquals(case.text("name"), expected, Mentions.mentioned(case.text("text")!!, people))
        }
    }

    @Test
    fun aBlankNicknameOrMyOwnNameIsNoNickname() {
        assertEquals(MemberName("Rob", null, null), memberName("Rob", "  ", " "))
        assertEquals(MemberName("Rob", null, null), memberName("Rob", "rob", null))
    }

    @Test
    fun theAtMenuSearchesNicknamesAndWritesTheRealName() {
        val nicknames = mapOf("Rob" to "Le Baron")
        assertEquals(listOf("Rob"), MentionComposer.suggestions("bar", listOf("Rob", "Léa"), nicknames = nicknames))
        assertEquals(listOf("Rob"), MentionComposer.suggestions("ro", listOf("Rob", "Léa"), nicknames = nicknames))
        assertEquals("ordered by what the row shows", listOf("Rob", "Marie"), MentionComposer.suggestions("", listOf("Marie", "Rob"), nicknames = nicknames))
    }
}

package com.riento.bije.kit.presentation

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Test

class SelfConversationTest {
    private val cases by lazy {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        Json.parseToJsonElement(fixtures.parentFile.resolve("cases/self_conversation.json").readText()).jsonObject
    }

    /** Shared cases (`contract/cases/self_conversation.json`): « Toi » is a direct conversation where I am alone. */
    @Test
    fun sharedCases() {
        val me = cases.getValue("me").jsonPrimitive.content
        val list = cases.getValue("is_self").jsonArray
        assertEquals(4, list.size)
        for (case in list) {
            val o = case.jsonObject
            val kind = o.getValue("kind").jsonPrimitive.content
            val members = o.getValue("members").jsonArray.map { it.jsonPrimitive.content }
            val expected = o.getValue("is_self").jsonPrimitive.content.toBoolean()
            assertEquals("$kind $members", expected, SelfConversation.isSelf(kind, members, me))
        }
    }

    @Test
    fun texts() {
        assertEquals(cases.getValue("title").jsonPrimitive.content, SelfConversation.TITLE)
        assertEquals(cases.getValue("new_conversation_subtitle").jsonPrimitive.content, SelfConversation.NEW_CONVERSATION_SUBTITLE)
    }
}

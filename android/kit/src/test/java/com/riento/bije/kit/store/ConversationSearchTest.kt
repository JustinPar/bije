package com.riento.bije.kit.store

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BotUser
import com.riento.bije.kit.presentation.ConversationSearch
import com.riento.bije.kit.presentation.SearchContext
import java.io.File
import java.time.Instant
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * The search of the conversation list (#46): people first (direct conversations, then people without
 * one), then groups by name or by member.
 */
@RunWith(RobolectricTestRunner::class)
class ConversationSearchTest {
    private val store = Store.inMemory()

    @Before
    fun setUp() {
        val base = Make.snapshot()
        val snapshot = base.copy(
            users = base.users + listOf(Make.user("lea", "Léa"), Make.user("eve", "Ève")),
            conversations = listOf(base.conversations[0].copy(title = "Famille"), Make.conversation("d", kind = "direct"),
                Make.conversation("h", title = "Travail")),
            members = base.members + listOf(
                Make.member("g", "lea"), Make.member("g", BotUser.ID),
                Make.member("d", Make.ME), Make.member("d", "lea"),
                Make.member("h", Make.ME), Make.member("h", "eve"),
            ),
        )
        store.applySnapshot(snapshot, cursor = 1)
    }

    private fun search(query: String): Pair<List<String>, List<String>> {
        val results = store.db.read {
            ConversationSearch.results(query, Queries.conversationList(it, me = Make.ME), Queries.searchContext(it, me = Make.ME))
        }
        return results.conversations.map { it.title } to results.people.map { it.displayName }
    }

    /** Shared cases (`contract/cases/list_search.json`, read by every client). */
    @Test
    fun resultsMatchTheSharedCases() {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        val cases = Json.parseToJsonElement(fixtures.parentFile.resolve("cases/list_search.json").readText()).jsonArray
        assertTrue(cases.isNotEmpty())
        fun strings(element: kotlinx.serialization.json.JsonElement) = element.jsonArray.map { it.jsonPrimitive.content }
        for (case in cases.map { it.jsonObject }) {
            val name = case.getValue("name").jsonPrimitive.content
            val items = case.getValue("conversations").jsonArray.map { it.jsonObject }.map {
                ConversationListItem(
                    it.getValue("id").jsonPrimitive.content, it.getValue("kind").jsonPrimitive.content == "group",
                    it.getValue("title").jsonPrimitive.content, null, 0, false, null, Instant.EPOCH,
                )
            }
            val context = SearchContext(
                memberNames = case.getValue("member_names").jsonObject.mapValues { strings(it.value) },
                directPartners = strings(case.getValue("direct_partners")).toSet(),
                directory = case.getValue("directory").jsonArray.map { it.jsonObject }.map {
                    UserRecord(it.getValue("id").jsonPrimitive.content, it.getValue("display_name").jsonPrimitive.content, null,
                        it.getValue("kind").jsonPrimitive.content)
                },
            )
            val results = ConversationSearch.results(case.getValue("query").jsonPrimitive.content, items, context)
            assertEquals(name, strings(case.getValue("directs")), results.directs.map { it.id })
            assertEquals(name, strings(case.getValue("people")), results.people.map { it.id })
            assertEquals(
                name,
                case.getValue("groups").jsonArray.map { it.jsonObject }.map { it.getValue("id").jsonPrimitive.content to strings(it.getValue("members")) },
                results.groups.map { it.item.id to it.members },
            )
        }
    }

    @Test
    fun aPersonFindsHerDirectConversationThenHerGroups() {
        val (conversations, people) = search("lea")
        assertEquals("the direct one first, then the group by member", listOf("Léa", "Famille"), conversations)
        assertEquals("Léa already has a direct conversation", emptyList<String>(), people)
    }

    @Test
    fun someoneWithoutADirectConversationIsOfferedInPeople() {
        val (conversations, people) = search("tom")
        assertEquals(listOf("Famille"), conversations)
        assertEquals(listOf("Tom"), people)
    }

    @Test
    fun caseAndAccentsAreIgnored() {
        val (conversations, people) = search("EVE")
        assertEquals(listOf("Travail"), conversations)
        assertEquals(listOf("Ève"), people)
        assertEquals("a group by its own name", listOf("Famille"), search("famil").first)
    }

    @Test
    fun theBotIsNeverAPersonNorAMemberMatch() {
        val (conversations, people) = search("ia")
        assertEquals("« Famille » does not match because the bot is a member", emptyList<String>(), conversations)
        assertEquals(emptyList<String>(), people)
    }

    /** #3: a person I blocked is neither offered among the people nor finds a group by their name. */
    @Test
    fun aBlockedPersonIsNotSearchedFor() {
        assertEquals(listOf("Travail") to listOf("Ève"), search("Ève"))
        store.replaceSettings(com.riento.bije.kit.model.SettingsDto(blockedUserIds = listOf("eve", "tom")))
        assertEquals(emptyList<String>() to emptyList<String>(), search("Ève"))
        assertEquals("not among the people either", emptyList<String>(), store.db.read { Queries.directory(it, me = Make.ME) }.filter { it.id in setOf("eve", "tom") }.map { it.id })
    }

    @Test
    fun blankQueryFindsNothing() {
        val (conversations, people) = search("   ")
        assertEquals(emptyList<String>(), conversations)
        assertEquals(emptyList<String>(), people)
    }

    @Test
    fun groupsKeepTheListOrder() {
        val items = store.db.read { Queries.conversationList(it, me = Make.ME) }
        val context = store.db.read { Queries.searchContext(it, me = Make.ME) }
        val results = ConversationSearch.results("a", items, context)
        val found = results.groups.map { it.item.id }
        assertEquals(items.map { it.id }.filter { it in found }, found)
    }
}

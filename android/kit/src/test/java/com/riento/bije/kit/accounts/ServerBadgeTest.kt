package com.riento.bije.kit.accounts

import com.riento.bije.kit.model.ServerInfoDto
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test
import java.io.File

class ServerBadgeTest {
    private fun account(id: String, url: String, added: Long, server: ServerInfoDto? = null, local: LocalAppearance = LocalAppearance()) =
        Account(id, url, "u", added, server = server, local = local)

    @Test
    fun derivedColourFollowsTheSharedCases() {
        val cases = Json.parseToJsonElement(
            File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/server_color.json").readText(),
        ).jsonObject
        assertEquals(ServerPalette.COLORS, cases.getValue("palette").jsonArray.map { it.jsonPrimitive.content })
        cases.getValue("cases").jsonArray.forEach {
            val o = it.jsonObject
            assertEquals(o.getValue("address").jsonPrimitive.content, o.getValue("color").jsonPrimitive.content,
                ServerPalette.derived(o.getValue("address").jsonPrimitive.content))
        }
    }

    private fun shared(name: String) = Json.parseToJsonElement(
        File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/$name").readText(),
    ).jsonObject

    /** Rule 6: the canonical address and its colour, and the colours' names (rule 9). */
    @Test
    fun canonicalAddressesAndNamesFollowTheSharedCases() {
        val cases = shared("server_color.json")
        cases.getValue("canonical").jsonArray.forEach {
            val o = it.jsonObject
            val input = o.getValue("input").jsonPrimitive.content
            assertEquals(input, o.getValue("canonical").jsonPrimitive.content, Accounts.canonical(input))
            assertEquals(input, o.getValue("color").jsonPrimitive.content, ServerPalette.derived(input))
        }
        assertEquals(cases.getValue("names").jsonArray.map { it.jsonPrimitive.content }, ServerPalette.NAMES)
        assertEquals("Moutarde", ServerPalette.name("#CA8A04"))
        assertEquals(null, ServerPalette.name("#123456"))
    }

    /** Rule 8 (`contract/cases/server_badges.json`): mine reserved first, then by order of addition, next free going round. */
    @Test
    fun antiDuplicateFollowsTheSharedScenarios() {
        shared("server_badges.json").getValue("scenarios").jsonArray.forEach { scenario ->
            val o = scenario.jsonObject
            val name = o.getValue("name").jsonPrimitive.content
            val accounts = o.getValue("accounts").jsonArray.mapIndexed { index, element ->
                val a = element.jsonObject
                fun opt(key: String) = a[key]?.takeIf { it !is kotlinx.serialization.json.JsonNull }?.jsonPrimitive?.content
                val id = a.getValue("id").jsonPrimitive.content
                val address = opt("address") ?: "https://s-$id.example"
                opt("derived")?.let { assertEquals(name, it, ServerPalette.derived(address)) }
                val info = opt("server_color")?.let { ServerInfoDto("S$id", "S$id", it) }
                account(id, address, index.toLong(), info, LocalAppearance(color = opt("mine")))
            }
            val expected = o.getValue("expected").jsonObject.mapValues { it.value.jsonPrimitive.content }
            assertEquals(name, expected, ServerBadges.resolve(accounts).mapValues { it.value.color })
        }
    }

    @Test
    fun aLocalColourOutsideThePaletteIsIgnored() {
        val badge = ServerBadges.resolve(listOf(account("a", "https://a.example", 1, ServerInfoDto("A", "A", "#7c3aed"), LocalAppearance(color = "#123456")))).getValue("a")
        assertEquals("#7c3aed", badge.color)
    }

    @Test
    fun orderIsMyImageThenLogoThenLetterOnColour() {
        val info = ServerInfoDto("Asso du quartier", "Asso", "#7c3aed", "https://asso.example/server/icon?v=1")
        val plain = ServerBadges.resolve(listOf(account("a", "https://asso.example", 1, info))).getValue("a")
        assertEquals("Asso", plain.shortName)
        assertEquals("A", plain.letter)
        assertEquals("#7c3aed", plain.color)
        assertEquals("https://asso.example/server/icon?v=1", plain.logoUrl)
        assertEquals(null, plain.imagePath)
        val mine = ServerBadges.resolve(listOf(account("a", "https://asso.example", 1, info, LocalAppearance("Quartier", "#0f9f6e", "/img.jpg")))).getValue("a")
        assertEquals("Quartier", mine.shortName)
        assertEquals("Q", mine.letter)
        assertEquals("#0f9f6e", mine.color)
        assertEquals("/img.jpg", mine.imagePath)
    }

    @Test
    fun withoutServerInfoTheHostStandsIn() {
        val badge = ServerBadges.resolve(listOf(account("a", "https://bije.example.fr", 1))).getValue("a")
        assertEquals("bije.example.fr", badge.name)
        assertEquals("bije", badge.shortName)
        assertEquals("B", badge.letter)
        assertEquals(ServerPalette.derived("https://bije.example.fr"), badge.color)
    }

    @Test
    fun theLaterAccountTakesTheNextFreeColour() {
        val same = ServerInfoDto("Famille", "Famille", "#2450ff")
        val badges = ServerBadges.resolve(
            listOf(account("b", "https://b.example", 2, same.copy(name = "Foot", shortName = "Foot")), account("a", "https://a.example", 1, same)),
        )
        assertEquals("#2450ff", badges.getValue("a").color)
        assertEquals("#0f9f6e", badges.getValue("b").color)
    }

    @Test
    fun myOwnColourIsNeverChanged() {
        val badges = ServerBadges.resolve(
            listOf(
                account("a", "https://a.example", 1, ServerInfoDto("A", "A", "#2450ff")),
                account("b", "https://b.example", 2, ServerInfoDto("B", "B", "#0f9f6e"), LocalAppearance(color = "#2450ff")),
            ),
        )
        assertEquals("#2450ff", badges.getValue("b").color)
    }

    @Test
    fun nextFreeSkipsTakenColours() {
        val accounts = listOf("#2450ff", "#0f9f6e", "#2450ff").mapIndexed { i, c ->
            account("$i", "https://s$i.example", i.toLong(), ServerInfoDto("S$i", "S$i", c))
        }
        val badges = ServerBadges.resolve(accounts)
        assertEquals("#e8710a", badges.getValue("2").color)
        assertEquals(3, badges.values.map { it.color }.toSet().size)
    }

    @Test
    fun unknownServerColourFallsBackToTheDerivedOne() {
        val badge = ServerBadges.resolve(listOf(account("a", "https://a.example", 1, ServerInfoDto("A", "A", "#123456")))).getValue("a")
        assertEquals(ServerPalette.derived("https://a.example"), badge.color)
        assertNotEquals("#123456", badge.color)
    }

    @Test
    fun letterIsTheFirstGraphemeUppercased() {
        assertEquals("É", ServerBadges.letter("école"))
        assertEquals("?", ServerBadges.letter(" "))
    }
}

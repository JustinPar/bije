package com.riento.bije.kit.presentation

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.kit.net.ApiError
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SlashCommandsTest {
    private val cases by lazy {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        Json.parseToJsonElement(fixtures.parentFile.resolve("cases/commands.json").readText()).jsonObject
    }

    /** The server's list (`contract/fixtures/commands.json`): eight commands, `rappelperso` an `app` one. */
    private val commands by lazy { Fixture.decode<List<SlashCommand>>("commands") }

    /** Shared cases (`contract/cases/commands.json`): a known command, or an ordinary message. */
    @Test
    fun parseMatchesTheSharedCases() {
        val parse = cases.getValue("parse").jsonArray
        assertTrue(parse.isNotEmpty())
        for (case in parse) {
            val obj = case.jsonObject
            val text = obj.getValue("text").jsonPrimitive.content
            val command = obj.getValue("command")
            val expected = if (command is JsonNull) null else command.jsonPrimitive.content to obj.getValue("arg").jsonPrimitive.content
            assertEquals(text, expected, SlashCommands.parse(text))
            assertEquals("$text, with the server's list", expected, SlashCommands.parse(text, commands))
        }
    }

    /** Shared cases: the names offered for the composer text, the cursor at the end, in list order. */
    @Test
    fun menuMatchesTheSharedCases() {
        val menu = cases.getValue("menu").jsonArray
        assertTrue(menu.isNotEmpty())
        for (case in menu) {
            val obj = case.jsonObject
            val text = obj.getValue("text").jsonPrimitive.content
            val names = obj.getValue("names").jsonArray.map { it.jsonPrimitive.content }
            assertEquals(text, names, SlashCommands.menu(text, commands).map { it.name })
        }
    }

    @Test
    fun theMenuFollowsTheCursor() {
        // The « / » word before the cursor, not the end of the text.
        assertEquals(listOf("sondage"), SlashCommands.menu("a /so b", commands, cursor = 5).map { it.name })
        assertEquals(emptyList<String>(), SlashCommands.menu("a /so b", commands, cursor = 7).map { it.name })
        assertEquals(listOf("rappel", "rappelperso", "rappelatous"), SlashCommands.menu("/ra salut", commands, cursor = 3).map { it.name })
    }

    @Test
    fun shortcutsTheAppCannotOpenAreHidden() {
        val unknown = commands + SlashCommand("de", "", "Lance un dé", "app")
        assertEquals(
            listOf("qui", "rappel", "rappelperso", "rappelatous", "traduire", "reecrire", "sondage", "bijou"),
            SlashCommands.menu("/", unknown).map { it.name },
        )
        assertEquals(listOf("de"), SlashCommands.menu("/d", commands + SlashCommand("de", "", "Lance un dé", "server")).map { it.name })
        assertNull(SlashCommands.parse("/de 6", unknown))
    }

    @Test
    fun withoutTheServersListTheScreensStillOpen() {
        assertEquals("sondage" to "x", SlashCommands.parse("/sondage x", emptyList()))
        assertEquals("rappelperso" to "demain x", SlashCommands.parse("/rappelperso demain x", emptyList()))
        // An older list without the shortcuts: they open all the same.
        assertEquals("bijou" to "", SlashCommands.parse("/bijou", commands.filter { it.kind == SlashCommand.SERVER }))
    }

    @Test
    fun choosingARowReplacesTheWordAtTheCursor() {
        val rappel = commands.first { it.name == "rappel" }
        val sondage = commands.first { it.name == "sondage" }
        assertEquals(SlashCommands.Completion("/rappel ", 8), SlashCommands.complete("/ra", 3, rappel))
        assertEquals(SlashCommands.Completion("On mange où ? /sondage ", 23), SlashCommands.complete("On mange où ? /s", 16, sondage))
        // In the middle of the text: the rest stays, a single space between.
        assertEquals(SlashCommands.Completion("a /sondage b", 11), SlashCommands.complete("a /so b", 5, sondage))
        assertNull(SlashCommands.complete("salut", 5, sondage))
    }

    @Test
    fun incompleteMessageQuotesTheUsage() {
        assertEquals("Commande incomplète : /rappel <quand> <texte>", SlashCommands.usageError(commands[1]))
    }

    /** The aliases of `GET /commands` (`/remind` for `/rappel`) are decoded. */
    @Test
    fun fixtureCarriesTheAliases() {
        assertEquals(8, commands.size)
        assertEquals(listOf("réécrire", "rewrite"), commands.first { it.name == "reecrire" }.aliases)
        assertEquals(listOf("remind"), commands.first { it.name == "rappel" }.aliases)
        assertEquals(SlashCommand.APP, commands.first { it.name == "rappelperso" }.kind)
        assertEquals(("rappel" to "2h x"), SlashCommands.parse("/Remind 2h x", commands))
    }

    /** `/traduire` and `/reecrire` (2026-11-04): known without the server's list, only at the very start. */
    @Test
    fun translationsAreKnownAtTheStartOnly() {
        assertEquals("traduire" to "anglais Salut", SlashCommands.parse("/traduire anglais Salut", emptyList()))
        assertEquals("reecrire" to "de Hallo", SlashCommands.parse("/RÉÉCRIRE de Hallo", emptyList()))
        assertTrue(SlashCommands.isTranslation("/translate en"))
        assertTrue(SlashCommands.isTranslation("/rewrite it Ciao"))
        assertFalse(SlashCommands.isTranslation("salut /traduire anglais"))
        assertFalse(SlashCommands.isTranslation("/qui"))
        assertFalse(SlashCommands.isTranslation("//traduire anglais"))
    }

    @Test
    fun translationRefusals() {
        assertEquals(SlashCommands.TRANSLATION_UNAVAILABLE, SlashCommands.translationRefusal(ApiError.Http(503, "ai_unavailable", "")))
        assertEquals(SlashCommands.TRANSLATION_UNAVAILABLE, SlashCommands.translationRefusal(ApiError.Http(504, "ai_timeout", "the AI is busy")))
        // A 504 without a JSON body (a proxy that cut the call) too: retrying would call the AI again.
        assertEquals(SlashCommands.TRANSLATION_UNAVAILABLE, SlashCommands.translationRefusal(ApiError.Http(504, "http_504", "")))
        assertEquals(
            "Langue inconnue. Exemple : /traduire anglais <texte>",
            SlashCommands.translationRefusal(ApiError.Http(400, "bad_request", "unknown language")),
        )
        // The example names the command typed.
        assertEquals(
            "Langue inconnue. Exemple : /reecrire anglais <texte>",
            SlashCommands.translationRefusal(ApiError.Http(400, "bad_request", "unknown language"), SlashCommands.REWRITE),
        )
        assertEquals("Rien à traduire dans ce message", SlashCommands.translationRefusal(ApiError.Http(400, "bad_request", "nothing to translate in this message")))
        assertEquals("Ce message est déjà dans cette langue", SlashCommands.translationRefusal(ApiError.Http(400, "bad_request", "this message is already in fr")))
        // The other 400s follow the commands' usage error; another 5xx is no translation refusal.
        assertNull(SlashCommands.translationRefusal(ApiError.Http(400, "bad_request", "missing text")))
        assertNull(SlashCommands.translationRefusal(ApiError.Http(503, "internal", "")))
        assertNull(SlashCommands.translationRefusal(ApiError.Transport("offline")))
        assertEquals("Commande incomplète : /traduire <langue> [texte]", SlashCommands.usageError(commands.first { it.name == "traduire" }))
    }
}

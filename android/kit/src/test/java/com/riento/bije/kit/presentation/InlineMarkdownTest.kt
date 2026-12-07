package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.Queries
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

private typealias S = InlineMarkdown.Span

class InlineMarkdownTest {
    @Test
    fun boldAndItalicMarkers() {
        assertEquals(listOf(S("gras", bold = true)), InlineMarkdown.spans("**gras**"))
        assertEquals(listOf(S("italique", italic = true)), InlineMarkdown.spans("__italique__"))
        assertEquals(
            listOf(S("un "), S("mot", italic = true), S(" et "), S("un autre", italic = true), S(" !")),
            InlineMarkdown.spans("un *mot* et _un autre_ !"),
        )
        assertEquals(
            listOf(S("gras ", bold = true), S("et italique", bold = true, italic = true)),
            InlineMarkdown.spans("**gras _et italique_**"),
        )
        assertEquals(listOf(S("("), S("oui", bold = true), S(")")), InlineMarkdown.spans("(**oui**)"))
    }

    /** Review Focus 2: ordinary text keeps every character and gets no style. */
    @Test
    fun plainTextNeverLosesCharacters() {
        val samples = listOf(
            "snake_case_word", "file_name.txt", "2 * 3 * 4 = 24", "prix : 5*", "a ** b", "**pas fermé",
            "_a_b", "*x\ny*", "****", "https://exemple.fr/a_b_c?d=*e*f", "C:\\dossier\\fichier",
            "`pas fermé [lien](exemple.fr) # titre", "👍 _", "* liste\n* encore", "",
        )
        for (sample in samples) {
            assertEquals(sample, sample, InlineMarkdown.plainText(sample))
            assertTrue(sample, InlineMarkdown.spans(sample).all { !it.bold && !it.italic })
        }
    }

    /** Swift checks its `AttributedString`; the Android UI builds its own styled text from the same spans. */
    @Test
    fun spansCarryThePresentationIntents() {
        val spans = InlineMarkdown.spans("salut **toi** _là_")
        assertEquals("salut toi là", spans.joinToString("") { it.text })
        assertEquals(listOf("salut ", "toi", " ", "là"), spans.map { it.text })
        assertEquals(S("salut "), spans[0])
        assertEquals(S("toi", bold = true), spans[1])
        assertEquals(S("là", italic = true), spans[3])
    }

    @Test
    fun previewTextDropsTheMarkers() {
        assertEquals("RDV à midi", Queries.previewText(kind = "text", body = "**RDV** à _midi_", deleted = false))
        assertEquals("📷 la plage", Queries.previewText(kind = "image", body = "*la* plage", deleted = false))
        assertEquals("snake_case", Queries.previewText(kind = "text", body = "snake_case", deleted = false))
    }

    /** Shared cases (`contract/cases/links.json`): every link as (text, URL), consecutive spans of one link merged. */
    @Test
    fun linksMatchTheSharedCases() {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        val cases = Json.parseToJsonElement(fixtures.parentFile.resolve("cases/links.json").readText()).jsonArray
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val input = case.jsonObject.getValue("input").jsonPrimitive.content
            val expected = case.jsonObject.getValue("links").jsonArray.map {
                it.jsonObject.getValue("text").jsonPrimitive.content to it.jsonObject.getValue("url").jsonPrimitive.content
            }
            assertEquals(input, expected, InlineMarkdown.links(InlineMarkdown.spans(input)).map { it.text to it.url })
            assertEquals(input, expected, MarkdownDocument.parse(input).links.map { it.text to it.url })
            // « Liens » shows a message without a card under its first link (spec 2026-10-20-media-links-files-design.md).
            assertEquals(input, expected.firstOrNull()?.second, MarkdownDocument.firstLink(input))
        }
    }

    /** Like the server's filter of the « Liens » tab: a link in a code block does not count, one after it does. */
    @Test
    fun theFirstLinkSkipsCode() {
        assertEquals(null, MarkdownDocument.firstLink("```\nwww.exemple.fr\n```"))
        assertEquals("https://autre.fr", MarkdownDocument.firstLink("```\nwww.exemple.fr\n```\nvoir autre.fr"))
        assertEquals("https://exemple.fr", MarkdownDocument.firstLink("# Titre\n- [le site](https://exemple.fr) et www.autre.fr"))
        assertEquals(null, MarkdownDocument.firstLink("pas de lien ici"))
    }

    /** Like a bare `http(s)://` link, a link without a scheme is not formatting. */
    @Test
    fun schemelessLinkIsNotFormatting() {
        assertFalse(InlineMarkdown.parse("va sur www.exemple.fr").second)
    }
}

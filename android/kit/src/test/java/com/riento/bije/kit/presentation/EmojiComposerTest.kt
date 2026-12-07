package com.riento.bije.kit.presentation

import android.content.Context
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
class EmojiComposerTest {
    private val cases by lazy {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        Json.parseToJsonElement(fixtures.parentFile.resolve("cases/emoji.json").readText()).jsonObject
    }

    @Test
    fun listIsLoaded() {
        assertEquals(1870, EmojiComposer.all.size)
        assertTrue(EmojiComposer.all.first().n.isNotEmpty())
    }

    /** Shared cases (`contract/cases/emoji.json`): when the menu opens, and on what. */
    @Test
    fun queriesMatchTheSharedCases() {
        val queries = cases.getValue("queries").jsonArray
        assertTrue(queries.isNotEmpty())
        for (case in queries) {
            val text = case.jsonObject.getValue("text").jsonPrimitive.content
            val expected = case.jsonObject.getValue("query").let { if (it is JsonNull) null else it.jsonPrimitive.content }
            assertEquals(text, expected, EmojiComposer.query(text))
        }
    }

    /** Shared cases: the first emojis in order, and the code shown on the first row. */
    @Test
    fun searchMatchesTheSharedCases() {
        val searches = cases.getValue("search").jsonArray
        assertTrue(searches.isNotEmpty())
        for (case in searches) {
            val obj = case.jsonObject
            val query = obj.getValue("query").jsonPrimitive.content
            val usage = obj["usage"]?.jsonObject?.mapValues { it.value.jsonPrimitive.int }.orEmpty()
            val emojis = obj.getValue("emojis").jsonArray.map { it.jsonPrimitive.content }
            val code = obj.getValue("code").let { if (it is JsonNull) null else it.jsonPrimitive.content }
            val results = EmojiComposer.search(query, usage)
            assertEquals(query, emojis, results.take(emojis.size).map { it.emoji })
            if (emojis.isEmpty()) assertTrue(query, results.isEmpty())
            assertEquals(query, code, results.firstOrNull()?.code)
        }
    }

    @Test
    fun atMostEightRows() {
        assertEquals(EmojiComposer.MAX_SUGGESTIONS, EmojiComposer.search("s").size)
    }

    @Test
    fun completionReplacesTheQueryWithTheEmojiAndASpace() {
        assertEquals("salut 😂 ", EmojiComposer.complete("salut :jo", "😂"))
        assertEquals("😂 ", EmojiComposer.complete(":joy", "😂"))
        assertEquals("ligne\n🔥 ", EmojiComposer.complete("ligne\n:feu", "🔥"))
        assertEquals("10:30", EmojiComposer.complete("10:30", "😂"))
    }

    @Test
    fun usageIgnoresTheVariationSelector() {
        assertEquals("👍", EmojiComposer.usageKey("👍️"))
        // The file holds « 👍️ » with U+FE0F; a count stored without it still lifts it.
        val plain = EmojiComposer.search("pouce")
        assertEquals("👍", EmojiComposer.usageKey(plain.first().emoji))
        val lifted = EmojiComposer.search("pouce", mapOf("👎" to 3))
        assertEquals("👎", EmojiComposer.usageKey(lifted.first().emoji))
    }

    @Test
    fun countsArePerEmojiOnThisDevice() {
        val prefs = RuntimeEnvironment.getApplication().getSharedPreferences("bije.test.${System.nanoTime()}", Context.MODE_PRIVATE)
        val store = SharedPreferencesEmojiUsage(prefs)
        assertTrue(store.counts().isEmpty())
        store.record("👍️")
        store.record("👍")
        store.record("🔥")
        assertEquals(mapOf("👍" to 2, "🔥" to 1), store.counts())
        assertNull(store.counts()["👍️"])
    }
}

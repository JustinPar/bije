package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.VoiceDto
import com.riento.bije.kit.presentation.MessageSearchResults.Phase
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Message search (#31): the shared cases of `contract/cases/message_search.json`, the row's texts and the pages. */
class MessageSearchTest {
    private val cases: JsonObject by lazy {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        Json.parseToJsonElement(fixtures.parentFile.resolve("cases/message_search.json").readText()).jsonObject
    }

    private fun JsonObject.text(key: String): String? = get(key)?.takeIf { it != JsonNull }?.jsonPrimitive?.content

    private fun section(name: String): List<JsonObject> =
        cases.getValue(name).jsonArray.map { it.jsonObject }.also { assertTrue(name, it.isNotEmpty()) }

    @Test
    fun foldMatchesTheSharedCases() {
        for (case in section("fold")) {
            assertEquals(case.text("text"), case.text("folded"), MessageSearch.fold(case.text("text")!!))
        }
    }

    @Test
    fun matchesMatchTheSharedCases() {
        for (case in section("matches")) {
            val expected = case.getValue("matches").jsonPrimitive.boolean
            assertEquals(case.text("name"), expected, MessageSearch.matches(case.text("text")!!, case.text("query")!!))
        }
    }

    @Test
    fun excerptsMatchTheSharedCases() {
        for (case in section("excerpt")) {
            val label = case.text("name")
            val excerpt = MessageSearch.excerpt(case.text("query")!!, case.text("body") ?: "", case.text("transcript"), case.text("file_name"))
            assertEquals(label, case.text("excerpt"), excerpt.text)
            val expected = case.getValue("highlights").jsonArray.map { it.jsonPrimitive.content }
            assertEquals(label, expected, excerpt.highlights.map { excerpt.text.substring(it.first, it.last + 1) })
        }
    }

    @Test
    fun termsAreSplitOnWhiteSpaceRepeatsDroppedTenKept() {
        assertEquals(listOf("gare", "lyon"), MessageSearch.terms("  gare\tlyon \n gare "))
        assertEquals((1..10).map { "w$it" }, MessageSearch.terms((1..12).joinToString(" ") { "w$it" }))
        // Repeats are dropped before folding: both spellings stay.
        assertEquals(listOf("Café", "cafe"), MessageSearch.terms("Café cafe"))
        assertEquals(emptyList<String>(), MessageSearch.terms("   "))
    }

    @Test
    fun theQueryIsTrimmedAndAsksNothingUnderTwoCharacters() {
        assertNull(MessageSearch.query(""))
        assertNull(MessageSearch.query("  a  "))
        // One emoji is one character, as the server counts.
        assertNull(MessageSearch.query("😀"))
        assertEquals("😀😀", MessageSearch.query(" 😀😀 "))
        assertEquals("la gare", MessageSearch.query("  la gare "))
        assertEquals("a".repeat(100), MessageSearch.query("a".repeat(120)))
    }

    @Test
    fun aMessageShowsItsTextTranscriptOrFileName() {
        val voice = Make.message("v", "g", 1, body = "", kind = "voice")
            .copy(voice = VoiceDto(4000, "done", transcript = "On se voit à la gare"))
        assertEquals("On se voit à la gare", MessageSearch.excerpt(voice, "gare").text)
        val file = Make.message("f", "g", 2, body = "Voilà", kind = "file").copy(file = FileDto("Facture.pdf", 10))
        assertEquals("Facture.pdf", MessageSearch.excerpt(file, "facture").text)
        assertEquals("Voilà", MessageSearch.excerpt(file, "voila").text)
    }

    @Test
    fun pictogramsFollowTheListPreviewWithoutRepeatingTheExcerptsOwn() {
        assertEquals("🎤", MessageSearch.pictogram(Make.message("a", "g", 1, kind = "voice"), "On se voit"))
        assertEquals("📎", MessageSearch.pictogram(Make.message("a", "g", 1, kind = "file"), "Facture.pdf"))
        assertEquals("📷", MessageSearch.pictogram(Make.message("a", "g", 1, kind = "image"), "La plage"))
        val gif = Make.message("a", "g", 1, kind = "image").copy(image = ImageDto("image/gif", 1, 1, animated = true))
        assertEquals("📷", MessageSearch.pictogram(gif, "Bravo"))
        assertNull(MessageSearch.pictogram(Make.message("a", "g", 1), "Salut"))
        val poll = Make.message("a", "g", 1, kind = "poll", body = "📊 Sondage : Pizza ?")
        assertNull(MessageSearch.pictogram(poll, MessageSearch.excerpt(poll, "pizza").text))
        // A cut excerpt lost its sign: it comes back in front.
        assertEquals("📊", MessageSearch.pictogram(poll, "…Pizza ou crêpes ?"))
        assertNull(MessageSearch.pictogram(Make.message("a", "g", 1, kind = "bijou"), "💎 Bijou : Les 30 ans de Rob"))
        assertEquals("💎", MessageSearch.pictogram(Make.message("a", "g", 1, kind = "bijou"), "…ans de Rob"))
    }

    @Test
    fun authorPrefixesLikeTheList() {
        val mine = MessageSearch.Hit(Make.message("a", "g", 1, author = Make.ME), "Moi", isMine = true)
        val lea = MessageSearch.Hit(Make.message("b", "g", 2, author = "lea"), "Le Baron @Léa", isMine = false)
        assertEquals("Toi : ", MessageSearch.listPrefix(mine, isGroup = true))
        assertEquals("Toi : ", MessageSearch.listPrefix(mine, isGroup = false))
        assertEquals("Le Baron @Léa : ", MessageSearch.listPrefix(lea, isGroup = true))
        assertNull(MessageSearch.listPrefix(lea, isGroup = false))
        assertEquals("Toi", mine.author)
        assertEquals("Le Baron @Léa", lea.author)
    }

    private fun hit(id: String) = MessageSearch.Hit(Make.message(id, "g", 1), "Tom", isMine = false)

    private fun page(vararg ids: String, next: String? = null) = MessageSearch.Page(ids.map(::hit), next)

    @Test
    fun pagesFollowNextBeforeUntilTheEnd() {
        var results = MessageSearchResults(query = "gare", phase = Phase.LOADING)
        assertEquals(MessageSearch.SEARCHING, results.status(inConversation = false))
        assertTrue(results.showsSection)
        assertFalse(results.foundNothing)
        results = results.appending(page("m3", "m2", next = "m2"))
        assertEquals(Phase.RESULTS, results.phase)
        assertNull(results.status(inConversation = false))
        assertEquals("m2", results.nextBefore)
        assertTrue(results.canLoadMore)
        results = results.copy(loadingMore = true)
        assertFalse(results.canLoadMore)
        // A message listed twice stays once; a page without next_before is the last one.
        results = results.appending(page("m2", "m1"))
        assertEquals(listOf("m3", "m2", "m1"), results.hits.map { it.message.id })
        assertFalse(results.loadingMore)
        assertFalse(results.hasMore)
        assertFalse(results.canLoadMore)
    }

    @Test
    fun aFailedNextPageKeepsTheRowsUntilRetry() {
        val results = MessageSearchResults(query = "gare", phase = Phase.LOADING).appending(page("m2", next = "m2"))
            .copy(loadingMore = true).moreFailed(MessageSearch.FAILED)
        assertEquals(listOf("m2"), results.hits.map { it.message.id })
        assertEquals(MessageSearch.FAILED, results.moreError)
        assertFalse(results.canLoadMore)
        assertTrue(results.appending(page("m1")).moreError == null)
    }

    @Test
    fun statesOfTheSection() {
        val empty = MessageSearchResults(query = "zzz", phase = Phase.LOADING).appending(page())
        assertEquals(Phase.EMPTY, empty.phase)
        assertEquals("Aucun message", empty.status(inConversation = false))
        assertEquals("Aucun message trouvé", empty.status(inConversation = true))
        assertTrue(empty.foundNothing)
        val failed = empty.failed(Phase.FAILED)
        assertEquals("Impossible de chercher dans les messages.", failed.status(false))
        assertTrue(failed.offersRetry)
        assertFalse(failed.foundNothing)
        val limited = empty.failed(Phase.RATE_LIMITED)
        assertEquals("Trop de recherches, réessaie dans un instant.", limited.status(false))
        // A server older than the search: no section in the list, a line in a conversation.
        val old = empty.failed(Phase.UNAVAILABLE)
        assertFalse(old.showsSection)
        assertNull(old.status(inConversation = false))
        assertEquals("La recherche n'est pas disponible sur ce serveur.", old.status(inConversation = true))
        assertTrue(old.foundNothing)
        assertFalse(old.offersRetry)
        assertFalse(MessageSearchResults().showsSection)
    }

    @Test
    fun navigationCountsAndGreysTheEnds() {
        val more = MessageSearchResults(query = "gare", phase = Phase.LOADING).appending(page("m3", "m2", "m1", next = "m1"))
        assertEquals("1 sur 3+", more.position(0))
        assertEquals("3 sur 3+", more.position(2))
        assertFalse(more.hasNewer(0))
        assertTrue(more.hasNewer(2))
        // The last one loaded: ↑ stays on while a page remains.
        assertTrue(more.hasOlder(2))
        val all = more.appending(page())
        assertEquals("3 sur 3", all.position(2))
        assertFalse(all.hasOlder(2))
        assertTrue(all.hasOlder(1))
        assertEquals("1 sur 12", MessageSearch.position(0, 12, more = false))
        assertEquals("3 sur 12+", MessageSearch.position(2, 12, more = true))
    }

    private fun hitIn(id: String, conversationId: String, mine: Boolean = false) =
        MessageSearch.Hit(Make.message(id, conversationId, 1), "Tom", isMine = mine)

    /** Spec 2026-11-20-conversation-bijoux-design.md: the results of the conversation's Bijoux, mixed with its own. */
    private val withBijoux = MessageSearchResults(query = "gare", phase = Phase.LOADING).appending(
        MessageSearch.Page(
            listOf(hitIn("m5", "g"), hitIn("b4", "pique", mine = true), hitIn("x3", "unknown"), hitIn("m2", "g"), hitIn("b1", "pique")),
            nextBefore = "b1",
        ),
    )

    @Test
    fun aResultFromABijouSaysItsDiscussionAndAnUnknownOneIsLeftOut() {
        val rows = MessageSearch.rows(withBijoux.hits, "g", mapOf("pique" to "Pique-nique", "g" to "Famille"))
        assertEquals(listOf(0, 1, 3, 4), rows.map { it.index })
        assertEquals(listOf(null, "Pique-nique", null, "Pique-nique"), rows.map { it.discussion })
        assertEquals(listOf("Tom", "💎 Pique-nique · Toi", "Tom", "💎 Pique-nique · Tom"), rows.map { it.author })
        assertEquals("💎 Pique-nique · Le Baron @Léa", MessageSearch.bijouAuthor("Pique-nique", "Le Baron @Léa"))
        // The conversation's own results show without a known title.
        assertEquals(listOf(0, 3), MessageSearch.rows(withBijoux.hits, "g", emptyMap()).map { it.index })
    }

    @Test
    fun theBarCountsAndReachesOnlyTheConversationsOwnResults() {
        assertEquals("1 sur 2+", withBijoux.position(0, "g"))
        assertEquals("2 sur 2+", withBijoux.position(3, "g"))
        // ↑ skips the Bijoux' results; past the last one loaded, it waits for a next page.
        assertEquals(3, withBijoux.olderIndex(0, "g"))
        assertNull(withBijoux.olderIndex(3, "g"))
        assertTrue(withBijoux.hasOlder(3, "g"))
        // ↓ too.
        assertEquals(0, withBijoux.newerIndex(3, "g"))
        assertTrue(withBijoux.hasNewer(3, "g"))
        assertNull(withBijoux.newerIndex(0, "g"))
        assertFalse(withBijoux.hasNewer(0, "g"))
        val all = withBijoux.appending(MessageSearch.Page(listOf(hitIn("b0", "pique")), nextBefore = null))
        assertEquals("2 sur 2", all.position(3, "g"))
        assertNull(all.olderIndex(3, "g"))
        assertFalse(all.hasOlder(3, "g"))
        // Only the conversation's own results: the same as before.
        val plain = MessageSearchResults(query = "gare", phase = Phase.LOADING).appending(page("m3", "m2", "m1"))
        assertEquals(plain.position(1), plain.position(1, "g"))
        assertEquals(2, plain.olderIndex(1, "g"))
        assertEquals(0, plain.newerIndex(1, "g"))
    }
}

package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.LinkPreviewDto
import com.riento.bije.kit.model.SharedPage
import com.riento.bije.kit.model.SharedTab
import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** « Médias, liens et fichiers »: what a row shows, the texts, and the pages of a tab. */
class SharedItemsTest {
    private val paris = ZoneId.of("Europe/Paris")

    @Test
    fun aLinkRowShowsTheCardsLinkElseTheBodysFirstOne() {
        val bare = Make.message("m1", "g", 1, body = "regarde **www.exemple.fr/a** et autre.fr")
        assertEquals("https://www.exemple.fr/a", SharedItems.link(bare))
        assertEquals("exemple.fr", SharedItems.linkTitle(bare, "https://www.exemple.fr/a"))
        val card = bare.copy(linkPreview = LinkPreviewDto("https://exemple.fr/article", title = "Un article"))
        assertEquals("https://exemple.fr/article", SharedItems.link(card))
        assertEquals("Un article", SharedItems.linkTitle(card, "https://exemple.fr/article"))
        val untitled = bare.copy(linkPreview = LinkPreviewDto("https://exemple.fr/article", siteName = "Le Journal"))
        assertEquals("Le Journal", SharedItems.linkTitle(untitled, "https://exemple.fr/article"))
        // A card that is not a web page is never opened: the body's link is.
        val odd = bare.copy(linkPreview = LinkPreviewDto("javascript:alert(1)"))
        assertEquals("https://www.exemple.fr/a", SharedItems.link(odd))
        assertNull(SharedItems.link(Make.message("m2", "g", 2, body = "`www.exemple.fr`")))
    }

    @Test
    fun theHostDropsWwwAndAnAddressWithoutOneIsItsOwnTitle() {
        assertEquals("exemple.fr", SharedItems.host("https://www.exemple.fr/page?x=1"))
        assertEquals("sous.exemple.fr", SharedItems.host("https://sous.exemple.fr"))
        assertNull(SharedItems.host("pas une adresse"))
        val message = Make.message("m1", "g", 1, body = "x")
        assertEquals("https://", SharedItems.linkTitle(message, "https://"))
    }

    @Test
    fun bylineAndCounts() {
        val now = Instant.parse("2026-10-20T12:00:00Z")
        assertEquals("Léa · 13:05", SharedItems.byline("Léa", Instant.parse("2026-10-20T11:05:00Z"), now, paris))
        assertEquals("Tom · 01/09/2026", SharedItems.byline("Tom", Instant.parse("2026-09-01T10:00:00Z"), now, paris))
        assertEquals("1 sélectionné", SharedItems.selectionCount(1))
        assertEquals("3 sélectionnés", SharedItems.selectionCount(3))
    }

    @Test
    fun savedFeedbackSaysWhatWorked() {
        assertEquals("3 photos enregistrées", SharedItems.savedFeedback(SharedTab.MEDIA, 3, 3))
        assertEquals("1 photo enregistrée", SharedItems.savedFeedback(SharedTab.MEDIA, 1, 1))
        assertEquals("2 sur 3 enregistrées", SharedItems.savedFeedback(SharedTab.MEDIA, 2, 3))
        assertEquals("Aucune photo enregistrée", SharedItems.savedFeedback(SharedTab.MEDIA, 0, 2))
        assertEquals("3 fichiers enregistrés", SharedItems.savedFeedback(SharedTab.FILES, 3, 3))
        assertEquals("1 fichier enregistré", SharedItems.savedFeedback(SharedTab.FILES, 1, 1))
        assertEquals("1 sur 2 enregistré", SharedItems.savedFeedback(SharedTab.FILES, 1, 2))
        assertEquals("https://a.fr\nhttps://b.fr", SharedItems.copiedText(listOf("https://a.fr", "https://b.fr")))
        assertEquals("Lien copié", SharedItems.copiedFeedback(1))
        assertEquals("2 liens copiés", SharedItems.copiedFeedback(2))
    }

    @Test
    fun tabTexts() {
        assertEquals(listOf("Médias", "Liens", "Fichiers"), SharedTab.entries.map(SharedItems::title))
        assertEquals(listOf("Aucun média", "Aucun lien", "Aucun fichier"), SharedTab.entries.map(SharedItems::empty))
        val gif = Make.message("m1", "g", 1, kind = "image").copy(image = ImageDto("image/gif", 1, 1, animated = true))
        assertTrue(SharedItems.mediaLabel(gif, "Tom").startsWith("GIF de Tom, "))
        assertTrue(SharedItems.mediaLabel(gif.copy(image = null), "Tom").startsWith("Photo de Tom, "))
    }

    private fun page(vararg seqs: Long) = SharedPage(seqs.map { Make.message("m$it", "g", it) })

    @Test
    fun pagesAskForWhatIsOlderUntilAShortOne() {
        var list = SharedList()
        assertTrue(list.canLoadMore)
        assertNull("the first page starts from the newest", list.before)
        list = list.started()
        assertFalse("one page at a time", list.canLoadMore)
        list = list.appending(page(9, 8, 7), limit = 3)
        assertEquals(7L, list.before)
        assertTrue(list.canLoadMore)
        list = list.started().appending(page(7, 6), limit = 3)
        assertEquals("a message already listed stays once", listOf(9L, 8L, 7L, 6L), list.messages.map { it.seq })
        assertTrue("shorter than the limit: nothing older", list.end)
        assertFalse(list.canLoadMore)
    }

    /** A page of « Liens » cut short by the server's scan limit, even empty, goes on from its `next_before`. */
    @Test
    fun aShortPageWithANextBeforeGoesOn() {
        var list = SharedList().started().appending(SharedPage(page(900).messages, nextBefore = 400), limit = 50)
        assertEquals(400L, list.before)
        assertTrue(list.canLoadMore)
        list = list.started().appending(SharedPage(nextBefore = 120), limit = 50)
        assertEquals(120L, list.before)
        assertEquals(2, list.pages)
        assertTrue(list.canLoadMore)
        list = list.started().appending(page(80), limit = 50)
        assertEquals(listOf(900L, 80L), list.messages.map { it.seq })
        assertTrue(list.end)
    }

    @Test
    fun aFailureWaitsForRetry() {
        val failed = SharedList().started().failed("Pas de connexion au serveur.")
        assertEquals("Pas de connexion au serveur.", failed.error)
        assertFalse(failed.loading)
        assertFalse("no automatic retry", failed.canLoadMore)
        val retried = failed.started()
        assertNull(retried.error)
        assertTrue(retried.loading)
        assertTrue(retried.appending(SharedPage(), limit = 50).let { it.end && it.isEmpty })
    }
}

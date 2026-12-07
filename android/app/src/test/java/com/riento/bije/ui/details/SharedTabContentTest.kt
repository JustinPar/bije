package com.riento.bije.ui.details

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.LinkPreviewDto
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.SharedPage
import com.riento.bije.kit.model.SharedTab
import com.riento.bije.kit.presentation.SharedList
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** « Médias, liens et fichiers »: what a tab shows, opens and selects. */
@RunWith(RobolectricTestRunner::class)
class SharedTabContentTest {
    @get:Rule val compose = createComposeRule()

    private val events = mutableListOf<String>()
    private val actions = SharedTabActions(
        onOpen = { events += "open:${it.id}" }, onToggle = { events += "toggle:$it" }, onLoadMore = { events += "more" }, onRetry = { events += "retry" },
    )

    private fun message(id: String, kind: String, mediaId: String? = null) =
        MessageDto(id = id, conversationId = "g", seq = 1, authorId = "tom", kind = kind, mediaId = mediaId, createdAt = Instant.now())

    private fun show(tab: SharedTab, list: SharedList, saved: Set<String> = emptySet(), selection: Set<String>? = null) {
        compose.setContent { BijeTheme { SharedTabContent(tab, list, saved, selection, { "Tom" }, emptySet(), actions) } }
    }

    private fun ended(vararg messages: MessageDto) = SharedList().appending(SharedPage(messages.toList()), limit = 50)

    @Test
    fun anEmptyTabSaysSo() {
        show(SharedTab.LINKS, ended())
        compose.onNodeWithText("Aucun lien").assertIsDisplayed()
    }

    @Test
    fun aFailureOffersToRetry() {
        show(SharedTab.MEDIA, SharedList().failed("Pas de connexion au serveur."))
        compose.onNodeWithText("Pas de connexion au serveur.").assertIsDisplayed()
        compose.onNodeWithText("Réessayer").performClick()
        assertEquals(listOf("retry"), events)
    }

    @Test
    fun theGridMarksGifsAndSavedPhotosAndOpensThem() {
        val gif = message("m1", "image", "media1").copy(image = ImageDto("image/gif", 10, 10, animated = true))
        show(SharedTab.MEDIA, ended(gif, message("m2", "image", "media2")), saved = setOf("media1"))
        // The « GIF » badge is drawn only: the cell's label says it.
        compose.onNodeWithTag("shared.media.m1").assert(hasContentDescription("GIF de Tom", substring = true))
        compose.onNodeWithContentDescription("Déjà enregistrée", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("shared.media.m2").performClick()
        assertEquals(listOf("open:m2"), events)
    }

    @Test
    fun aListNotFullyLoadedAsksForMore() {
        val first = SharedList().appending(SharedPage(listOf(message("m1", "image", "media1"))), limit = 1)
        show(SharedTab.MEDIA, first)
        compose.waitForIdle()
        assertEquals(listOf("more"), events)
    }

    @Test
    fun selectingChoosesInsteadOfOpening() {
        var selection by mutableStateOf<Set<String>?>(emptySet())
        val list = ended(message("f1", "file", "media1").copy(file = FileDto("rapport.pdf", 1_234_567, "application/pdf")))
        val toggling = SharedTabActions({ events += "open" }, { id -> selection = selection?.let { if (id in it) it - id else it + id } }, {}, {})
        compose.setContent { BijeTheme { SharedTabContent(SharedTab.FILES, list, emptySet(), selection, { "Tom" }, emptySet(), toggling) } }
        compose.onNodeWithTag("shared.file.f1").assertIsOff().performClick()
        compose.onNodeWithTag("shared.file.f1").assertIsOn()
        assertEquals(setOf("f1"), selection)
        assertEquals(emptyList<String>(), events)
    }

    @Test
    fun aFileRowShowsItsNameDetailsAndMark() {
        val pdf = message("f1", "file", "media1").copy(file = FileDto("rapport.pdf", 1_234_567, "application/pdf"))
        show(SharedTab.FILES, ended(pdf), saved = setOf("media1"))
        compose.onNodeWithText("rapport.pdf", useUnmergedTree = true).assertExists()
        compose.onNodeWithText("PDF · 1,2 Mo", useUnmergedTree = true).assertExists()
        compose.onNodeWithContentDescription("Déjà enregistré", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("shared.file.f1").performClick()
        assertEquals(listOf("open:f1"), events)
    }

    @Test
    fun aLinkRowShowsTheCardsTitleAndAddress() {
        val link = message("l1", "text").copy(body = "regarde exemple.fr", linkPreview = LinkPreviewDto("https://exemple.fr/a", title = "Un article"))
        show(SharedTab.LINKS, ended(link, message("l2", "text").copy(body = "et www.autre.fr")))
        compose.onNodeWithText("Un article", useUnmergedTree = true).assertExists()
        compose.onNodeWithText("https://exemple.fr/a", useUnmergedTree = true).assertExists()
        compose.onNodeWithText("autre.fr", useUnmergedTree = true).assertExists()
        compose.onNodeWithText("https://www.autre.fr", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("shared.link.l2").performClick()
        assertEquals(listOf("open:l2"), events)
    }
}

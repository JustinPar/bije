package com.riento.bije.ui.conversation

import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.UriHandler
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.LinkPreviewDto
import com.riento.bije.kit.presentation.BubblePosition
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.MessageRow
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

@RunWith(RobolectricTestRunner::class)
class LinkPreviewCardTest {
    @get:Rule val compose = createComposeRule()

    private var preview = LinkPreviewDto(
        url = "https://www.exemple.fr/article", siteName = "Exemple", title = "Titre de la page",
        description = "Début de la description.", imageMediaId = "img", imageWidth = 1200, imageHeight = 630,
    )
    private val opened = mutableListOf<String>()

    private fun show(deleted: Boolean = false) {
        val message = MessageRecord(
            "m1", "g", 1, "tom", "text", if (deleted) "" else "Regarde https://www.exemple.fr/article", null, null, null,
            Instant.now(), null, if (deleted) Instant.now() else null, DeliveryStatus.SENT, 1, linkPreview = preview,
        )
        val row = MessageRow(message, UserRecord("tom", "Tom", null, "human"), false, null, emptyList(), null, null)
        val handler = object : UriHandler { override fun openUri(uri: String) { opened += uri } }
        compose.setContent {
            BijeTheme {
                CompositionLocalProvider(LocalUriHandler provides handler) {
                    MessageBubble(row, BubblePosition(true, true, null), isGroup = true, me = "me", mentionNames = emptyList(), showOthersStyles = true, actions = BubbleActions())
                }
            }
        }
    }

    @Test
    fun cardShowsSiteAndTitleAndOpensTheLink() {
        show()
        compose.onNodeWithContentDescription("Lien : Titre de la page, Exemple").assertIsDisplayed()
        compose.onNodeWithTag("linkPreview").performClick()
        assertEquals(listOf("https://www.exemple.fr/article"), opened)
    }

    @Test
    fun nonWebLinkHasNoCard() {
        preview = preview.copy(url = "javascript:alert(1)")
        show()
        compose.onNodeWithTag("linkPreview").assertDoesNotExist()
    }

    @Test
    fun deletedMessageHasNoCard() {
        show(deleted = true)
        compose.onNodeWithTag("linkPreview").assertDoesNotExist()
    }
}

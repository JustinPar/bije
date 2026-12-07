package com.riento.bije.ui.conversation

import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.GifPage
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** The GIF picker (#13): the KLIPY field and logo, the trends, the errors, the GIF touched. */
@RunWith(RobolectricTestRunner::class)
class GifPickerTest {
    @get:Rule val compose = createComposeRule()

    @Test
    fun namesKlipyShowsTheErrorsAndHandsTheGifTouched() {
        val picked = mutableListOf<String>()
        compose.setContent {
            BijeTheme {
                GifPickerContent(
                    load = { q, _ ->
                        when (q) {
                            "panne" -> error("503")
                            "rien" -> GifPage(emptyList(), false)
                            else -> GifPage(listOf(GifItem("g1", "Bravo", 1, 1), GifItem("g2", "", 1, 1)), false)
                        }
                    },
                    onPick = { picked += it.id }, onClose = {},
                )
            }
        }
        compose.onNodeWithText("Rechercher sur KLIPY").assertExists()
        compose.onNodeWithContentDescription("Propulsé par KLIPY").assertExists()
        compose.waitUntil(5_000) { compose.onAllNodes(hasContentDescription("Bravo")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithContentDescription("GIF").assertExists()
        compose.onNodeWithContentDescription("Bravo").performClick()
        assertEquals(listOf("g1"), picked)

        compose.onNodeWithTag("gif.search").performTextInput("rien")
        compose.waitUntil(5_000) { compose.onAllNodes(hasText("Aucun GIF trouvé")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("gif.search").performTextClearance()
        compose.onNodeWithTag("gif.search").performTextInput("panne")
        compose.waitUntil(5_000) {
            compose.onAllNodes(hasText("Recherche de GIF indisponible pour le moment")).fetchSemanticsNodes().isNotEmpty()
        }
    }
}

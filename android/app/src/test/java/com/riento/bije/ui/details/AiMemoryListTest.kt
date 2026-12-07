package com.riento.bije.ui.details

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import com.riento.bije.kit.model.AiMemoryBackfill
import com.riento.bije.kit.model.AiMemoryItem
import com.riento.bije.kit.model.AiMemoryPerson
import com.riento.bije.kit.model.AiMemoryResponse
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Duration
import java.time.Instant

@RunWith(RobolectricTestRunner::class)
class AiMemoryListTest {
    @get:Rule val compose = createComposeRule()
    private val now = Instant.parse("2026-10-15T12:00:00Z")

    private fun item(id: String, text: String, daysAgo: Long) = AiMemoryItem(id, text, now.minus(Duration.ofDays(daysAgo)))

    @Test
    fun sectionsPeopleAndBackfill() {
        val memory = AiMemoryResponse(
            enabled = true,
            backfill = AiMemoryBackfill(1200, 2000),
            people = listOf(AiMemoryPerson("tom", listOf(item("1", "Tom est végétarien", 2)))),
            topics = listOf(item("2", "Week-end à Lyon", 0)),
        )
        compose.setContent { BijeTheme { AiMemoryList(memory, mapOf("tom" to "Tom"), now) } }
        compose.onNodeWithTag("aiMemory.backfill").assertTextEquals("L'IA lit l'historique… 1 200 / 2 000")
        compose.onNodeWithText("Les gens").assertIsDisplayed()
        compose.onNodeWithText("Tom").assertIsDisplayed()
        compose.onNodeWithText("Tom est végétarien").assertIsDisplayed()
        compose.onNodeWithText("il y a 2 jours").assertIsDisplayed()
        compose.onNodeWithText("Sujets en cours").assertIsDisplayed()
        compose.onNodeWithText("Ambiance du groupe").assertDoesNotExist()
    }

    @Test
    fun anEmptyMemorySaysSo() {
        compose.setContent { BijeTheme { AiMemoryList(AiMemoryResponse(enabled = true), emptyMap(), now) } }
        compose.onNodeWithText("L'IA n'a encore rien retenu.").assertIsDisplayed()
        compose.onNodeWithText("Pour lui faire oublier quelque chose, écris « @ia oublie… »").assertIsDisplayed()
    }

    @Test
    fun aSwitchedOffMemorySaysSo() {
        compose.setContent { BijeTheme { AiMemoryList(AiMemoryResponse(enabled = false), emptyMap(), now) } }
        compose.onNodeWithText("La mémoire de l'IA est désactivée.").assertIsDisplayed()
        compose.onNodeWithText("L'IA n'a encore rien retenu.").assertDoesNotExist()
        compose.onNodeWithText("Pour lui faire oublier quelque chose, écris « @ia oublie… »").assertDoesNotExist()
    }
}

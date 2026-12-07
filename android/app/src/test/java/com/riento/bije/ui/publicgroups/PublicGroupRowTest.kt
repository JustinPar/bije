package com.riento.bije.ui.publicgroups

import androidx.compose.foundation.layout.Column
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import com.riento.bije.kit.model.PublicConversationDto
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Duration
import java.time.Instant

/** A row of « Groupes publics » (2026-10-20): the « Nouveau » tag, the last message and the activity. */
@RunWith(RobolectricTestRunner::class)
class PublicGroupRowTest {
    @get:Rule val compose = createComposeRule()

    // A day apart at noon UTC: « hier » in every time zone the tests may run in.
    private val now = Instant.parse("2026-10-20T12:00:00Z")

    private fun show(vararg rows: Pair<PublicConversationDto, Boolean>) = compose.setContent {
        BijeTheme {
            Column {
                rows.forEach { (group, isNew) -> PublicGroupRow(group, isNew, joining = false, enabled = true, onJoin = {}, onOpen = {}, now = now) }
            }
        }
    }

    @Test
    fun aNewLivelyGroupShowsItsTagLastMessageAndActivity() {
        val voisins = PublicConversationDto(
            "v", "Voisins", description = "Entraide et apéros de l'immeuble", memberCount = 12,
            lastMessageAt = now.minus(Duration.ofDays(1)), messagesPerMonth = 30, activity = listOf(0, 3, 1, 0, 5, 2, 8, 4),
        )
        show(voisins to true)
        compose.onNodeWithTag("publicGroups.new.v").assertIsDisplayed()
        compose.onNodeWithText("Nouveau").assertIsDisplayed()
        compose.onNodeWithText("12 membres · dernier message hier").assertIsDisplayed()
        compose.onNodeWithTag("publicGroups.activity.v").assertIsDisplayed()
        compose.onNodeWithText("≈ 30 messages par mois").assertIsDisplayed()
        compose.onNodeWithTag("publicGroups.join.v").assertIsDisplayed()
    }

    /** Without any message: no bars, the text alone; a group seen before has no tag. */
    @Test
    fun aSilentGroupSaysSoWithoutBars() {
        val calme = PublicConversationDto(
            "c", "Calme", memberCount = 1, isMember = true, messagesPerMonth = 0, activity = List(8) { 0 },
        )
        show(calme to false)
        compose.onNodeWithText("Nouveau").assertDoesNotExist()
        compose.onNodeWithText("1 membre").assertIsDisplayed()
        compose.onNodeWithText("Aucun message pour l'instant").assertIsDisplayed()
        compose.onNodeWithTag("publicGroups.activity.c").assertDoesNotExist()
        compose.onNodeWithTag("publicGroups.open.c").assertIsDisplayed()
    }

    /** A server older than the activity: the row as before. */
    @Test
    fun anOlderServerShowsNoActivity() {
        show(PublicConversationDto("o", "Ancien", memberCount = 4) to false)
        compose.onNodeWithText("4 membres").assertIsDisplayed()
        compose.onNodeWithTag("publicGroups.activity.o").assertDoesNotExist()
        compose.onNodeWithText("message", substring = true).assertDoesNotExist()
    }
}

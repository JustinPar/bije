package com.riento.bije.ui.conversation

import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.BijouCardDto
import com.riento.bije.kit.model.BijouCounts
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.model.BijouSuggestionDto
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** The Bijou card of a conversation (visible, reduced, cancelled), the suggestion bar and the composer's « Bijou ». */
@RunWith(RobolectricTestRunner::class)
class BijouCardTest {
    @get:Rule val compose = createComposeRule()

    private val now = Instant.parse("2026-10-20T10:00:00Z")
    private val users = listOf("justin" to "Justin", "gabou" to "Gabou", "rom1" to "Rom1")
        .associate { (id, name) -> id to UserRecord(id, name, null, "human") }
    private val card = BijouCardDto(
        id = "b1", title = "Les 30 ans de Rob", startsAt = Instant.parse("2026-10-24T19:00:00Z"), location = "Le Perchoir",
        visibility = "private", counts = BijouCounts(8, 3, 5), goingPreview = listOf("justin", "gabou"), header = "created",
        visible = true, myStatus = null,
    )
    private val calls = mutableListOf<String>()
    private val actions = BijouCardActions(
        open = { calls += "open:$it" },
        respond = { c, status -> calls += "respond:${c.id}:$status"; null },
        user = users::get,
        hiddenTap = { calls += "hidden" },
        now = { now },
    )

    private fun show(card: BijouCardDto, mine: Boolean = false) =
        compose.setContent { BijeTheme { BijouCard(card, "Tony", mine, actions) } }

    @Test
    fun aVisibleCardAnswersAndOpens() {
        show(card)
        compose.onNodeWithText("💎 Tony a créé un Bijou").assertIsDisplayed()
        compose.onNodeWithText("Justin, Gabou et 6 autres participent").assertIsDisplayed()
        compose.onNodeWithText("Ouvrir").assertDoesNotExist()
        compose.onNodeWithText("Les 30 ans de Rob").performClick()
        compose.onNodeWithText("Participer").performClick()
        compose.waitUntil { calls.size == 2 }
        assertEquals(listOf("open:b1", "respond:b1:going"), calls)
    }

    /** Beyond three people, two names and « n autres », from a preview of three. */
    @Test
    fun aLongListNamesTwo() {
        show(card.copy(goingPreview = listOf("justin", "gabou", "rom1")))
        compose.onNodeWithText("Justin, Gabou et 6 autres participent").assertIsDisplayed()
    }

    @Test
    fun myAnswerShowsOnMyOwnCard() {
        show(card.copy(header = "shared", myStatus = BijouStatus.GOING), mine = true)
        compose.onNodeWithText("💎 Tu as partagé un Bijou").assertIsDisplayed()
        compose.onNodeWithText("✓ Je participe ▾").assertIsDisplayed()
    }

    @Test
    fun aReducedCardSaysItIsOnInvitation() {
        show(card.copy(visible = false, location = null, counts = null, goingPreview = emptyList()))
        compose.onNodeWithText("🔒 Sur invitation").assertIsDisplayed().performClick()
        compose.onNodeWithText("Participer").assertDoesNotExist()
        compose.onNodeWithText("Ouvrir").assertDoesNotExist()
        assertEquals(listOf("hidden"), calls)
    }

    @Test
    fun aCancelledCardOnlyOpens() {
        show(card.copy(cancelled = true))
        compose.onNodeWithText("Annulé").assertIsDisplayed()
        compose.onNodeWithText("Participer").assertDoesNotExist()
        compose.onNodeWithText("Ouvrir").assertDoesNotExist()
        compose.onNodeWithText("Les 30 ans de Rob").performClick()
        assertEquals(listOf("open:b1"), calls)
    }

    @Test
    fun aPastCardOnlyOpens() {
        show(card.copy(startsAt = now.minusSeconds(7 * 3600), endsAt = null))
        compose.onNodeWithText("Participer").assertDoesNotExist()
        compose.onNodeWithText("Ouvrir").assertDoesNotExist()
        compose.onNodeWithText("Les 30 ans de Rob").performClick()
        assertEquals(listOf("open:b1"), calls)
    }

    @Test
    fun theSuggestionBarNamesWhoIsKeen() {
        val suggestion = BijouSuggestionDto("s1", "g", "m1", "Bière demain soir", yesUserIds = listOf("justin", "gabou", "rom1"), createdAt = now)
        var created = 0
        var dismissed = 0
        compose.setContent {
            BijeTheme { BijouSuggestionBar(suggestion, { users[it]?.displayName ?: "?" }, onCreate = { created++ }, onDismiss = { dismissed++ }) }
        }
        compose.onNodeWithText("💎 Créer un Bijou ?").assertIsDisplayed()
        compose.onNodeWithText("Bière demain soir · Justin, Gabou et Rom1 sont chauds").assertIsDisplayed()
        compose.onNodeWithText("Créer").performClick()
        compose.onNodeWithTag("bijouSuggestion.dismiss").performClick()
        assertEquals(1 to 1, created to dismissed)
    }

    @Test
    fun theComposerMenuOffersABijou() {
        var bijou = 0
        compose.setContent {
            BijeTheme {
                Composer(
                    TextFieldState(), isEditing = false, enabled = true, focusRequest = 0, onTyping = {}, onSend = {}, onPickPhoto = {},
                    onTakePhoto = null, onPasteImage = {}, onCreateBijou = { bijou++ },
                )
            }
        }
        compose.onNodeWithTag("composer.photo").performClick()
        compose.onNodeWithTag("composer.attach.bijou").assertIsDisplayed().performClick()
        assertEquals(1, bijou)
    }
}

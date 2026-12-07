package com.riento.bije.ui.bijoux

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.performTextInput
import com.riento.bije.kit.model.BijouSuggestionDto
import com.riento.bije.kit.presentation.InviteGroups
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** The Bijou form: errors after the first « Créer », and its guests from the conversation or a suggestion. */
@RunWith(RobolectricTestRunner::class)
class BijouComposerTest {
    @get:Rule val compose = createComposeRule()

    private val now = Instant.parse("2026-10-20T10:00:00Z")
    private val people = listOf("justin" to "Justin", "gabou" to "Gabou", "zoe" to "Zoé").map { (id, name) -> UserRecord(id, name, null, "human") }
    private var submits = 0

    private val calls = mutableListOf<String>()

    private fun show(state: BijouFormState, groups: List<InviteGroups.Group> = emptyList()) = compose.setContent {
        BijeTheme {
            BijouFormScreen(
                state, people, "Famille", sending = false, now = now, groups = groups, onPickBanner = {}, onSubmit = { submits++ }, onDismiss = {},
                onManageOrganizers = if (state.editing != null) ({ calls += "organizers" }) else null,
                onCancelBijou = if (state.editing != null) ({ calls += "cancel" }) else null,
            )
        }
    }

    @Test
    fun anEmptyNameIsBlamedAfterTheFirstCreate() {
        val state = BijouFormState(BijouComposerMode.Create(origin = "g"), now)
        show(state)
        compose.onNodeWithText("Donne un nom au Bijou.").assertDoesNotExist()
        compose.onNodeWithTag("bijouForm.submit").performClick()
        compose.onNodeWithText("Donne un nom au Bijou.").assertIsDisplayed()
        assertEquals(0, submits)
        compose.onNodeWithTag("bijouForm.title").performTextInput("Bière")
        compose.onNodeWithTag("bijouForm.submit").performClick()
        assertEquals(1, submits)
    }

    @Test
    fun inviteAllIsOnByDefault() {
        show(BijouFormState(BijouComposerMode.Create(origin = "g"), now))
        compose.onNodeWithTag("bijouForm.cancel").assertDoesNotExist()
        compose.onNodeWithTag("bijouForm").performScrollToNode(hasTestTag("bijouForm.inviteAll"))
        compose.onNodeWithText("Inviter tous les membres de Famille").assertIsDisplayed()
        compose.onNodeWithTag("bijouForm.inviteAll").assertIsOn()
    }

    @Test
    fun aSuggestionFillsTheFormAndChecksWhoIsKeen() {
        val suggestion = BijouSuggestionDto(
            "s1", "g", "m1", "Bière demain soir", startsAt = Instant.parse("2026-10-21T18:00:00Z"), location = "Le Baron",
            yesUserIds = listOf("justin", "gabou"), createdAt = now,
        )
        val state = BijouFormState(BijouComposerMode.Create("g", suggestion), now)
        show(state)
        compose.onNodeWithText("Bière demain soir").assertIsDisplayed()
        compose.onNodeWithText("Le Baron").assertIsDisplayed()
        assertEquals(Instant.parse("2026-10-21T18:00:00Z"), state.start)
        compose.onNodeWithTag("bijouForm").performScrollToNode(hasTestTag("bijouForm.guest.Gabou"))
        compose.onNodeWithTag("bijouForm.inviteAll").assertIsOff()
        compose.onNodeWithTag("bijouForm.guest.Justin").assertIsSelected()
        compose.onNodeWithTag("bijouForm.guest.Gabou").assertIsSelected()
    }

    /** #248: a group checks all its members, who show checked among the people; a second tap unchecks them. */
    @Test
    fun aGroupInvitesAllItsMembers() {
        val foot = ConversationListItem("foot", true, "Foot", null, 0, false, null, now)
        val state = BijouFormState(BijouComposerMode.Create(), now)
        show(state, listOf(InviteGroups.Group(foot, listOf("justin", "zoe"))))
        compose.onNodeWithTag("bijouForm").performScrollToNode(hasTestTag("bijouForm.group.Foot"))
        compose.onNodeWithText("2 membres").assertIsDisplayed()
        compose.onNodeWithTag("bijouForm.group.Foot").assertIsNotSelected().performClick()
        assertEquals(setOf("justin", "zoe"), state.invited)
        compose.onNodeWithTag("bijouForm.group.Foot").assertIsSelected()
        compose.onNodeWithTag("bijouForm").performScrollToNode(hasTestTag("bijouForm.guest.Zoé"))
        compose.onNodeWithTag("bijouForm.guest.Zoé").assertIsSelected()
        compose.onNodeWithTag("bijouForm.guest.Gabou").assertIsNotSelected()
        compose.onNodeWithTag("bijouForm").performScrollToNode(hasTestTag("bijouForm.group.Foot"))
        compose.onNodeWithTag("bijouForm.group.Foot").performClick()
        assertEquals(emptySet<String>(), state.invited)
    }

    @Test
    fun anEditHasNoGuests() {
        val bijou = com.riento.bije.kit.model.BijouDto(
            id = "b1", conversationId = "c", ownerId = "me", title = "Bière", startsAt = now.minusSeconds(3600),
            createdAt = now, updatedAt = now,
        )
        val state = BijouFormState(BijouComposerMode.Edit(bijou), now)
        show(state)
        compose.onNodeWithText("Modifier le Bijou").assertIsDisplayed()
        compose.onNodeWithText("Invités").assertDoesNotExist()
        compose.onNodeWithTag("bijouForm").performScrollToNode(hasTestTag("bijouForm.cancel"))
        compose.onNodeWithTag("bijouForm.organizers").performClick()
        compose.onNodeWithTag("bijouForm.cancel").performClick()
        compose.onNodeWithText("Annuler le Bijou ?").assertIsDisplayed()
        compose.onNodeWithTag("bijouForm.cancel.confirm").performClick()
        assertEquals(listOf("organizers", "cancel"), calls)
        compose.onNodeWithTag("bijouForm").performScrollToNode(hasTestTag("bijouForm.title"))
        compose.onNodeWithTag("bijouForm.submit").performClick()
        // A start already passed is kept as it was.
        assertEquals(1, submits)
    }
}

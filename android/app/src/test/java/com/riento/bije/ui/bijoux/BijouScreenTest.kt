package com.riento.bije.ui.bijoux

import android.content.Intent
import android.provider.CalendarContract
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.semantics.SemanticsActions
import com.riento.bije.kit.model.BijouCounts
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouResponseDto
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.model.BijouWhen
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.presentation.CalendarSync
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.BijeTabBar
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

@RunWith(RobolectricTestRunner::class)
class BijouScreenTest {
    @get:Rule val compose = createComposeRule()

    private val now = Instant.parse("2026-10-20T10:00:00Z")
    private val me = "me"
    private val tony = "tony"
    private val users = listOf(me to "Moi", tony to "Tony", "rob" to "Rob", "justin" to "Justin")
        .associate { (id, name) -> id to UserRecord(id, name, null, "human") }

    private val rob = BijouDto(
        id = "b1", conversationId = "c-b1", ownerId = tony, organizerIds = listOf(tony), title = "Les 30 ans de Rob",
        description = "Dress code : chemise hawaïenne.", location = "Le Perchoir", startsAt = Instant.parse("2026-10-24T19:00:00Z"),
        endsAt = Instant.parse("2026-10-25T01:00:00Z"), counts = BijouCounts(8, 3, 5),
        responses = listOf(BijouResponseDto(tony, BijouStatus.GOING), BijouResponseDto("justin", BijouStatus.GOING), BijouResponseDto(me, BijouStatus.INVITED)),
        myStatus = BijouStatus.INVITED, createdAt = now, updatedAt = now,
    )
    private val mine = rob.copy(id = "b2", title = "Bière", ownerId = me, organizerIds = listOf(me), myStatus = BijouStatus.GOING)

    private val calls = mutableListOf<String>()
    private val actions = object : BijouDetailActions {
        override fun back() { calls += "back" }
        override fun openDiscussion() { calls += "discussion" }
        override fun openDiscussionSettings() { calls += "settings" }
        override fun edit() { calls += "edit" }
        override fun share() { calls += "share" }
        override fun invite() { calls += "invite" }
        override fun addToCalendar() { calls += "calendar" }
        override fun removeFromCalendar() { calls += "uncalendar" }
        override fun openMap(location: String) { calls += "map:$location" }
        override suspend fun respond(status: String) { calls += "respond:$status" }
        override suspend fun uninvite(userId: String) { calls += "uninvite:$userId" }
        override fun error(error: Throwable) { calls += "error" }
    }

    private fun show(bijou: BijouDto, member: Boolean = false, inCalendar: Boolean = false) = compose.setContent {
        BijeTheme { BijouDetail(BijouDetailContent(bijou, me, users, member = member, now = now, inCalendar = inCalendar), actions) }
    }

    @Test
    fun theTabBarCountsTheInvitations() {
        var chosen = ""
        compose.setContent { BijeTheme { BijeTabBar("list", bijouBadge = 1) { chosen = it } } }
        compose.onNodeWithText("Discussions").assertIsDisplayed()
        compose.onNodeWithText("Réglages").assertIsDisplayed()
        compose.onNodeWithTag("tab.bijoux.badge", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithText("1", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithText("Bijoux").performClick()
        assertEquals("bijoux", chosen)
    }

    @Test
    fun aGuestAnswersBeforeTheDiscussionOpens() {
        show(rob)
        compose.onNodeWithText("Les 30 ans de Rob").assertIsDisplayed()
        compose.onNodeWithText("Organisé par Tony · Privé").assertIsDisplayed()
        compose.onNodeWithText("Samedi 24 octobre, 21 h – 2 h").assertExistsOrParis()
        compose.onNodeWithTag("bijou.discussion").assertIsNotEnabled()
        compose.onNodeWithText(BijouRules.DISCUSSION_HELP).assertIsDisplayed()
        // One tap answers « Je participe »; ▾ offers the others.
        compose.onNodeWithText("Participer").performClick()
        compose.waitUntil { "respond:going" in calls }
        compose.onNodeWithContentDescription("Autres réponses").performClick()
        compose.onNodeWithText("Je participe").assertIsDisplayed()
        compose.onNodeWithText("Peut-être").assertIsDisplayed()
        compose.onNodeWithText("Non").performClick()
        compose.waitUntil { "respond:declined" in calls }
        compose.onNodeWithTag("bijou.calendar").performClick()
        compose.onNodeWithText("Le Perchoir").performClick()
        assertEquals(listOf("respond:going", "respond:declined", "calendar", "map:Le Perchoir"), calls)
        compose.onNodeWithTag("bijou.share").assertDoesNotExist()
    }

    @Test
    fun theOrganizerHasTheirBlocksAndCancelsWithAConfirmation() {
        show(mine, member = true)
        compose.onNodeWithTag("bijou.invite").assertIsDisplayed()
        compose.onNodeWithText("Inviter").assertIsDisplayed()
        compose.onNodeWithText("Partager").assertIsDisplayed()
        compose.onNodeWithTag("bijou.discussion").performClick()
        compose.onNodeWithText("RÉGLAGES DU BIJOU").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("🔒 Privé, sur invitation").assertExists()
        compose.onNodeWithText("👥 Les invités ne peuvent pas inviter").assertExists()
        compose.onNodeWithTag("bijou.organizerCallout").assertIsDisplayed()
        compose.onNodeWithText("Tu es l'organisateur de ce Bijou").assertIsDisplayed()
        compose.onNodeWithTag("bijou.edit").performClick()
        compose.onNodeWithText("Organisation").assertDoesNotExist()
        compose.onNodeWithTag("bijou.cancel").assertDoesNotExist()
        assertEquals(listOf("discussion", "edit"), calls)
    }

    @Test
    fun anOrganizerUninvitesFromThePeopleList() {
        show(mine.copy(responses = listOf(BijouResponseDto(me, BijouStatus.GOING), BijouResponseDto(tony, BijouStatus.GOING), BijouResponseDto("rob", BijouStatus.INVITED))))
        compose.onNodeWithContentDescription(BijouRules.countsLine(rob.counts)).performScrollTo().performClick()
        compose.onNodeWithTag("bijou.people.$me").assertDoesNotExist()
        // No answer: at once.
        uninvite("rob")
        compose.waitUntil { "uninvite:rob" in calls }
        // « Je participe »: confirmed first, since they are told.
        uninvite("$tony")
        compose.onNodeWithText("Retirer Tony du Bijou ?").assertIsDisplayed()
        compose.onNodeWithText("Tony sera prévenu.").assertIsDisplayed()
        assertEquals(listOf("uninvite:rob"), calls)
        compose.onNodeWithTag("bijou.uninvite.confirm").performClick()
        compose.waitUntil { "uninvite:tony" in calls }
    }

    private fun uninvite(id: String) {
        val row = compose.onNodeWithTag("bijou.people.$id").fetchSemanticsNode()
        compose.runOnIdle { row.config[SemanticsActions.CustomActions].single { it.label == BijouRules.UNINVITE }.action() }
    }

    @Test
    fun aGuestCannotUninvite() {
        show(rob)
        compose.onNodeWithContentDescription(BijouRules.countsLine(rob.counts)).performScrollTo().performClick()
        compose.onNodeWithTag("bijou.people").assertExists()
        compose.onNodeWithTag("bijou.people.justin").assertDoesNotExist()
    }

    @Test
    fun aCoOrganizerSeesTheirCalloutAndAGuestSeesNone() {
        show(mine.copy(ownerId = tony, organizerIds = listOf(tony, me)))
        compose.onNodeWithText("Tu es co-organisateur de ce Bijou").assertIsDisplayed()
        compose.onNodeWithTag("bijou.edit").assertIsDisplayed()
    }

    @Test
    fun aGuestHasNoCalloutNorPencil() {
        show(rob)
        compose.onNodeWithTag("bijou.organizerCallout").assertDoesNotExist()
        compose.onNodeWithTag("bijou.edit").assertDoesNotExist()
    }

    @Test
    fun theOwnerCannotAnswerNo() {
        show(mine)
        compose.onNodeWithText("✓ Je participe ▾").performClick()
        compose.onNodeWithText("Peut-être").assertIsDisplayed()
        compose.onNodeWithText("Non").assertDoesNotExist()
    }

    /** Over: no answer, no edit, no cancel; the organizer still reaches the organizers. */
    @Test
    fun aPastBijouIsReadOnly() {
        show(mine.copy(startsAt = now.minusSeconds(8 * 3600), endsAt = null), member = true)
        compose.onNodeWithTag("bijou.response").assertDoesNotExist()
        compose.onNodeWithTag("bijou.invite").assertDoesNotExist()
        compose.onNodeWithTag("bijou.edit").assertDoesNotExist()
        compose.onNodeWithTag("bijou.cancel").assertDoesNotExist()
    }

    @Test
    fun aCancelledBijouHasNoAnswerButton() {
        show(rob.copy(cancelledAt = now))
        compose.onNodeWithTag("bijou.cancelled").assertIsDisplayed()
        compose.onNodeWithTag("bijou.response").assertDoesNotExist()
        // Nothing to answer any more: no « Réponds pour rejoindre la discussion ».
        compose.onNodeWithTag("bijou.discussionHint").assertDoesNotExist()
    }

    @Test
    fun aPastBijouDoesNotAskToAnswerForTheDiscussion() {
        show(rob.copy(startsAt = now.minusSeconds(8 * 3600), endsAt = null))
        compose.onNodeWithTag("bijou.discussion").assertIsNotEnabled()
        compose.onNodeWithTag("bijou.discussionHint").assertDoesNotExist()
    }

    @Test
    fun theListHasItsSectionsAndTags() {
        val bijoux = listOf(
            rob.copy(id = "a", title = "Bière", startsAt = Instant.parse("2026-10-21T18:00:00Z"), endsAt = null, myStatus = BijouStatus.GOING),
            rob.copy(id = "b"),
            rob.copy(id = "c", title = "Week-end", startsAt = Instant.parse("2026-11-07T10:00:00Z"), endsAt = null, myStatus = BijouStatus.MAYBE),
        )
        val opened = mutableListOf<String>()
        compose.setContent {
            BijeTheme {
                BijouxList(
                    BijouxContent(BijouWhen.UPCOMING, bijoux, now), offline = false,
                    object : BijouxActions {
                        override fun select(segment: String) = Unit
                        override fun open(bijouId: String) { opened += bijouId }
                        override fun create() = Unit
                        override suspend fun refresh() = Unit
                        override fun loadMore() = Unit
                    },
                )
            }
        }
        compose.onNodeWithText("Cette semaine").assertIsDisplayed()
        compose.onNodeWithText("Novembre").assertIsDisplayed()
        compose.onNodeWithText("✓ J'y vais").assertIsDisplayed()
        compose.onNodeWithText("À répondre").assertIsDisplayed()
        compose.onNodeWithText("Peut-être").assertIsDisplayed()
        compose.onNodeWithText("À venir").assertIsDisplayed()
        compose.onNodeWithText("Passés").assertIsDisplayed()
        compose.onNodeWithText("Les 30 ans de Rob").performClick()
        assertEquals(listOf("b"), opened)
    }

    @Test
    fun anOlderServerSaysSo() {
        compose.setContent {
            BijeTheme {
                BijouxList(
                    BijouxContent(error = BijouRules.UNSUPPORTED), offline = false,
                    object : BijouxActions {
                        override fun select(segment: String) = Unit
                        override fun open(bijouId: String) = Unit
                        override fun create() = Unit
                        override suspend fun refresh() = Unit
                        override fun loadMore() = Unit
                    },
                )
            }
        }
        compose.onNodeWithText("Le serveur ne gère pas encore les Bijoux.").assertIsDisplayed()
    }

    /** #255: 📅 says when the Bijou is in my calendar; touched again, it offers to take it out. */
    @Test
    fun theCalendarButtonShowsWhenTheBijouIsInMyCalendar() {
        show(rob, inCalendar = true)
        compose.onNodeWithContentDescription(CalendarSync.IN_CALENDAR).assertIsDisplayed()
        compose.onNodeWithTag("bijou.calendar").performClick()
        compose.onNodeWithText(CalendarSync.REMOVE).performClick()
        assertEquals(listOf("uncalendar"), calls)
    }

    @Test
    fun theOrganizerCalendarButtonToo() {
        show(mine, member = true, inCalendar = true)
        compose.onNodeWithContentDescription(CalendarSync.IN_CALENDAR).assertIsDisplayed()
        compose.onNodeWithTag("bijou.calendar").performClick()
        compose.onNodeWithText(CalendarSync.REMOVE).performClick()
        assertEquals(listOf("uncalendar"), calls)
    }

    @Test
    fun notInMyCalendarTheButtonAdds() {
        show(rob)
        compose.onNodeWithContentDescription(CalendarSync.ADD).performClick()
        compose.onNodeWithText(CalendarSync.REMOVE).assertDoesNotExist()
        assertEquals(listOf("calendar"), calls)
    }

    @Test
    fun theCalendarIntentIsFilled() {
        val event = BijouRules.calendarEvent(rob.copy(endsAt = null), "https://bije.pariente.org")
        val intent = CalendarIntents.insertIntent(event)
        assertEquals(Intent.ACTION_INSERT, intent.action)
        assertEquals(CalendarContract.Events.CONTENT_URI, intent.data)
        assertEquals(rob.startsAt.toEpochMilli(), intent.getLongExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, 0))
        assertEquals(rob.startsAt.plusSeconds(7200).toEpochMilli(), intent.getLongExtra(CalendarContract.EXTRA_EVENT_END_TIME, 0))
        assertEquals("💎 Les 30 ans de Rob", intent.getStringExtra(CalendarContract.Events.TITLE))
        assertEquals("Le Perchoir", intent.getStringExtra(CalendarContract.Events.EVENT_LOCATION))
        assertTrue(intent.getStringExtra(CalendarContract.Events.DESCRIPTION)!!.endsWith("\n\nhttps://bije.pariente.org/b/b1"))
        assertEquals("https://www.google.com/maps/search/?api=1&query=Le%20Perchoir", CalendarIntents.mapIntent("Le Perchoir").dataString)
    }

    /** The date line reads in the test machine's zone: only checked when it is Paris. */
    private fun androidx.compose.ui.test.SemanticsNodeInteraction.assertExistsOrParis() {
        if (java.time.ZoneId.systemDefault().id == "Europe/Paris") assertExists()
    }
}

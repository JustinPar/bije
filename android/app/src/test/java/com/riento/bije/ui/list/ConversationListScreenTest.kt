package com.riento.bije.ui.list

import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertContentDescriptionContains
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.test.performTextInput
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.presentation.AskAi
import com.riento.bije.kit.presentation.ConversationKind
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.presentation.ServerFeature
import com.riento.bije.kit.session.AskAiController
import com.riento.bije.kit.session.FeatureUnavailable
import com.riento.bije.kit.session.MessageSearcher
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessagePreview
import com.riento.bije.ui.theme.BijeTheme
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

@RunWith(RobolectricTestRunner::class)
class ConversationListScreenTest {
    @get:Rule val compose = createComposeRule()

    private val now = Instant.now()
    private val items = listOf(
        ConversationListItem("g", true, "Famille", null, 120, false, MessagePreview("OK", false, "Gérard", now, DeliveryStatus.SENT), now),
        ConversationListItem("d", false, "Léa", null, 0, true, MessagePreview("Salut", true, null, now.minusSeconds(60), DeliveryStatus.SENT), now.minusSeconds(60)),
    )

    private val unreadChoices = mutableListOf<Pair<String, Boolean>>()
    private val openedMessages = mutableListOf<String>()
    private var publicGroupsOpened = 0

    private val actions = object : ListActions {
        override fun open(conversationId: String) = Unit
        override fun newConversation() = Unit
        override fun publicGroups() { publicGroupsOpened++ }
        override suspend fun refresh() = Unit
        override suspend fun setMuted(conversationId: String, muted: Boolean) = Unit
        override suspend fun setUnread(conversationId: String, unread: Boolean) { unreadChoices += conversationId to unread }
        override suspend fun startDirect(userId: String) = "x"
        override fun openMessage(conversationId: String, messageId: String, seq: Long) { openedMessages += "$conversationId/$messageId/$seq" }
    }

    private fun show(content: ListContent, offline: Boolean = false, newPublicGroups: Boolean = false) =
        compose.setContent { BijeTheme { ConversationListScreen(content, offline, actions, hasNewPublicGroups = newPublicGroups) {} } }

    @Test
    fun rowsShowPreviewsAndBadges() {
        show(ListContent(items, loaded = true))
        compose.onNodeWithText("Gérard : OK").assertIsDisplayed()
        compose.onNodeWithText("Toi : Salut").assertIsDisplayed()
        compose.onNodeWithText("99+").assertIsDisplayed()
    }

    @Test
    fun searchFiltersByName() {
        show(ListContent(items, loaded = true))
        compose.onNodeWithTag("list.search").performTextInput("lea")
        compose.onNodeWithText("Léa").assertIsDisplayed()
        compose.onNodeWithText("Famille").assertDoesNotExist()
    }

    /** #15: # before a public group, a lock before a private one; a direct message is said, not drawn. */
    @Test
    fun rowsSayWhatKindOfConversationTheyAre() {
        val voisins = ConversationListItem("p", true, "Voisins", null, 0, false, null, now.minusSeconds(120), kind = ConversationKind.PublicGroup)
        show(ListContent(items + voisins, loaded = true))
        compose.onNodeWithContentDescription("groupe public, Voisins").assertIsDisplayed()
        compose.onNodeWithContentDescription("groupe privé").assertIsDisplayed()
        compose.onNodeWithContentDescription("message direct, Léa").assertIsDisplayed()
        compose.onAllNodesWithContentDescription("groupe", substring = true).assertCountEquals(2)
    }

    /** #155: no « Récents » / « Dossiers » choice any more, the list is most recent first. */
    @Test
    fun theListHasNoFolderMode() {
        show(ListContent(items, loaded = true))
        compose.onNodeWithTag("list.mode").assertDoesNotExist()
        compose.onNodeWithText("Dossiers").assertDoesNotExist()
        compose.onNodeWithContentDescription("Gérer les dossiers").assertDoesNotExist()
    }

    /** « Marquer comme non lu »: a dot without a number while nothing is unread; with unread messages the numbered badge. */
    @Test
    fun aMarkedConversationShowsADotOnlyWithNothingUnread() {
        show(ListContent(items.map { it.copy(markedUnread = true) }, loaded = true))
        compose.onAllNodesWithContentDescription("marquée comme non lue").assertCountEquals(1)
        compose.onNodeWithTag("row-d").assertContentDescriptionContains("marquée comme non lue")
        compose.onNodeWithText("99+").assertIsDisplayed()
    }

    @Test
    fun anUnmarkedReadConversationHasNoDot() {
        show(ListContent(items, loaded = true))
        compose.onAllNodesWithContentDescription("marquée comme non lue").assertCountEquals(0)
    }

    /** Like WhatsApp: a swipe to the right offers « Non lu » on a read conversation, « Lu » on an unread or marked one. */
    @Test
    fun swipingARowToTheRightMarksItUnreadOrRead() {
        val marked = ConversationListItem("m", true, "Voisins", null, 0, false, null, now.minusSeconds(120), markedUnread = true)
        show(ListContent(items + marked, loaded = true))
        compose.onNodeWithTag("row-d").performTouchInput { swipeRight() }
        compose.waitForIdle()
        compose.onNodeWithTag("row-g").performTouchInput { swipeRight() }
        compose.waitForIdle()
        compose.onNodeWithTag("row-m").performTouchInput { swipeRight() }
        compose.waitForIdle()
        assertEquals(listOf("d" to true, "g" to false, "m" to false), unreadChoices)
        compose.onNodeWithText("Léa").assertIsDisplayed() // the row came back, never dismissed
    }

    @Test
    fun aShortOrVerticalDragDoesNothing() {
        show(ListContent(items, loaded = true))
        compose.onNodeWithTag("row-d").performTouchInput { swipe(center, center + Offset(30f, 0f)) }
        compose.onNodeWithTag("row-d").performTouchInput { swipeUp() }
        compose.waitForIdle()
        assertEquals(emptyList<Pair<String, Boolean>>(), unreadChoices)
    }

    @Test
    fun theLongPressMenuAndTalkBackOfferTheSameAction() {
        show(ListContent(items, loaded = true))
        compose.onNodeWithTag("row-d").performTouchInput { longClick() }
        compose.onNodeWithText("Marquer comme non lu").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("row-g").performTouchInput { longClick() }
        compose.onNodeWithText("Marquer comme lu").performClick()
        compose.waitForIdle()
        val row = compose.onNodeWithTag("row-d").fetchSemanticsNode()
        compose.runOnIdle { row.config[SemanticsActions.CustomActions].single { it.label == "Marquer comme non lu" }.action() }
        compose.waitForIdle()
        assertEquals(listOf("d" to true, "g" to false, "d" to true), unreadChoices)
    }

    /** « Groupes publics » next to the pencil opens the list of public groups; no dot without a new group. */
    @Test
    fun thePublicGroupsButtonSitsNextToThePencil() {
        show(ListContent(items, loaded = true))
        compose.onNodeWithTag("list.new").assertIsDisplayed()
        compose.onNodeWithTag("list.publicGroups").assertIsDisplayed().assertContentDescriptionEquals("Groupes publics")
        compose.onNodeWithTag("list.publicGroups.dot", useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithTag("list.publicGroups").performClick()
        compose.waitForIdle()
        assertEquals(1, publicGroupsOpened)
    }

    /** A red dot without a number while a group is new to me; TalkBack says so. */
    @Test
    fun newPublicGroupsShowADotOnTheButton() {
        show(ListContent(items, loaded = true), newPublicGroups = true)
        compose.onNodeWithTag("list.publicGroups.dot", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("list.publicGroups").assertContentDescriptionEquals("Groupes publics, nouveaux groupes")
    }

    /** The list with a search of messages (#31) answered by [load], and « Demander à l'IA » answered by [ask] when set. */
    private fun showSearching(
        ask: (suspend (String) -> AskAi.Answer)? = null, load: suspend (String, String?) -> MessageSearch.Page,
    ) = compose.setContent {
        val scope = rememberCoroutineScope()
        val search = remember { MessageSearcher(scope, load = load) }
        // A fresh availability per test: a 404 elsewhere never hides the row here.
        val asker = remember { ask?.let { AskAiController(scope, ServerFeature(), it) } }
        BijeTheme { ConversationListScreen(ListContent(items, loaded = true), false, actions, messageSearch = search, askAi = asker) {} }
    }

    private val nothing: suspend (String, String?) -> MessageSearch.Page = { _, _ -> MessageSearch.Page(emptyList(), null) }

    private val portail = MessageSearch.Hit(MessageDto("s1", "g", 13, "gerard", body = "Le code du portail est 1234", createdAt = now), "Gérard", isMine = false)

    private fun waitForText(text: String) =
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(text)).fetchSemanticsNodes().isNotEmpty() }

    /** #31: « Messages » after « Personnes » and « Groupes »: the conversation, « Gérard : » and the excerpt; a tap opens the message. */
    @Test
    fun messagesFoundFormAThirdSection() {
        val queries = mutableListOf<String>()
        val found = MessageDto("m1", "g", 7, "gerard", body = "On se retrouve à la gare ?", createdAt = now)
        showSearching { q, _ -> queries += q; MessageSearch.Page(listOf(MessageSearch.Hit(found, "Gérard", isMine = false)), null) }
        compose.onNodeWithTag("list.search").performTextInput("gare")
        waitForText("Gérard : On se retrouve à la gare ?")
        compose.onNodeWithText("Messages").assertIsDisplayed()
        compose.onNodeWithText("Famille").assertIsDisplayed()
        compose.onNodeWithText("Aucun résultat pour « gare »").assertDoesNotExist()
        compose.onNodeWithTag("search.message.m1").performClick()
        compose.waitForIdle()
        assertEquals(listOf("g/m1/7"), openedMessages)
        assertEquals(listOf("gare"), queries)
    }

    /** A server older than the search: no section, and « Aucun résultat » once the people and groups found nothing. */
    @Test
    fun anOlderServerHidesTheSection() {
        showSearching { _, _ -> throw FeatureUnavailable.MessageSearch }
        compose.onNodeWithTag("list.search").performTextInput("zzz")
        waitForText("Aucun résultat pour « zzz »")
        compose.onNodeWithText("Messages").assertDoesNotExist()
    }

    @Test
    fun aFailureOffersToTryAgain() {
        var fail = true
        showSearching { _, _ -> if (fail) throw ApiError.Transport("offline") else MessageSearch.Page(emptyList(), null) }
        compose.onNodeWithTag("list.search").performTextInput("zzz")
        waitForText("Impossible de chercher dans les messages.")
        // The search of messages is not over: no « Aucun résultat » yet.
        compose.onNodeWithText("Aucun résultat pour « zzz »").assertDoesNotExist()
        fail = false
        compose.onNodeWithText("Réessayer").performClick()
        // Nothing anywhere: « Aucun résultat » alone, no empty « Messages » under it.
        waitForText("Aucun résultat pour « zzz »")
        compose.onNodeWithText("Messages").assertDoesNotExist()
        compose.onNodeWithText("Aucun message").assertDoesNotExist()
    }

    /** « Demander à l'IA » first, even when the words find nothing; touched, the card waits, then answers with its sources. */
    @Test
    fun askingTheAiTurnsTheRowIntoTheCard() {
        val asked = mutableListOf<String>()
        val gate = CompletableDeferred<Unit>()
        showSearching(ask = { q -> asked += q; gate.await(); AskAi.Answer("C'est 1234.", listOf(portail), listOf("code portail", "portail")) }, load = nothing)
        compose.onNodeWithTag("list.search").performTextInput("code du portail ?")
        waitForText("« code du portail ? »")
        compose.onNodeWithText("Demander à l'IA").assertIsDisplayed()
        waitForText("Aucun résultat pour « code du portail ? »")
        compose.onNodeWithTag("search.ask").performClick()
        waitForText("L'IA cherche dans tes messages…")
        gate.complete(Unit)
        waitForText("C'est 1234.")
        assertEquals(listOf("code du portail ?"), asked)
        compose.onNodeWithText("Sources").assertIsDisplayed()
        compose.onNodeWithText("Cherché : code portail · portail").assertIsDisplayed()
        compose.onNodeWithText("Réponse privée, d'après tes messages : l'IA peut se tromper.").assertIsDisplayed()
        // A source is a result row of the list: the conversation, « Gérard : » and the excerpt.
        compose.onNodeWithTag("search.ask.source.s1").assertIsDisplayed()
        compose.onNodeWithText("Gérard : Le code du portail est 1234").assertIsDisplayed()
        compose.onNodeWithTag("search.ask.source.s1").performClick()
        compose.waitForIdle()
        assertEquals(listOf("g/s1/13"), openedMessages)
    }

    @Test
    fun anAiErrorOffersToTryAgainAndANewQuestionBringsTheRowBack() {
        var fail = true
        showSearching(ask = { if (fail) throw ApiError.Http(503, "ai_unavailable", "down") else AskAi.Answer("C'est 1234.", emptyList(), emptyList()) }, load = nothing)
        compose.onNodeWithTag("list.search").performTextInput("code du portail")
        waitForText("« code du portail »")
        compose.onNodeWithTag("search.ask").performClick()
        waitForText("L'IA est indisponible pour le moment.")
        fail = false
        compose.onNodeWithTag("search.ask.retry").performClick()
        waitForText("C'est 1234.")
        compose.onNodeWithText("Sources").assertDoesNotExist()
        compose.onNodeWithTag("list.search").performTextInput(" ?")
        waitForText("« code du portail ? »")
        compose.onNodeWithTag("search.ask").assertIsDisplayed()
        compose.onNodeWithText("C'est 1234.").assertDoesNotExist()
    }

    /** A server older than « Demander à l'IA »: the card says so, without « Réessayer », then no row any more. */
    @Test
    fun anOlderServerHidesTheRowAfterSayingSo() {
        showSearching(ask = { throw FeatureUnavailable.AskAi }, load = nothing)
        compose.onNodeWithTag("list.search").performTextInput("code du portail")
        waitForText("« code du portail »")
        compose.onNodeWithTag("search.ask").performClick()
        waitForText("L'IA n'est pas disponible sur ce serveur.")
        compose.onNodeWithTag("search.ask.retry").assertDoesNotExist()
        compose.onNodeWithTag("list.search").performTextInput(" ?")
        compose.waitUntil(5_000) { compose.onAllNodes(hasText("L'IA n'est pas disponible sur ce serveur.")).fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithTag("search.ask").assertDoesNotExist()
    }

    /** No row on a server without the search of messages either. */
    @Test
    fun noRowWhenTheSearchOfMessagesIsMissing() {
        showSearching(ask = { AskAi.Answer("?", emptyList(), emptyList()) }) { _, _ -> throw FeatureUnavailable.MessageSearch }
        compose.onNodeWithTag("list.search").performTextInput("zzz")
        waitForText("Aucun résultat pour « zzz »")
        compose.onNodeWithTag("search.ask").assertDoesNotExist()
    }

    /** Results all in conversations this device does not hold: the next page at once, then « Aucun résultat » alone. */
    @Test
    fun resultsOnlyInUnknownConversationsFindNothing() {
        val befores = mutableListOf<String?>()
        val unknown = MessageDto("m1", "x", 3, "someone", body = "zzz", createdAt = now)
        val alsoUnknown = MessageDto("m2", "x", 2, "someone", body = "zzz", createdAt = now)
        showSearching { _, before ->
            befores += before
            if (before == null) MessageSearch.Page(listOf(MessageSearch.Hit(unknown, "Quelqu'un", isMine = false)), "p2")
            else MessageSearch.Page(listOf(MessageSearch.Hit(alsoUnknown, "Quelqu'un", isMine = false)), null)
        }
        compose.onNodeWithTag("list.search").performTextInput("zzz")
        waitForText("Aucun résultat pour « zzz »")
        compose.onNodeWithText("Messages").assertDoesNotExist()
        assertEquals(listOf(null, "p2"), befores)
    }

    /** A first page all in unknown conversations: the next one is asked without a scroll, and its row shows. */
    @Test
    fun anUnknownFirstPageLoadsTheNext() {
        val unknown = MessageDto("m1", "x", 3, "someone", body = "zzz", createdAt = now)
        val known = MessageDto("m2", "g", 2, "gerard", body = "zzz ici", createdAt = now)
        showSearching { _, before ->
            if (before == null) MessageSearch.Page(listOf(MessageSearch.Hit(unknown, "Quelqu'un", isMine = false)), "p2")
            else MessageSearch.Page(listOf(MessageSearch.Hit(known, "Gérard", isMine = false)), null)
        }
        compose.onNodeWithTag("list.search").performTextInput("zzz")
        waitForText("Gérard : zzz ici")
        compose.onNodeWithText("Aucun résultat pour « zzz »").assertDoesNotExist()
        compose.onNodeWithTag("search.message.m1").assertDoesNotExist()
    }

    @Test
    fun emptyStateAndOfflineBanner() {
        show(ListContent(loaded = true), offline = true)
        compose.onNodeWithText("Pas encore de conversation").assertIsDisplayed()
        compose.onNodeWithTag("offline").assertIsDisplayed()
    }
}

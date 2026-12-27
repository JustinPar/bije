package com.riento.bije.ui.list

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import com.riento.bije.kit.accounts.ListFilter
import com.riento.bije.kit.accounts.ServerBadge
import com.riento.bije.kit.presentation.SearchContext
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** The unified list with two servers (multi-server): badges, filters, search grouped by server. */
@RunWith(RobolectricTestRunner::class)
class MultiServerListTest {
    @get:Rule val compose = createComposeRule()

    private val now = Instant.now()
    private val famille = ConversationListItem("g", true, "Famille", null, 2, false, null, now)
    private val foot = ConversationListItem("f", true, "Foot du jeudi", null, 0, false, null, now.minusSeconds(10))
    private val a = ServerBadge("a", "Famille Martin", "Famille", "F", "#2450ff")
    private val b = ServerBadge("b", "Asso du quartier", "Asso", "A", "#0f9f6e")
    private val chosen = mutableListOf<String?>()

    private val actions = object : ListActions {
        override fun open(conversationId: String) = Unit
        override fun newConversation() = Unit
        override fun publicGroups() = Unit
        override suspend fun refresh() = Unit
        override suspend fun setMuted(conversationId: String, muted: Boolean) = Unit
        override suspend fun setUnread(conversationId: String, unread: Boolean) = Unit
        override suspend fun startDirect(userId: String) = "x"
        override fun selectFilter(accountId: String?) { chosen += accountId }
    }

    private val content = ListContent(
        listOf(famille, foot), loaded = true,
        badges = mapOf("g" to a, "f" to b),
        filters = listOf(ListFilter(null, "Tous", 1), ListFilter("a", "Famille", 1), ListFilter("b", "Asso", 0)),
        serverBadges = mapOf("a" to a, "b" to b),
        searchGroups = listOf(SearchGroup("a", a, listOf(famille), SearchContext()), SearchGroup("b", b, listOf(foot), SearchContext())),
    )

    private fun show(c: ListContent = content) = compose.setContent { BijeTheme { ConversationListScreen(c, false, actions) {} } }

    @Test
    fun rowsCarryTheirServerBadgeAndFiltersCountUnread() {
        show()
        compose.onNodeWithTag("row-g").assertIsDisplayed()
        // On the row's avatar and on the filter.
        compose.onAllNodesWithTag("badge.a", useUnmergedTree = true).assertCountEquals(2)
        compose.onNodeWithText("Tous 1").assertIsDisplayed()
        compose.onNodeWithText("Famille 1").assertIsDisplayed()
        compose.onNodeWithTag("list.filter.b").performClick()
        assertEquals(listOf<String?>("b"), chosen)
    }

    @Test
    fun theSearchOnAllIsGroupedByServer() {
        show()
        compose.onNodeWithTag("list.search").performTextInput("i")
        compose.onNodeWithTag("search.server.a").assertIsDisplayed()
        compose.onNodeWithTag("search.server.b").assertIsDisplayed()
        compose.onNodeWithText("Asso du quartier").assertIsDisplayed()
    }

    @Test
    fun oneAccountShowsNoFilter() {
        show(ListContent(listOf(famille), loaded = true))
        compose.onNodeWithTag("list.filters").assertDoesNotExist()
        compose.onNodeWithTag("badge.a", useUnmergedTree = true).assertDoesNotExist()
    }
}

package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.ConversationBundle
import com.riento.bije.kit.model.ConversationQuickReactionsDto
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.QuickReactionsResponse
import com.riento.bije.kit.presentation.QuickReactions.Levels
import com.riento.bije.kit.presentation.QuickReactions.Resolved
import com.riento.bije.kit.presentation.QuickReactions.Scope
import com.riento.bije.kit.presentation.QuickReactions.Source
import com.riento.bije.kit.store.MetaKey
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * The four levels of the long-press emoji row: my list for the conversation, the group admin's,
 * my general list, the built-in emojis. A reset removes one level.
 */
@RunWith(RobolectricTestRunner::class)
class QuickReactionsTest {
    private val mineHere = listOf("🔥", "🎉")
    private val group = listOf("👏", "🙌")
    private val mine = listOf("😍")

    // Resolution

    @Test
    fun theMostSpecificLevelWins() {
        val all = Levels(mineInConversation = mineHere, group = group, mine = mine)
        assertEquals(Resolved(mineHere, Source.MINE_IN_CONVERSATION), QuickReactions.resolve(all))
        assertEquals(Resolved(group, Source.GROUP), QuickReactions.resolve(Levels(group = group, mine = mine)))
        assertEquals(Resolved(mine, Source.MINE), QuickReactions.resolve(Levels(mine = mine)))
        assertEquals(Resolved(QuickReactions.BUILT_IN, Source.BUILT_IN), QuickReactions.resolve(Levels()))
    }

    @Test
    fun anEmptyListIsTreatedAsAbsent() {
        assertEquals(Source.MINE, QuickReactions.resolve(Levels(mineInConversation = emptyList(), group = emptyList(), mine = mine)).source)
        assertEquals(Source.BUILT_IN, QuickReactions.resolve(Levels(mine = emptyList())).source)
    }

    @Test
    fun theBuiltInListIsTheOneTheMenuAlwaysHad() {
        assertEquals(listOf("👍", "❤️", "😂", "😮", "😢", "🙏"), QuickReactions.BUILT_IN)
        assertTrue(QuickReactions.BUILT_IN.size <= QuickReactions.MAX_COUNT)
    }

    // Reset

    /** Resetting level after level walks down: mine here → the group's → my general list → built-in. */
    @Test
    fun resettingOneLevelAtATimeWalksDownToTheBuiltInList() {
        var levels = Levels(mineInConversation = mineHere, group = group, mine = mine)
        val walked = mutableListOf(QuickReactions.resolve(levels).source)
        levels = levels.copy(mineInConversation = null) // reset my list for the conversation
        walked += QuickReactions.resolve(levels).source
        levels = levels.copy(group = null) // an admin resets the group's list
        walked += QuickReactions.resolve(levels).source
        levels = levels.copy(mine = null) // reset my general list
        walked += QuickReactions.resolve(levels).source
        assertEquals(listOf(Source.MINE_IN_CONVERSATION, Source.GROUP, Source.MINE, Source.BUILT_IN), walked)
    }

    @Test
    fun aResetSkipsLevelsThatAreAbsent() {
        // No group list: resetting mine-here goes straight to my general list.
        val state = QuickReactions.editState(Scope.MineIn("g"), Levels(mineInConversation = mineHere, mine = mine))
        assertEquals(Resolved(mine, Source.MINE), state.fallback)
        // Nothing above either: the built-in emojis.
        val bare = QuickReactions.editState(Scope.MineIn("g"), Levels(mineInConversation = mineHere))
        assertEquals(Resolved(QuickReactions.BUILT_IN, Source.BUILT_IN), bare.fallback)
    }

    // Editing state per scope

    @Test
    fun mineInConversationFallsBackToTheGroupListThenMine() {
        val withGroup = QuickReactions.editState(Scope.MineIn("g"), Levels(mineInConversation = mineHere, group = group, mine = mine))
        assertEquals(mineHere, withGroup.own)
        assertEquals(Resolved(mineHere, Source.MINE_IN_CONVERSATION), withGroup.shown)
        assertEquals(Resolved(group, Source.GROUP), withGroup.fallback)
        assertTrue(withGroup.canReset)
    }

    @Test
    fun withoutAListOfItsOwnAScopeShowsAndStartsFromWhatAppliesInstead() {
        val state = QuickReactions.editState(Scope.MineIn("g"), Levels(group = group, mine = mine))
        assertNull(state.own)
        assertFalse("nothing of mine to reset", state.canReset)
        assertEquals(Resolved(group, Source.GROUP), state.shown)
        assertEquals(state.fallback, state.shown)
    }

    @Test
    fun myGeneralListResetsToTheBuiltInEmojis() {
        val state = QuickReactions.editState(Scope.Mine, Levels(mine = mine))
        assertEquals(Resolved(mine, Source.MINE), state.shown)
        assertEquals(Resolved(QuickReactions.BUILT_IN, Source.BUILT_IN), state.fallback)
        // Lists meant for one conversation do not leak into the general screen.
        val other = QuickReactions.editState(Scope.Mine, Levels(mineInConversation = mineHere, group = group))
        assertNull(other.own)
        assertEquals(Source.BUILT_IN, other.shown.source)
    }

    @Test
    fun theGroupListStartsFromTheAdminsOwnGeneralList() {
        val fresh = QuickReactions.editState(Scope.Group("g"), Levels(mineInConversation = mineHere, mine = mine))
        assertNull(fresh.own)
        assertEquals("my list for this conversation is not the group's", Resolved(mine, Source.MINE), fresh.shown)
        val set = QuickReactions.editState(Scope.Group("g"), Levels(group = group, mine = mine))
        assertEquals(Resolved(group, Source.GROUP), set.shown)
        assertEquals(Resolved(mine, Source.MINE), set.fallback)
        assertTrue(set.canReset)
    }

    // Building a list

    @Test
    fun addingKeepsOrderAndRefusesRepeatsAndOverflow() {
        assertEquals(listOf("👍", "🔥"), QuickReactions.adding("🔥", listOf("👍")))
        assertEquals(listOf("👍"), QuickReactions.adding("👍", listOf("👍")))
        val full = listOf("👍", "❤️", "😂", "😮", "😢", "🙏", "🔥", "🎉")
        assertEquals(QuickReactions.MAX_COUNT, full.size)
        assertEquals(full, QuickReactions.adding("👏", full))
    }

    @Test
    fun sanitizingKeepsOnlySingleEmojisWithoutRepeats() {
        assertEquals(listOf("👍", "❤️"), QuickReactions.sanitized(listOf("👍", "a", "👍", "ab", "❤️", "")))
        val many = listOf("👍", "❤️", "😂", "😮", "😢", "🙏", "🔥", "🎉", "👏", "🙌")
        assertEquals(QuickReactions.MAX_COUNT, QuickReactions.sanitized(many).size)
        assertEquals("a ZWJ sequence is one emoji", listOf("👨‍👩‍👧"), QuickReactions.sanitized(listOf("👨‍👩‍👧")))
    }

    @Test
    fun aChangeIsSanitizedOrDropped() {
        assertEquals(QuickReactions.Change.Reset, QuickReactions.change(null))
        assertNull(QuickReactions.change(null)?.emojis)
        assertEquals(QuickReactions.Change.Set(listOf("🔥", "👍")), QuickReactions.change(listOf("🔥", "🔥", "a", "👍")))
        assertNull("an empty list is never sent", QuickReactions.change(emptyList()))
        assertNull("nothing valid left", QuickReactions.change(listOf("a")))
    }

    // Store

    private fun makeStore(group: List<String>? = null): Store {
        val store = Store.inMemory()
        val snapshot = Make.snapshot().let { s -> s.copy(conversations = s.conversations.map { it.copy(quickReactions = group) }) }
        store.applySnapshot(snapshot, cursor = 5)
        return store
    }

    private fun resolved(store: Store, conversationId: String = "g") = store.db.read { Queries.quickReactions(it, conversationId) }

    @Test
    fun theMenuShowsTheBuiltInEmojisUntilSomethingIsSet() {
        assertEquals(Resolved(QuickReactions.BUILT_IN, Source.BUILT_IN), resolved(makeStore()))
    }

    @Test
    fun theGroupListComesFromTheConversationRow() {
        val store = makeStore(group)
        assertEquals(Resolved(group, Source.GROUP), resolved(store))
        // Another conversation is not affected.
        assertEquals(Source.BUILT_IN, resolved(store, "elsewhere").source)
    }

    @Test
    fun myListsAreMirroredAndTheMostSpecificWins() {
        val store = makeStore(group)
        store.replaceQuickReactionPrefs(QuickReactionsResponse(global = mine, conversations = listOf(ConversationQuickReactionsDto("g", mineHere))))
        assertEquals(Resolved(mineHere, Source.MINE_IN_CONVERSATION), resolved(store))
        assertEquals(Resolved(mine, Source.MINE), resolved(store, "elsewhere"))
    }

    @Test
    fun aGroupListArrivesWithTheConversationUpdatedEvent() {
        val store = makeStore()
        var conversation = Make.conversation("g").copy(quickReactions = group)
        store.applyEvents(listOf(Make.event(6, EventPayload.ConversationUpdated(ConversationBundle(conversation)), "g")), 6, Make.ME)
        assertEquals(Resolved(group, Source.GROUP), resolved(store))
        conversation = conversation.copy(quickReactions = null)
        store.applyEvents(listOf(Make.event(7, EventPayload.ConversationUpdated(ConversationBundle(conversation)), "g")), 7, Make.ME)
        assertEquals("the admin reset it", Source.BUILT_IN, resolved(store).source)
    }

    @Test
    fun settingAListLocallyReplacesOnlyThatLevel() {
        val store = makeStore(group)
        store.setQuickReactionPref(mine, conversationId = null)
        store.setQuickReactionPref(mineHere, conversationId = "g")
        assertEquals(Source.MINE_IN_CONVERSATION, resolved(store).source)
        store.setQuickReactionPref(null, conversationId = "g")
        assertEquals(Resolved(group, Source.GROUP), resolved(store))
        store.setQuickReactionPref(null, conversationId = null)
        assertEquals(QuickReactionsResponse(), store.db.read { Queries.quickReactionPrefs(it) })
    }

    @Test
    fun logoutForgetsMyLists() {
        val store = makeStore()
        store.replaceQuickReactionPrefs(QuickReactionsResponse(global = mine))
        store.wipeAll()
        assertEquals(QuickReactionsResponse(), store.db.read { Queries.quickReactionPrefs(it) })
    }

    @Test
    fun anUnreadableMirrorFallsBackToNothing() {
        val store = makeStore()
        store.setMeta(MetaKey.QUICK_REACTION_PREFS, "not json")
        assertEquals(Source.BUILT_IN, resolved(store).source)
    }

    @Test
    fun editStateReadsTheLevelsFromTheStore() {
        val store = makeStore(group)
        store.setQuickReactionPref(mineHere, conversationId = "g")
        val state = store.db.read { Queries.quickReactionEditState(it, Scope.MineIn("g")) }
        assertEquals(mineHere, state.own)
        assertEquals(Resolved(group, Source.GROUP), state.fallback)
    }

    @Test
    fun theSettingsAreHiddenUntilTheServerAnswered() {
        val store = makeStore()
        assertFalse("unknown before the first answer", store.db.read { Queries.quickReactionsSupported(it) })
        store.replaceQuickReactionPrefs(QuickReactionsResponse())
        assertTrue(store.db.read { Queries.quickReactionsSupported(it) })
        store.wipeAll()
        assertFalse("forgotten at logout", store.db.read { Queries.quickReactionsSupported(it) })
    }

    // Not ported here (other areas of the kit): testWireShapes (model, ContractFixturesTest),
    // testRequestsSendAnExplicitNullToReset and testTheGroupListGoesThroughTheConversationPatch (net),
    // the sync tests (sync/SyncEngineTest) and the LiveSession action tests (session).
}

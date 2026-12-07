package com.riento.bije.kit.store

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.ConversationDto
import com.riento.bije.kit.model.ConversationWithMembers
import com.riento.bije.kit.model.MemberDto
import com.riento.bije.kit.model.Snapshot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Blocking external AI agents in a conversation (spec 2026-10-20-conversation-settings-redesign-design.md). */
@RunWith(RobolectricTestRunner::class)
class AgentsStateTest {
    private val store = Store.inMemory()

    private fun details(change: (Snapshot) -> Snapshot): ConversationDetails {
        store.applySnapshot(change(Make.snapshot()), cursor = 5)
        return store.db.read { Queries.conversationDetails(it, conversationId = "g", me = Make.ME) }!!
    }

    @Test
    fun decodesTheStateOrNothing() {
        val old = """{"id":"g","kind":"group","title":"F","last_seq":0,"created_at":"2026-09-28T10:00:00Z"}"""
        assertNull("an older server", BijeJson.decodeFromString<ConversationDto>(old).agentsBlocked)
        val new = """{"id":"g","kind":"group","title":"F","last_seq":0,"created_at":"2026-09-28T10:00:00Z","agents_blocked":true}"""
        assertEquals(true, BijeJson.decodeFromString<ConversationDto>(new).agentsBlocked)
        val member = """{"conversation_id":"d","user_id":"me","joined_at":"2026-09-28T10:00:00Z","agents_blocked":true}"""
        assertTrue(BijeJson.decodeFromString<MemberDto>(member).agentsBlocked)
        assertEquals(false, Fixture.decode<ConversationDto>("conversation").agentsBlocked)
        assertTrue(Fixture.decode<ConversationWithMembers>("conversation_with_members").members.none { it.agentsBlocked })
    }

    @Test
    fun theStateIsStored() {
        val d = details { s -> s.copy(conversations = listOf(s.conversations[0].copy(agentsBlocked = true)),
            members = listOf(s.members[0].copy(agentsBlocked = true), s.members[1])) }
        assertEquals(true, d.conversation.agentsBlocked)
        assertTrue(d.me!!.agentsBlocked)
    }

    @Test
    fun stateAndSwitchInAGroup() {
        assertNull("an older server: nothing shown", details { it }.agentsState)
        val allowed = details { s -> s.copy(conversations = listOf(s.conversations[0].copy(agentsBlocked = false))) }
        assertEquals(AgentsState.Allowed, allowed.agentsState)
        assertTrue("I am an admin of g", allowed.canSwitchAgents)
        assertEquals(AgentsState.BlockedByGroup, details { s -> s.copy(conversations = listOf(s.conversations[0].copy(agentsBlocked = true))) }.agentsState)
        val member = details { s -> s.copy(conversations = listOf(s.conversations[0].copy(agentsBlocked = false)),
            members = listOf(s.members[0].copy(role = "member"), s.members[1])) }
        assertFalse(member.canSwitchAgents)
    }

    @Test
    fun stateAndSwitchInADirectConversation() {
        fun direct(mine: Boolean, theirs: Boolean) = details { s ->
            s.copy(conversations = listOf(Make.conversation("g", kind = "direct").copy(agentsBlocked = mine || theirs)),
                members = listOf(Make.member("g", Make.ME).copy(agentsBlocked = mine), Make.member("g", "tom").copy(agentsBlocked = theirs)))
        }
        assertEquals(AgentsState.Allowed, direct(mine = false, theirs = false).agentsState)
        assertEquals(AgentsState.BlockedByMe, direct(mine = true, theirs = false).agentsState)
        assertEquals(AgentsState.BlockedByMe, direct(mine = true, theirs = true).agentsState)
        assertEquals(AgentsState.BlockedByOther("Tom"), direct(mine = false, theirs = true).agentsState)
        assertTrue("either side of a direct conversation", direct(mine = false, theirs = true).canSwitchAgents)
    }
}

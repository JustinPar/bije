package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BotUser
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.kit.store.UserRecord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Whole conversations in a Bijou's invitees picker (#248). */
class InviteGroupsTest {
    private fun conversation(id: String, isGroup: Boolean = true, minutes: Long = 0) = ConversationListItem(
        id, isGroup, title = id.replaceFirstChar { it.uppercase() }, avatarMediaId = null, unreadCount = 0, isMuted = false,
        lastMessage = null, lastActivity = Make.t0.plusSeconds(minutes * 60),
    )

    private fun user(id: String, kind: String = "human", deleted: Boolean = false) =
        UserRecord(id, id.replaceFirstChar { it.uppercase() }, null, kind, deleted = deleted)

    private val users = listOf(
        user(Make.ME), user("tom"), user("lea"), user("rob"), user(BotUser.ID, kind = "bot"), user("claude", kind = "bot"),
        user("bije_app", kind = "system"), user("gone", deleted = true),
    )

    private val members = mapOf(
        "famille" to listOf(Make.ME, "tom", "lea", BotUser.ID, "claude", "bije_app", "gone"),
        "foot" to listOf(Make.ME, "rob", "tom"),
        "robots" to listOf(Make.ME, BotUser.ID, "gone"),
        "direct" to listOf(Make.ME, "rob"),
    )

    private fun groups(
        conversations: List<ConversationListItem> = listOf(conversation("foot"), conversation("famille"), conversation("direct", isGroup = false), conversation("robots")),
        excludedConversations: Set<String> = emptySet(),
        excludedPeople: Set<String> = emptySet(),
    ) = InviteGroups.groups(conversations, members, users, Make.ME, excludedConversations, excludedPeople)

    @Test
    fun eligibleMembersAreOtherHumansOnly() {
        val famille = groups().first { it.id == "famille" }
        assertEquals("never me, an AI, bije_app nor a deleted account", listOf("tom", "lea"), famille.memberIds)
        assertEquals("2 membres", famille.countLabel)
    }

    @Test
    fun peopleWhoAlreadyAnsweredAreLeftOut() {
        val famille = groups(excludedPeople = setOf("tom")).first { it.id == "famille" }
        assertEquals(listOf("lea"), famille.memberIds)
        assertEquals("1 membre", famille.countLabel)
    }

    @Test
    fun groupsOnlyInTheListOrderWithoutTheExcludedOnes() {
        assertEquals("no direct conversation, no group without anyone to invite", listOf("foot", "famille"), groups().map { it.id })
        assertEquals("the Bijou's discussion or the origin is left out", listOf("famille"), groups(excludedConversations = setOf("foot")).map { it.id })
    }

    @Test
    fun aGroupWhosePeopleAllAnsweredIsHidden() {
        assertEquals(listOf("famille"), groups(excludedPeople = setOf("rob", "tom")).map { it.id })
    }

    @Test
    fun aMemberWithoutAKnownUserIsNotOffered() {
        val group = InviteGroups.groups(listOf(conversation("g")), mapOf("g" to listOf(Make.ME, "stranger", "tom")), users, Make.ME)
        assertEquals(listOf("tom"), group.single().memberIds)
    }

    @Test
    fun aTapChecksTheWholeGroupThenUnchecksIt() {
        val famille = groups().first { it.id == "famille" }
        val checked = InviteGroups.toggle(famille, setOf("rob"))
        assertEquals(setOf("rob", "tom", "lea"), checked)
        assertTrue(InviteGroups.isSelected(famille, checked))
        assertEquals("all checked: a tap unchecks them, the others stay", setOf("rob"), InviteGroups.toggle(famille, checked))
    }

    @Test
    fun aPartlyCheckedGroupIsCompletedFirst() {
        val famille = groups().first { it.id == "famille" }
        assertFalse(InviteGroups.isSelected(famille, setOf("tom")))
        assertEquals(setOf("tom", "lea"), InviteGroups.toggle(famille, setOf("tom")))
    }

    @Test
    fun peoplePickedOneByOneCheckTheGroupToo() {
        val famille = groups().first { it.id == "famille" }
        assertTrue(InviteGroups.isSelected(famille, setOf("lea", "tom", "rob")))
    }
}

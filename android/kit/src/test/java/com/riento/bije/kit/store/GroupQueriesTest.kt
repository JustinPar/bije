package com.riento.bije.kit.store

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BotUser
import com.riento.bije.kit.model.ConversationBundle
import com.riento.bije.kit.model.ConversationDto
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.MemberDto
import com.riento.bije.kit.model.MemberUpdatedPayload
import com.riento.bije.kit.model.Snapshot
import com.riento.bije.kit.model.UserDto
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** The query parts of GroupPhotoTests and ReactionStatsTests. */
@RunWith(RobolectricTestRunner::class)
class GroupQueriesTest {
    private val store = Store.inMemory()

    // Group photo (issue #27)

    private fun details(id: String = "g") = store.db.read { Queries.conversationDetails(it, conversationId = id, me = Make.ME) }

    private fun updated(conversation: ConversationDto, id: Long) =
        Make.event(id, EventPayload.ConversationUpdated(ConversationBundle(conversation)), "g")

    @Test
    fun groupPhotoRoundTripsThroughTheStore() {
        val base = Make.snapshot()
        store.applySnapshot(base.copy(conversations = listOf(base.conversations[0].copy(avatarMediaId = "p1"))), cursor = 5)
        assertEquals("p1", details()?.avatarMediaId)
        val listed = store.db.read { Queries.conversationList(it, me = Make.ME) }
        assertEquals("the list row shows the group's photo", "p1", listed.first().avatarMediaId)

        store.applyEvents(listOf(updated(Make.conversation("g").copy(avatarMediaId = "p2"), 6)), cursor = 6, me = Make.ME)
        assertEquals("conversation.updated brings the new photo", "p2", details()?.avatarMediaId)

        store.applyEvents(listOf(updated(Make.conversation("g"), 7)), cursor = 7, me = Make.ME)
        assertNull("removed: back to the group icon", details()?.avatarMediaId)
    }

    /** Group emoji (2026-10-30): stored, listed and shown in the details; replaced by a photo; never on a direct conversation. */
    @Test
    fun groupEmojiRoundTripsThroughTheStore() {
        val base = Make.snapshot()
        store.applySnapshot(
            base.copy(
                conversations = listOf(base.conversations[0].copy(avatarEmoji = "🏡"), Make.conversation("d", kind = "direct").copy(avatarEmoji = "🏡")),
                members = base.members + listOf(Make.member("d", Make.ME), Make.member("d", "tom")),
            ),
            cursor = 5,
        )
        assertEquals("🏡", details()?.avatarEmoji)
        assertNull(details()?.avatarMediaId)
        val listed = store.db.read { Queries.conversationList(it, me = Make.ME) }.associateBy { it.id }
        assertEquals("the list row shows the group's emoji", "🏡", listed["g"]?.avatarEmoji)
        assertNull("a direct conversation shows the other person, never an emoji", listed["d"]?.avatarEmoji)
        assertNull(details("d")?.avatarEmoji)

        store.applyEvents(listOf(updated(Make.conversation("g").copy(avatarMediaId = "p1"), 6)), cursor = 6, me = Make.ME)
        assertEquals("a photo replaces the emoji", "p1", details()?.avatarMediaId)
        assertNull(details()?.avatarEmoji)

        store.applyEvents(listOf(updated(Make.conversation("g").copy(avatarEmoji = "🎉"), 7)), cursor = 7, me = Make.ME)
        assertEquals("🎉", details()?.avatarEmoji)
        store.applyEvents(listOf(updated(Make.conversation("g"), 8)), cursor = 8, me = Make.ME)
        assertNull("removed: back to the group icon", details()?.avatarEmoji)
    }

    @Test
    fun onlyGroupAdminsEditTheGroup() {
        val base = Make.snapshot()
        store.applySnapshot(
            base.copy(
                conversations = base.conversations + Make.conversation("d", kind = "direct"),
                members = base.members + listOf(Make.member("d", Make.ME), Make.member("d", "tom")),
            ),
            cursor = 5,
        )
        assertEquals("admin of a group", true, details()?.canEditGroup)
        assertEquals("a direct conversation has no group photo", false, details("d")?.canEditGroup)

        val asMember = Make.snapshot().copy(members = listOf(Make.member("g", Make.ME), Make.member("g", "tom", role = "admin")))
        store.applySnapshot(asMember, cursor = 6)
        assertEquals("a plain member, like for renaming", false, details()?.canEditGroup)
    }

    @Test
    fun mutedDetails() {
        val base = Make.snapshot()
        store.applySnapshot(base.copy(members = listOf(Make.member("g", Make.ME, mutedUntil = Make.t0.plusSeconds(60)), Make.member("g", "tom"))), cursor = 5)
        assertTrue(details()!!.isMuted(now = Make.t0))
        assertFalse(details()!!.isMuted(now = Make.t0.plusSeconds(120)))
    }

    // Not ported here: testConversationDecodesWithAndWithoutTheKey and testUpdateRequestSendsOnlyWhatChanges
    // (model), the LiveSession photo tests (session).

    // Whole conversations in a Bijou's invitees picker (#248)

    @Test
    fun groupMembersAreThoseOfMyGroupsOnly() {
        val base = Make.snapshot()
        store.applySnapshot(
            base.copy(
                users = base.users + Make.user("lea"),
                conversations = base.conversations + Make.conversation("d", kind = "direct") + Make.conversation("other"),
                members = base.members + listOf(
                    Make.member("d", Make.ME), Make.member("d", "lea"), Make.member("other", "tom"), Make.member("other", "lea"),
                ),
            ),
            cursor = 5,
        )
        val members = store.db.read { Queries.groupMembers(it, me = Make.ME) }
        assertEquals("no direct conversation, no group I am not in", mapOf("g" to setOf(Make.ME, "tom")), members.mapValues { it.value.toSet() })
    }

    // Reaction stats

    @Test
    fun kingIsStored() {
        store.saveConversation(ConversationDto(id = "c", kind = "group", title = "Amis", lastSeq = 1, createdAt = Instant.now(), kingUserId = "bob"))
        assertEquals("bob", store.conversation("c")?.kingUserId)
    }

    @Test
    fun groupAboutIsStored() {
        store.saveConversation(ConversationDto(id = "c", kind = "group", title = "Amis", lastSeq = 1, createdAt = Instant.now(), description = "D", aiInstructions = "I"))
        assertEquals("D", store.conversation("c")?.description)
        assertEquals("I", store.conversation("c")?.aiInstructions)
    }

    // Not ported here: the decoding tests of ReactionStatsTests (model, ContractFixturesTest) and
    // testOlderServerMeansStatsUnavailable (session).

    // Owner and roles (spec 2026-10-14-group-owner-roles-design.md)

    /** Make's group "g" with [owner] (newMemberRole "member" when owned) and exactly [members]. */
    private fun ownedBy(owner: String?, members: List<MemberDto>, users: List<UserDto> = emptyList()): Snapshot {
        val base = Make.snapshot()
        return base.copy(
            users = base.users + users,
            conversations = listOf(base.conversations[0].copy(ownerUserId = owner, newMemberRole = owner?.let { "member" })),
            members = members,
        )
    }

    @Test
    fun theOwnerComesFirstThenAdminsThenMembers() {
        val base = Make.snapshot()
        store.applySnapshot(
            ownedBy(
                "zoe",
                base.members + listOf(Make.member("g", "alice", role = "admin"), Make.member("g", "zoe", role = "admin"), Make.member("g", BotUser.ID)),
                users = listOf(Make.user("alice", "alice"), Make.user("zoe", "Zoé")),
            ),
            cursor = 5,
        )
        val d = details()!!
        assertEquals(listOf("Zoé", "alice", "Moi", "ia", "Tom"), d.members.map { it.displayName })
        assertTrue(d.isOwner("zoe"))
        assertFalse(d.amOwner)
        assertEquals("member", d.conversation.newMemberRole)
        assertEquals("people only, never the AI nor me", listOf("zoe", "alice", "tom"), d.ownerCandidates.map { it.id })
        assertFalse("only the owner names another one before leaving", d.mustNameOwnerToLeave)
    }

    @Test
    fun theOwnerNamesAnotherOwnerBeforeLeavingUnlessNoOneElseRemains() {
        val base = Make.snapshot()
        store.applySnapshot(ownedBy(Make.ME, base.members), cursor = 5)
        assertTrue(details()!!.amOwner)
        assertTrue(details()!!.mustNameOwnerToLeave)

        // Tom left: only the AI and a deleted account remain with me.
        val gone = Make.user("old", "Compte supprimé").copy(deleted = true)
        val alone = listOf(Make.member("g", Make.ME, role = "admin"), Make.member("g", BotUser.ID), Make.member("g", "old"))
        store.applySnapshot(ownedBy(Make.ME, alone, users = listOf(gone)), cursor = 6)
        assertTrue(details()!!.amOwner)
        assertEquals(emptyList<String>(), details()!!.ownerCandidates.map { it.id })
        assertFalse(details()!!.mustNameOwnerToLeave)
    }

    @Test
    fun onlyTheOwnerChangesTheVisibility() {
        val members = Make.snapshot().members
        store.applySnapshot(ownedBy(Make.ME, members), cursor = 5)
        assertTrue(details()!!.canChangeVisibility)

        store.applySnapshot(ownedBy("tom", members), cursor = 6)
        assertTrue("an admin still renames", details()!!.canEditGroup)
        assertFalse("but reads the visibility", details()!!.canChangeVisibility)

        store.applySnapshot(ownedBy(null, members), cursor = 7)
        assertFalse("no owner: nobody", details()!!.canChangeVisibility)
    }

    /** A server older than owners: nobody is owner, leaving stays free, admins come first as before. */
    @Test
    fun withoutAnOwnerLeavingIsFree() {
        store.applySnapshot(Make.snapshot(), cursor = 5)
        val d = details()!!
        assertNull(d.conversation.ownerUserId)
        assertNull(d.conversation.newMemberRole)
        assertFalse(d.amOwner)
        assertFalse(d.isOwner(Make.ME))
        assertFalse(d.mustNameOwnerToLeave)
        assertEquals(listOf("Moi", "Tom"), d.members.map { it.displayName })
    }

    @Test
    fun aTransferArrivesWithConversationUpdatedAndMemberUpdated() {
        store.applySnapshot(ownedBy(Make.ME, Make.snapshot().members), cursor = 5)
        val promoted = Make.member("g", "tom", role = "admin")
        store.applyEvents(
            listOf(
                Make.event(6, EventPayload.MemberUpdated(MemberUpdatedPayload("g", promoted)), "g"),
                updated(Make.conversation("g").copy(ownerUserId = "tom", newMemberRole = "admin"), 7),
            ),
            cursor = 7, me = Make.ME,
        )
        assertEquals("tom", store.conversation("g")?.ownerUserId)
        assertEquals("admin", store.conversation("g")?.newMemberRole)
        val d = details()!!
        assertEquals(listOf("Tom", "Moi"), d.members.map { it.displayName })
        assertFalse(d.amOwner)
        assertTrue("the former owner stays admin", d.amAdmin)
    }
}

package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.kit.store.UserRecord

/**
 * Whole conversations in a Bijou's invitees picker (#248): « Conversations » above the people, a tap checks every
 * eligible member of a group, a second tap unchecks them. Only the members of the moment are invited, read from the
 * local database: the picker still sends people, the API does not change.
 */
object InviteGroups {
    /** A group of the picker with its eligible members (in the group's order). */
    data class Group(val item: ConversationListItem, val memberIds: List<String>) {
        val id: String get() = item.id

        /** « 1 membre », « 4 membres »: the people a tap checks. */
        val countLabel: String get() = MessageText.memberCount(memberIds.size)
    }

    /**
     * The groups to offer: my group conversations (no direct one), in the order of [conversations] (the conversation
     * list, most recent first), never [excludedConversations] (the Bijou's own discussion, the origin conversation
     * that has its own switch). A group's eligible [members] are known humans other than [me], never an AI, `bije_app`,
     * a deleted account nor [excludedPeople] (who already answered); a group without any is left out.
     */
    fun groups(
        conversations: List<ConversationListItem>,
        members: Map<String, List<String>>,
        users: List<UserRecord>,
        me: String,
        excludedConversations: Set<String> = emptySet(),
        excludedPeople: Set<String> = emptySet(),
    ): List<Group> {
        val invitable = users.filter { it.id != me && it.id !in excludedPeople && !it.isBot && !it.isSystem && !it.deleted }.map { it.id }.toSet()
        return conversations.filter { it.isGroup && it.id !in excludedConversations }.mapNotNull { item ->
            members[item.id].orEmpty().filter { it in invitable }.distinct().takeIf { it.isNotEmpty() }?.let { Group(item, it) }
        }
    }

    /** Every eligible member is checked (one by one or through the group): the row shows a check. */
    fun isSelected(group: Group, selected: Set<String>): Boolean = selected.containsAll(group.memberIds)

    /** A tap checks the group's members, or unchecks them all when they all were; the other people stay as they are. */
    fun toggle(group: Group, selected: Set<String>): Set<String> =
        if (isSelected(group, selected)) selected - group.memberIds.toSet() else selected + group.memberIds
}

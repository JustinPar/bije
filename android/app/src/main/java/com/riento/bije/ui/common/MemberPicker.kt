package com.riento.bije.ui.common

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.InviteGroups
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.AvatarKind
import com.riento.bije.ui.conversation.UserTag
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing

/** The people a picker offers, in its order. */
object MemberPicker {
    /**
     * [leading] first (in their order), then the others by the directory's order; never [excluded]. [humansOnly]: no
     * AI persona (a Bijou's guests), the system account and deleted accounts being out of the directory already.
     */
    fun order(users: List<UserRecord>, leading: List<String> = emptyList(), excluded: Set<String> = emptySet(), humansOnly: Boolean = false): List<UserRecord> {
        val shown = users.filter { it.id !in excluded && !(humansOnly && it.isBot) && !it.isSystem && !it.deleted }
        val byId = shown.associateBy { it.id }
        val first = leading.distinct().mapNotNull(byId::get)
        val firstIds = first.map { it.id }.toSet()
        return first + shown.filterNot { it.id in firstIds }
    }
}

/**
 * A multiple choice of people (extracted from « Nouvelle conversation »): a row per person, a check once chosen.
 * [tagPrefix] + display name tags each row for UI tests.
 */
fun LazyListScope.memberPicker(
    users: List<UserRecord>,
    selected: Set<String>,
    enabled: Boolean = true,
    tagPrefix: String = "picker.user.",
    onToggle: (String) -> Unit,
) {
    items(users, key = { "member-${it.id}" }) { user ->
        MemberPickerRow(user, user.id in selected, enabled, tagPrefix) { onToggle(user.id) }
    }
}

@Composable
fun MemberPickerRow(user: UserRecord, isSelected: Boolean, enabled: Boolean, tagPrefix: String, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = Spacing.l, vertical = Spacing.xs).semantics { this.selected = isSelected }
            .testTag("$tagPrefix${user.displayName}"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Avatar(user, 36.dp)
        Text(user.displayName)
        UserTag(user)
        Box(Modifier.weight(1f))
        if (isSelected) Icon(Icons.Filled.Check, "choisi", tint = Bije.palette.primary)
    }
}

/** « Conversations » and « Personnes » above their rows in a picker that offers both (like the list's search). */
@Composable
fun PickerSectionTitle(text: String) = Text(
    text, Modifier.padding(start = Spacing.l, top = Spacing.m, bottom = Spacing.xs),
    style = MaterialTheme.typography.titleSmall, color = Bije.palette.secondaryText,
)

/**
 * Whole conversations in a Bijou's invitees picker (#248): a row per group (its photo, name and « N membres »), a
 * check once all its members are chosen. A tap hands the group to [onToggle] ([InviteGroups.toggle]). [tagPrefix] +
 * group name tags each row for UI tests.
 */
fun LazyListScope.groupPicker(
    groups: List<InviteGroups.Group>,
    selected: Set<String>,
    enabled: Boolean = true,
    tagPrefix: String,
    onToggle: (InviteGroups.Group) -> Unit,
) {
    items(groups, key = { "group-${it.id}" }) { group ->
        GroupPickerRow(group, InviteGroups.isSelected(group, selected), enabled, tagPrefix) { onToggle(group) }
    }
}

@Composable
private fun GroupPickerRow(group: InviteGroups.Group, isSelected: Boolean, enabled: Boolean, tagPrefix: String, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = Spacing.l, vertical = Spacing.xs).semantics { this.selected = isSelected }
            .testTag("$tagPrefix${group.item.title}"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Avatar(AvatarKind.Group, group.item.avatarMediaId, 36.dp, emoji = group.item.avatarEmoji)
        Column(Modifier.weight(1f)) {
            Text(group.item.title, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(group.countLabel, style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText)
        }
        if (isSelected) Icon(Icons.Filled.Check, "choisi", tint = Bije.palette.primary)
    }
}

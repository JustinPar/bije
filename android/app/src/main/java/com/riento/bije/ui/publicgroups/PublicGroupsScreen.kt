package com.riento.bije.ui.publicgroups

import android.widget.Toast
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.model.PublicConversationDto
import com.riento.bije.kit.presentation.PublicGroups
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.AvatarKind
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.conversation.NameTag
import com.riento.bije.ui.list.EmptyState
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch
import java.time.Instant

/**
 * « Groupes publics » (#15): every public group of the server, loaded each time the screen opens (the list
 * is not kept on the device), the new ones first. « Rejoindre » joins a group and opens it, « Ouvrir » opens
 * one I am already in. Loaded, the list records my visit: the dot of the conversation list goes off, the
 * « Nouveau » tags stay until the screen closes.
 */
@Composable
fun PublicGroupsScreen(live: LiveSession, onBack: () -> Unit, onOpen: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var groups by remember { mutableStateOf<List<PublicConversationDto>?>(null) }
    // Kept through a rotation, which loads the list again after the visit was recorded (without `is_new` then).
    var newIds by rememberSaveable { mutableStateOf(emptyList<String>()) }
    var failed by remember { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    var joining by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(attempt) {
        failed = false
        groups = null
        try {
            val loaded = live.publicGroups()
            newIds = (newIds + loaded.conversations.filter { it.isNew }.map { it.id }).distinct()
            groups = loaded.conversations
            live.markPublicGroupsSeen(loaded.listedAt)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            // Offline, or a server older than public groups.
            failed = true
        }
    }

    fun join(id: String) {
        joining = id
        scope.launch {
            try {
                onOpen(live.joinPublicGroup(id))
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                Toast.makeText(context, UserFacingError.message(e), Toast.LENGTH_LONG).show()
            }
            joining = null
        }
    }

    Scaffold(topBar = { BackBar("Groupes publics", onBack) }) { padding ->
        val list = groups
        Box(Modifier.padding(padding).fillMaxSize().testTag("publicGroups")) {
            when {
                failed -> Column(
                    Modifier.fillMaxSize().padding(Spacing.xl),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
                ) {
                    Text("Impossible de charger les groupes publics.", color = Bije.palette.secondaryText, textAlign = TextAlign.Center)
                    TextButton({ attempt += 1 }, Modifier.testTag("publicGroups.retry")) { Text("Réessayer") }
                }
                list == null -> CircularProgressIndicator(Modifier.align(Alignment.Center))
                list.isEmpty() -> EmptyState("Aucun groupe public", "Crée un groupe et rends-le public : tout le monde pourra le rejoindre.")
                else -> LazyColumn(Modifier.fillMaxSize()) {
                    items(list, key = { it.id }) { group ->
                        PublicGroupRow(
                            group, isNew = group.id in newIds, joining = joining == group.id, enabled = joining == null,
                            onJoin = { join(group.id) }, onOpen = { onOpen(group.id) },
                        )
                    }
                }
            }
        }
    }
}

/**
 * One group: « Nouveau » after its title, its description, « 12 membres · dernier message hier », then its
 * activity (the weekly bars and « ≈ 30 messages par mois ») when the server sends it.
 */
@Composable
internal fun PublicGroupRow(
    group: PublicConversationDto, isNew: Boolean, joining: Boolean, enabled: Boolean, onJoin: () -> Unit, onOpen: () -> Unit,
    now: Instant = Instant.now(),
) {
    val palette = Bije.palette
    Row(
        Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("publicGroups.row.${group.id}"),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Avatar(AvatarKind.Group, group.avatarMediaId, Sizes.listAvatar, emoji = group.avatarEmoji)
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.xs)) {
                Text(
                    group.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false),
                )
                if (isNew) NameTag("Nouveau", Modifier.testTag("publicGroups.new.${group.id}"))
            }
            group.description?.takeIf { it.isNotBlank() }?.let {
                Text(it, style = MaterialTheme.typography.bodyMedium, color = palette.secondaryText, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            Text(PublicGroups.membersLine(group, now), style = MaterialTheme.typography.labelMedium, color = palette.secondaryText)
            PublicGroups.activityLine(group)?.let { activity ->
                Row(
                    Modifier.padding(top = Spacing.xxs), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(Spacing.s),
                ) {
                    if (PublicGroups.showsBars(group)) ActivityBars(group.activity, Modifier.testTag("publicGroups.activity.${group.id}"))
                    Text(activity, style = MaterialTheme.typography.labelMedium, color = palette.secondaryText)
                }
            }
        }
        when {
            joining -> CircularProgressIndicator(Modifier.size(24.dp))
            group.isMember -> OutlinedButton(onOpen, Modifier.testTag("publicGroups.open.${group.id}"), enabled = enabled) { Text("Ouvrir") }
            else -> Button(
                onJoin, Modifier.testTag("publicGroups.join.${group.id}"), enabled = enabled,
                colors = ButtonDefaults.buttonColors(containerColor = palette.primary),
            ) { Text("Rejoindre") }
        }
    }
}

/**
 * Messages of each of the last 8 weeks, oldest first: bottom-aligned bars, 3 dp wide, 2 dp apart, at most 14 dp
 * high, an empty week a stub on the baseline. Decorative: the text next to it says the activity (no semantics).
 */
@Composable
private fun ActivityBars(activity: List<Int>, modifier: Modifier = Modifier) {
    val heights = remember(activity) { PublicGroups.bars(activity) }
    val bar = Bije.palette.primary
    val empty = Bije.palette.secondaryText.copy(alpha = 0.4f)
    val width = BAR_WIDTH * heights.size + BAR_GAP * (heights.size - 1).coerceAtLeast(0)
    Canvas(modifier.size(width, BAR_MAX_HEIGHT)) {
        val w = BAR_WIDTH.toPx()
        val step = w + BAR_GAP.toPx()
        val radius = CornerRadius(1.dp.toPx())
        heights.forEachIndexed { i, height ->
            val h = if (height > 0) (height * size.height).toFloat() else BAR_EMPTY_HEIGHT.toPx()
            drawRoundRect(if (height > 0) bar else empty, Offset(i * step, size.height - h), Size(w, h), radius)
        }
    }
}

private val BAR_WIDTH = 3.dp
private val BAR_GAP = 2.dp
private val BAR_MAX_HEIGHT = 14.dp
private val BAR_EMPTY_HEIGHT = 1.5.dp

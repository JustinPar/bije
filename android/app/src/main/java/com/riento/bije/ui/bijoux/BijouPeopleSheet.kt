package com.riento.bije.ui.bijoux

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PersonRemove
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.coroutines.launchReporting
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.presentation.BubbleSwipe
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch
import java.time.Instant
import kotlin.math.roundToInt

/**
 * Who answered what (the detail page's counters): « Je participe », « Peut-être », « Sans réponse », then « Non ».
 * An organizer swipes a row to the left to « Désinviter » (#271), anyone but the owner and themselves, until the
 * Bijou is cancelled or over; someone who said « Je participe » or « Peut-être » is told, so it is confirmed first.
 * The list follows the stored Bijou, which [onUninvite] replaces.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BijouPeopleSheet(
    bijou: BijouDto,
    users: Map<String, UserRecord>,
    me: String,
    now: Instant,
    onUninvite: suspend (String) -> Unit,
    onError: (Throwable) -> Unit,
    onDismiss: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var confirming by remember { mutableStateOf<String?>(null) }
    fun name(id: String) = users[id]?.displayName ?: "Quelqu'un"
    fun uninvite(id: String) {
        scope.launchReporting(onError) { onUninvite(id) }
    }
    ModalBottomSheet(onDismiss) {
        LazyColumn(Modifier.fillMaxWidth().navigationBarsPadding().testTag("bijou.people")) {
            item("title") {
                Text(
                    "Réponses", Modifier.padding(horizontal = Spacing.l, vertical = Spacing.s),
                    style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold,
                )
            }
            BijouRules.peopleSections(bijou.responses).forEach { section ->
                item("h-${section.status}") {
                    Text(
                        "${section.title} · ${section.userIds.size}", Modifier.padding(start = Spacing.l, top = Spacing.m, bottom = Spacing.xs),
                        style = MaterialTheme.typography.titleSmall, color = Bije.palette.secondaryText, fontWeight = FontWeight.SemiBold,
                    )
                }
                items(section.userIds, key = { "${section.status}-$it" }) { id ->
                    val row: @Composable (Modifier) -> Unit = { modifier ->
                        Row(
                            modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs).semantics(mergeDescendants = true) {},
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                        ) {
                            Avatar(users[id], Sizes.headerAvatar)
                            Text(name(id), Modifier.weight(1f))
                            if (BijouRules.isOrganizer(bijou, id)) {
                                Text("Organisateur", style = MaterialTheme.typography.labelMedium, color = Bije.palette.secondaryText)
                            }
                        }
                    }
                    if (BijouRules.canUninvite(bijou, me, id, now)) {
                        val onSwipe = { if (BijouRules.uninviteNeedsConfirmation(section.status)) confirming = id else uninvite(id) }
                        SwipeToUninvite(onSwipe) { swipe ->
                            // TalkBack cannot swipe: the same action, on the row.
                            row(
                                swipe.testTag("bijou.people.$id")
                                    .semantics { customActions = listOf(CustomAccessibilityAction(BijouRules.UNINVITE) { onSwipe(); true }) },
                            )
                        }
                    } else {
                        row(Modifier)
                    }
                }
            }
            item("end") { androidx.compose.foundation.layout.Spacer(Modifier.padding(bottom = Spacing.l)) }
        }
    }
    confirming?.let { id ->
        AlertDialog(
            { confirming = null },
            confirmButton = {
                TextButton({ confirming = null; uninvite(id) }, Modifier.testTag("bijou.uninvite.confirm")) {
                    Text(BijouRules.UNINVITE, color = Bije.palette.failure, fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = { TextButton({ confirming = null }) { Text("Annuler") } },
            title = { Text(BijouRules.uninviteTitle(name(id))) },
            text = { Text(BijouRules.uninviteMessage(name(id))) },
        )
    }
}

/**
 * A row swiped to the left shows the red « Désinviter », like the conversation list's « Non lu » (same
 * [BubbleSwipe] rule: a vertical scroll or a rightward drag never moves it); released past the threshold, [onSwipe]
 * runs and the row comes back.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SwipeToUninvite(onSwipe: () -> Unit, content: @Composable (Modifier) -> Unit) {
    val palette = Bije.palette
    val haptics = LocalHapticFeedback.current
    val swipe = remember { BubbleSwipe() }
    var offset by remember { mutableFloatStateOf(0f) }
    var armed by remember { mutableStateOf(false) }
    val shown by animateFloatAsState(offset, label = "uninviteSwipe")
    val currentOnSwipe by rememberUpdatedState(onSwipe)
    Box {
        if (shown < -0.5f) {
            Box(
                Modifier.matchParentSize().background(palette.failure.copy(alpha = if (armed) 1f else 0.6f)),
                contentAlignment = Alignment.CenterEnd,
            ) {
                Column(Modifier.width(BubbleSwipe.MAX_OFFSET.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(Icons.Filled.PersonRemove, null, tint = palette.onBrand)
                    Text(BijouRules.UNINVITE, color = palette.onBrand, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        content(
            Modifier.offset { IntOffset(shown.roundToInt(), 0) }
                .background(BottomSheetDefaults.ContainerColor)
                .pointerInput(Unit) {
                    var dx = 0f
                    fun rest() {
                        offset = 0f
                        armed = false
                    }
                    detectHorizontalDragGestures(
                        onDragStart = { dx = 0f },
                        onDragEnd = {
                            if (swipe.end() != null) currentOnSwipe()
                            rest()
                        },
                        onDragCancel = { swipe.end(); rest() },
                    ) { change, amount ->
                        dx += amount
                        if (swipe.update(dx.toDp().value.toDouble(), 0.0, ONLY_LEFT)) haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        offset = swipe.offset.dp.toPx()
                        armed = swipe.isArmed
                        if (swipe.direction != null) change.consume()
                    }
                },
        )
    }
}

/** A person's row has a single action, swiped to the left. */
private val ONLY_LEFT = setOf(BubbleSwipe.Direction.LEFT)

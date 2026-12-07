package com.riento.bije.ui.conversation

import android.graphics.BitmapFactory
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.ReactionDetails
import com.riento.bije.kit.presentation.ReactionSummary
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.ReadReceipt
import com.riento.bije.kit.store.ReplyPreview
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.list.UnreadBadge
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing

/** Clock, check, « Lu par n », read by all, or a failure mark that retries (iPhone `DeliveryStateView`). */
@Composable
fun DeliveryState(status: DeliveryStatus, receipt: ReadReceipt?, color: Color, onRetry: () -> Unit) {
    val icon = Modifier.size(14.dp)
    when (status) {
        DeliveryStatus.PENDING -> Icon(Icons.Filled.Schedule, "En cours d'envoi", icon, tint = color)
        DeliveryStatus.SENT -> when {
            receipt?.readByAll == true -> Icon(Icons.Filled.CheckCircle, "Lu", icon, tint = color)
            (receipt?.readers ?: 0) > 0 -> Text("Lu par ${receipt!!.readers}", color = color, style = MaterialTheme.typography.labelSmall)
            else -> Icon(Icons.Filled.Check, "Envoyé", icon, tint = color)
        }
        DeliveryStatus.FAILED -> Icon(
            Icons.Filled.Error, "Échec de l'envoi, toucher pour réessayer",
            Modifier.size(18.dp).background(Color.White, CircleShape).clickable(onClick = onRetry).testTag("bubble.retry"),
            tint = Bije.palette.failure,
        )
    }
}

@Composable
fun ReplyQuote(reply: ReplyPreview, onOutgoing: Boolean, customColor: Color?, modifier: Modifier = Modifier) {
    val palette = Bije.palette
    val bar = customColor?.copy(alpha = 0.8f) ?: if (onOutgoing) Color.White.copy(alpha = 0.8f) else palette.secondary
    val tint = customColor ?: if (onOutgoing) Color.White else MaterialTheme.colorScheme.onSurface
    Row(
        modifier.height(IntrinsicSize.Min).background(tint.copy(alpha = 0.08f), RoundedCornerShape(8.dp)).padding(Spacing.xs)
            .semantics(mergeDescendants = true) { contentDescription = "En réponse à ${reply.authorName} : ${reply.text}" },
        horizontalArrangement = Arrangement.spacedBy(Spacing.s),
    ) {
        Box(Modifier.width(3.dp).fillMaxHeight().background(bar, RoundedCornerShape(2.dp)))
        Column {
            if (reply.authorName.isNotEmpty()) Text(reply.authorName, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
            Text(reply.text, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * The reaction capsules under a bubble, each with its own touches (Telegram style): a tap puts my reaction
 * with the same emoji on, or takes it off when it is mine ([tapRemoves], `ReactionSummary.tapRemoves`); a
 * long press opens « Réactions » with everyone's reactions. « +N » opens it at a tap. Where the message
 * takes no reaction (deleted), a tap opens it too.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ReactionCapsules(
    reactions: List<ReactionSummary>,
    me: String,
    /** What a tap on a capsule does: true takes my reaction off, false puts it on, null opens « Réactions ». */
    tapRemoves: (ReactionSummary) -> Boolean?,
    /** Puts my reaction with this emoji on ([removes] false) or takes it off. */
    onToggle: (emoji: String, removes: Boolean) -> Unit,
    /** « Réactions »: long press on a capsule, tap on « +N ». */
    onShowDetails: () -> Unit,
) {
    val palette = Bije.palette
    val haptics = LocalHapticFeedback.current
    val split = ReactionSummary.capsules(reactions, limit = 4)
    Row(horizontalArrangement = Arrangement.spacedBy(Spacing.xs), verticalAlignment = Alignment.CenterVertically) {
        for (reaction in split.shown) {
            val removes = tapRemoves(reaction)
            Box(
                Modifier.heightIn(min = 32.dp).clip(CircleShape)
                    .combinedClickable(
                        onClickLabel = when (removes) {
                            true -> "retirer ta réaction"
                            false -> "réagir ${reaction.emoji} toi aussi"
                            null -> "voir qui a réagi"
                        },
                        onLongClickLabel = "voir qui a réagi",
                        onClick = {
                            if (removes != null) {
                                haptics.performHapticFeedback(HapticFeedbackType.ContextClick)
                                onToggle(reaction.emoji, removes)
                            } else {
                                onShowDetails()
                            }
                        },
                        // combinedClickable already gives the long press its haptic feedback.
                        onLongClick = onShowDetails,
                    )
                    .testTag("message.reactions")
                    .semantics(mergeDescendants = true) {
                        contentDescription = ReactionDetails.accessibilityLabel(listOf(reaction), me)
                        selected = reaction.includesMe
                    },
                contentAlignment = Alignment.Center,
            ) {
                Row(
                    Modifier.background(palette.bubbleIncoming, CircleShape)
                        .border(1.5.dp, if (reaction.includesMe) palette.primary else Color.Transparent, CircleShape)
                        .padding(horizontal = 7.dp, vertical = 3.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Text(reaction.emoji)
                    if (reaction.showsAvatars) {
                        Row(horizontalArrangement = Arrangement.spacedBy((-5).dp)) {
                            reaction.reactors.forEach { Avatar(it.user, 18.dp, Modifier.border(1.5.dp, palette.bubbleIncoming, CircleShape)) }
                        }
                    } else {
                        Text("${reaction.count}", style = MaterialTheme.typography.labelSmall)
                    }
                }
            }
        }
        if (split.hidden > 0) {
            val hidden = reactions.drop(split.shown.size)
            Box(
                Modifier.heightIn(min = 32.dp).clip(CircleShape)
                    .clickable(onClickLabel = "voir qui a réagi", onClick = onShowDetails)
                    .testTag("message.reactions")
                    .semantics(mergeDescendants = true) {
                        contentDescription = "${split.hidden} autres : ${ReactionDetails.accessibilityLabel(hidden, me)}"
                    },
                contentAlignment = Alignment.Center,
            ) {
                Text("+${split.hidden}", Modifier.background(palette.bubbleIncoming, CircleShape).padding(horizontal = 8.dp, vertical = 3.dp), style = MaterialTheme.typography.labelSmall)
            }
        }
    }
}

@Composable
fun DaySeparator(label: String) = Box(Modifier.fillMaxWidth().padding(vertical = Spacing.s), contentAlignment = Alignment.Center) {
    Text(
        label, Modifier.background(Bije.palette.bubbleIncoming, CircleShape).padding(horizontal = Spacing.m, vertical = Spacing.xs),
        style = MaterialTheme.typography.labelMedium, color = Bije.palette.secondaryText,
    )
}

@Composable
fun UnreadSeparator(label: String) = Text(
    label, Modifier.fillMaxWidth().padding(vertical = Spacing.s).background(Bije.palette.bubbleIncoming).padding(vertical = Spacing.xs)
        .testTag("conversation.unreadSeparator"),
    style = MaterialTheme.typography.labelMedium, color = Bije.palette.secondaryText, textAlign = TextAlign.Center,
)

@Composable
fun SystemMessageRow(text: String) = Text(
    text, Modifier.fillMaxWidth().padding(horizontal = Spacing.xl, vertical = Spacing.s).testTag("conversation.system"),
    style = MaterialTheme.typography.labelMedium, color = Bije.palette.secondaryText, textAlign = TextAlign.Center,
)

@Composable
fun TypingIndicator(text: String) = Text(
    text, Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs).testTag("conversation.typing"),
    style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText,
)

@Composable
fun JumpToLatestButton(newCount: Int, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Box(modifier) {
        Surface(
            onClick, Modifier.size(Sizes.minTapTarget).testTag("conversation.jumpToLatest").semantics {
                contentDescription = if (newCount > 0) "Aller aux derniers messages, $newCount ${if (newCount == 1) "nouveau message" else "nouveaux messages"}" else "Aller aux derniers messages"
            },
            shape = CircleShape, shadowElevation = 3.dp, tonalElevation = 2.dp,
        ) {
            Box(contentAlignment = Alignment.Center) { Icon(Icons.Filled.KeyboardArrowDown, null, tint = Bije.palette.accent) }
        }
        if (newCount > 0) Box(Modifier.align(Alignment.TopEnd)) { UnreadBadge(newCount.toLong()) }
    }
}

/** The JPEG of a photo still being sent, with its upload progress. */
@Composable
fun PendingPhoto(jpeg: ByteArray, fraction: Double?) {
    // Decoded off the main thread; keyed by size so a new emission of the same bytes does not decode again.
    val bitmap by androidx.compose.runtime.produceState<androidx.compose.ui.graphics.ImageBitmap?>(null, jpeg.size) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
            BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)?.asImageBitmap()
        }
    }
    Box(contentAlignment = Alignment.Center) {
        bitmap?.let { Image(it, null, Modifier.clip(RoundedCornerShape(14.dp)), contentScale = ContentScale.Fit) }
        if (fraction != null) UploadRing(fraction)
    }
}

/** The upload progress ring over a photo or a GIF still being sent. */
@Composable
fun UploadRing(fraction: Double) {
    Box(Modifier.background(Color.Black.copy(alpha = 0.35f), CircleShape).padding(Spacing.s)) {
        CircularProgressIndicator({ fraction.toFloat().coerceAtLeast(0.02f) }, Modifier.size(36.dp), color = Color.White, trackColor = Color.White.copy(alpha = 0.35f))
    }
}

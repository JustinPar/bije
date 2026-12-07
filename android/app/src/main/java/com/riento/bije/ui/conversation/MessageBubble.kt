package com.riento.bije.ui.conversation

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Reply
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.PrivateTranslationDto
import com.riento.bije.kit.model.TranslationDto
import com.riento.bije.kit.net.MediaAuth
import com.riento.bije.kit.model.webUrl
import com.riento.bije.kit.presentation.AuthorColor
import com.riento.bije.kit.presentation.AvatarViewer
import com.riento.bije.kit.presentation.BubbleImageSize
import com.riento.bije.kit.presentation.BubblePosition
import com.riento.bije.kit.presentation.BubbleSwipe
import com.riento.bije.kit.presentation.DateLabels
import com.riento.bije.kit.presentation.GifText
import com.riento.bije.kit.presentation.MessageStyle
import com.riento.bije.kit.presentation.MessageText
import com.riento.bije.kit.presentation.PrivateTranslation
import com.riento.bije.kit.presentation.RGB
import com.riento.bije.kit.presentation.SavePhotos
import com.riento.bije.kit.presentation.UploadProgress
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRow
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.LocalMediaBaseUrl
import com.riento.bije.ui.components.MediaImage
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Radius
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlin.math.roundToInt

fun RGB.color() = Color(red.toFloat(), green.toFloat(), blue.toFloat())

fun MessageStyle.Typeface.family(): FontFamily? = when (this) {
    MessageStyle.Typeface.STANDARD -> null
    MessageStyle.Typeface.ROUNDED -> FontFamily.SansSerif
    MessageStyle.Typeface.SERIF -> FontFamily.Serif
    MessageStyle.Typeface.MONOSPACED -> FontFamily.Monospace
}

/** Callbacks of one bubble; null hides the matching gesture or action. */
class BubbleActions(
    val onRetry: () -> Unit = {},
    val onReply: (() -> Unit)? = null,
    /** « Qui a lu »: swipe left, like [onReply] to the right. */
    val onReadBy: (() -> Unit)? = null,
    /**
     * « Enregistrer la photo » by swiping left a photo someone else sent, not saved yet on this device: takes the
     * place of [onReadBy] for the gesture (spec 2026-10-20-media-links-files-design.md), which stays in the menu.
     */
    val onSavePhoto: (() -> Unit)? = null,
    val onTapReply: (() -> Unit)? = null,
    val onOpenImage: (String) -> Unit = {},
    /** Video messages (2026-11-12): play full screen, by media id. */
    val onOpenVideo: (String) -> Unit = {},
    val onOpenAvatar: (String) -> Unit = {},
    /** « Réactions »: long press on a reaction capsule, or a tap where the message takes no reaction. */
    val onShowReactions: () -> Unit = {},
    /** Tap on a reaction capsule: my reaction with its emoji put on ([removes] false) or taken off. */
    val onToggleReaction: (emoji: String, removes: Boolean) -> Unit = { _, _ -> },
    val onLongPress: (() -> Unit)? = null,
    /**
     * Double tap on the bubble (#131): my quick reaction, put on or taken off. Returns the emoji put on,
     * to pop on the bubble, or null when it was taken off. The photo, quote, file and link card keep
     * their own taps (a double tap on them does not react).
     */
    val onDoubleTap: (() -> String?)? = null,
    /** Voice messages (#14): play or pause, and a tap on the bar (media id, fraction 0..1). */
    val onToggleVoice: (String) -> Unit = {},
    val onSeekVoice: (String, Double) -> Unit = { _, _ -> },
    /** File messages: download and open (media id, the file's name and type). */
    val onOpenFile: (String, FileDto?) -> Unit = { _, _ -> },
    /** Polls: replace my answers, add an answer, and a voter's name (« Compte supprimé » when unknown). */
    /** Replaces my answers; false when it failed (the error is shown). */
    val onVotePoll: suspend (List<String>) -> Boolean = { false },
    val onAddPollOption: (String) -> Unit = {},
    val voterName: (String) -> String = { "Compte supprimé" },
    /** Bijou cards: answer, open, and who the faces are. */
    val bijou: BijouCardActions = BijouCardActions(),
)

/** One message row, as the iPhone's `MessageBubble`: run grouping, author, avatar, quote, content, footer, reactions. */
@OptIn(ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
fun MessageBubble(
    row: MessageRow,
    position: BubblePosition,
    isGroup: Boolean,
    me: String,
    mentionNames: List<String>,
    /** « Styles des autres » for this conversation: my choice there, else my general setting. */
    showOthersStyles: Boolean,
    actions: BubbleActions,
    isKing: Boolean = false,
    upload: UploadProgress? = null,
    isHighlighted: Boolean = false,
    isMenuTarget: Boolean = false,
    /** An animated GIF or WebP plays here (one of the 3 newest on screen, animations on) (#13). */
    playsAnimation: Boolean = false,
    /** The photo or GIF is saved on this device: the « déjà enregistrée » mark. */
    isSaved: Boolean = false,
    /** « Traduire » on its way (2026-11-07): « 🌐 Traduction… » under the bubble. */
    isTranslating: Boolean = false,
) {
    val palette = Bije.palette
    val dark = isSystemInDarkTheme()
    val message = row.message
    // « Traduire » (2026-11-07): my translation in place of the text, the original a tap away (per message).
    val privateTranslation = row.privateTranslation?.takeIf { !message.isDeleted }
    var showsPrivateOriginal by rememberSaveable(message.stableId) { mutableStateOf(false) }
    // Hidden (« Masquer la traduction ») or forgotten: a new translation opens on the translation, not the original.
    LaunchedEffect(privateTranslation == null) { if (privateTranslation == null) showsPrivateOriginal = false }
    val shownRow = if (privateTranslation != null && !showsPrivateOriginal) {
        row.copy(message = PrivateTranslation.shown(message, privateTranslation))
    } else {
        row
    }
    val displayed = shownRow.message
    // A Bijou card stands on its own under the author's name (mockup B), not inside a bubble; its time sits under it.
    val isBijouCard = !message.isDeleted && message.kind == "bijou" && message.bijou != null
    val hasCard = !message.isDeleted && message.linkPreview?.webUrl != null || isBijouCard
    val showsAvatarColumn = isGroup && !row.isMine
    val style = MessageStyle.displayed(row.author?.let(MessageStyle::of), row.isMine, showOthersStyles).takeUnless { isBijouCard }
    val customText = style?.text?.color()
    val fill = if (isBijouCard) Color.Transparent else style?.bubble?.color() ?: if (row.isMine) palette.bubbleOutgoing else palette.bubbleIncoming
    val textColor = customText ?: if (row.isMine && !isBijouCard) palette.onBrand else MaterialTheme.colorScheme.onSurface
    val metaColor = customText ?: if (row.isMine && !isBijouCard) palette.onBrand else palette.secondaryText
    val family = style?.typeface?.family()
    // A link or file card, as on the iPhone: raised on others' bubbles, darker on mine, a tint of a custom style.
    val cardSurface = customText?.copy(alpha = 0.12f) ?: if (row.isMine) Color.Black.copy(alpha = 0.16f) else palette.cardOnIncoming
    val haptics = LocalHapticFeedback.current
    val expiredAudio = LocalVoicePlayback.current.expired
    val spokenVoice = displayed.voice?.let { v -> if (message.mediaId in expiredAudio) v.copy(audioExpired = true) else v }
    val density = LocalDensity.current
    val swipe = remember { BubbleSwipe() }
    val swipeDirections = buildSet {
        if (actions.onReply != null) add(BubbleSwipe.Direction.RIGHT)
        if (actions.onSavePhoto != null || actions.onReadBy != null) add(BubbleSwipe.Direction.LEFT)
    }
    // The drag outlives recompositions (a new BubbleActions each time): it calls the latest callbacks.
    val currentActions by rememberUpdatedState(actions)
    var swipeOffset by remember { mutableFloatStateOf(0f) }
    var armed by remember { mutableStateOf(false) }
    val shownOffset by animateFloatAsState(swipeOffset, label = "swipe")
    var pop by remember { mutableStateOf<ShownPop?>(null) }
    // `/traduire`: the original unfolded under the mark, per message.
    var showsOriginal by rememberSaveable(message.stableId) { mutableStateOf(false) }
    val original = displayed.translation?.original?.takeIf { !message.isDeleted }

    Row(
        Modifier.fillMaxWidth()
            .background(if (isHighlighted) palette.primary.copy(alpha = 0.15f) else Color.Transparent)
            .padding(horizontal = Spacing.m)
            .padding(top = if (position.startsRun) Spacing.betweenRuns else Spacing.inRun),
        verticalAlignment = Alignment.Bottom,
        // Only the bubble column is weighted: it gets all the width left by the side inset (two weighted
        // children would split it, capping every bubble at half the screen).
        horizontalArrangement = Arrangement.spacedBy(Spacing.s, if (row.isMine) Alignment.End else Alignment.Start),
    ) {
        if (row.isMine) Spacer(Modifier.width(Sizes.bubbleSideInset))
        if (showsAvatarColumn) {
            Box(Modifier.width(Sizes.bubbleAvatar).padding(bottom = 4.dp)) {
                if (position.endsRun) {
                    val photo = AvatarViewer.mediaId(row.author)
                    Box(if (photo != null) Modifier.clickable { actions.onOpenAvatar(photo) }.testTag("bubble.avatar") else Modifier) {
                        Avatar(row.author, Sizes.bubbleAvatar)
                        if (isKing) Text("👑", Modifier.align(Alignment.TopCenter).offset(y = (-10).dp), style = MaterialTheme.typography.labelSmall)
                    }
                }
            }
        }
        Column(
            Modifier.weight(1f, fill = false),
            horizontalAlignment = if (row.isMine) Alignment.End else Alignment.Start,
            verticalArrangement = Arrangement.spacedBy(Spacing.xxs),
        ) {
            if (showsAvatarColumn && position.startsRun) {
                // Nickname (member's colour), `@real name` (grey), then the title as a tag (#261). Wraps, never truncated.
                FlowRow(
                    Modifier.padding(start = Spacing.m),
                    horizontalArrangement = Arrangement.spacedBy(Spacing.xs),
                    itemVerticalAlignment = Alignment.CenterVertically,
                ) {
                    val pair = AuthorColor.pair(message.authorId)
                    val name = row.authorName
                    Text(
                        name?.primary ?: row.author?.displayName ?: "?", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold,
                        color = (if (dark) pair.dark else pair.light).color(),
                    )
                    name?.real?.let { Text(it, style = MaterialTheme.typography.labelMedium, color = palette.secondaryText) }
                    UserTag(row.author)
                    name?.title?.let { NameTag(it) }
                }
            }
            Box(contentAlignment = Alignment.CenterStart) {
                // Uncovered by the moving bubble: the reply arrow on the left, on the right the « Qui a lu » eye, or the
                // download arrow on a received photo the gesture saves.
                if (armed && swipeOffset > 0f || shownOffset > 8f) {
                    Icon(Icons.AutoMirrored.Filled.Reply, null, Modifier.alpha(if (armed) 1f else 0.5f), tint = palette.secondaryText)
                }
                if (armed && swipeOffset < 0f || shownOffset < -8f) {
                    Icon(
                        if (actions.onSavePhoto != null) MenuIcons.save else MenuIcons.readBy, null,
                        Modifier.align(Alignment.CenterEnd).alpha(if (armed) 1f else 0.5f), tint = palette.secondaryText,
                    )
                }
                Column(
                    Modifier
                        .offset { IntOffset(shownOffset.roundToInt(), 0) }
                        .alpha(if (isMenuTarget) 0f else 1f)
                        .clip(RoundedCornerShape(Radius.bubble))
                        .background(fill)
                        .then(
                            if (actions.onLongPress != null || actions.onDoubleTap != null) Modifier.combinedClickable(
                                onClick = {},
                                onLongClick = actions.onLongPress?.let { open ->
                                    {
                                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                                        open()
                                    }
                                },
                                onDoubleClick = actions.onDoubleTap?.let { react ->
                                    {
                                        haptics.performHapticFeedback(HapticFeedbackType.ContextClick)
                                        react()?.let { pop = ShownPop(System.nanoTime(), it) }
                                    }
                                },
                            ) else Modifier,
                        )
                        .then(
                            // One drag for both directions. Only a horizontal drag reaches it: a vertical one is the
                            // list's scroll (Compose gives the drag to whichever crosses its touch slop first).
                            if (swipeDirections.isNotEmpty()) Modifier.pointerInput(row.id, swipeDirections) {
                                var dx = 0f
                                detectHorizontalDragGestures(
                                    onDragStart = { dx = 0f },
                                    onDragEnd = {
                                        when (swipe.end()) {
                                            BubbleSwipe.Direction.RIGHT -> currentActions.onReply?.invoke()
                                            BubbleSwipe.Direction.LEFT -> (currentActions.onSavePhoto ?: currentActions.onReadBy)?.invoke()
                                            null -> {}
                                        }
                                        swipeOffset = 0f
                                        armed = false
                                    },
                                    onDragCancel = { swipe.end(); swipeOffset = 0f; armed = false },
                                ) { change, amount ->
                                    dx += amount
                                    val crossed = swipe.update(with(density) { dx.toDp().value.toDouble() }, 0.0, swipeDirections)
                                    if (crossed) haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    swipeOffset = with(density) { swipe.offset.dp.toPx() }
                                    armed = swipe.isArmed
                                    if (swipe.direction != null) change.consume()
                                }
                            } else Modifier,
                        )
                        .then(if (hasCard) Modifier.widthIn(max = maxCardWidth + Spacing.m * 2) else Modifier)
                        .padding(horizontal = if (isBijouCard) 0.dp else Spacing.m, vertical = if (isBijouCard) 0.dp else Spacing.s)
                        .testTag("bubble-${message.status.wire}")
                        .semantics(mergeDescendants = true) {
                            contentDescription = MessageText.accessibilityLabel(
                                row.authorText, row.isMine, message.createdAt, message.kind, displayed.body,
                                message.isDeleted, message.status, row.receipt, voice = spokenVoice, file = message.file, video = message.video,
                                animated = message.image?.animated == true,
                            ) + (displayed.translation?.takeIf { !message.isDeleted }?.let { t ->
                                ". " + t.label + if (original != null && showsOriginal) ". Original : $original" else ""
                            } ?: "") + (privateTranslation?.let { ". " + it.label } ?: "")
                            customActions = buildList {
                                if (message.status == DeliveryStatus.FAILED) add(CustomAccessibilityAction("Réessayer") { actions.onRetry(); true })
                                if (original != null) {
                                    add(CustomAccessibilityAction(if (showsOriginal) "Masquer l'original" else "Voir l'original") { showsOriginal = !showsOriginal; true })
                                }
                                if (privateTranslation != null) {
                                    add(
                                        CustomAccessibilityAction(
                                            if (showsPrivateOriginal) PrivateTranslation.SHOW_TRANSLATION else PrivateTranslation.SHOW_ORIGINAL,
                                        ) { showsPrivateOriginal = !showsPrivateOriginal; true },
                                    )
                                }
                                actions.onReply?.let { add(CustomAccessibilityAction("Répondre") { it(); true }) }
                                actions.onSavePhoto?.let { add(CustomAccessibilityAction(SavePhotos.SAVE_ACTION) { it(); true }) }
                                actions.onReadBy?.let { add(CustomAccessibilityAction("Qui a lu") { it(); true }) }
                                actions.onTapReply?.let { add(CustomAccessibilityAction("Voir le message cité") { it(); true }) }
                                actions.onLongPress?.let { add(CustomAccessibilityAction("Plus d'actions") { it(); true }) }
                            }
                        },
                    verticalArrangement = Arrangement.spacedBy(Spacing.xs),
                ) {
                    val reply = row.reply
                    if (reply != null && !message.isDeleted) {
                        ReplyQuote(reply, row.isMine, customText, if (actions.onTapReply != null) Modifier.clickable { actions.onTapReply.invoke() } else Modifier)
                    }
                    Content(shownRow, textColor, metaColor, cardSurface, palette.accent, mentionNames, family, upload, actions, playsAnimation, isSaved)
                    displayed.translation?.takeIf { !message.isDeleted }?.let { translation ->
                        TranslationMark(translation, showsOriginal, { showsOriginal = !showsOriginal }, metaColor, family, Modifier.align(Alignment.End))
                    }
                    privateTranslation?.let { translation ->
                        PrivateTranslationMark(
                            translation, showsPrivateOriginal, { showsPrivateOriginal = !showsPrivateOriginal }, metaColor, family,
                            Modifier.align(Alignment.End),
                        )
                    }
                    Row(
                        Modifier.align(Alignment.End).then(if (isBijouCard) Modifier.padding(end = Spacing.s) else Modifier), horizontalArrangement = Arrangement.spacedBy(Spacing.xs),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        val meta = MaterialTheme.typography.labelSmall.copy(color = metaColor, fontFamily = family)
                        if (message.viaAgent && !message.isDeleted) {
                            Text("✨ " + MessageText.viaAgentLabel(row.authorText, row.isMine), style = meta)
                        }
                        message.remindAt?.takeIf { !message.isDeleted }?.let { Text(MessageText.remindLabel(it), style = meta) }
                        if (message.editedAt != null && !message.isDeleted) Text("modifié", style = meta)
                        Text(DateLabels.time(message.createdAt), style = meta)
                        if (row.isMine) DeliveryState(message.status, row.receipt, metaColor, actions.onRetry)
                    }
                }
                pop?.let { shown ->
                    Box(Modifier.matchParentSize().offset { IntOffset(shownOffset.roundToInt(), 0) }, contentAlignment = Alignment.Center) {
                        ReactionPop(shown, onDone = { if (pop?.id == shown.id) pop = null })
                    }
                }
            }
            if (isTranslating && !message.isDeleted) {
                Text(
                    PrivateTranslation.IN_PROGRESS, Modifier.padding(horizontal = Spacing.m).testTag("bubble.translating"),
                    style = MaterialTheme.typography.labelSmall, color = palette.secondaryText,
                )
            }
            if (row.reactions.isNotEmpty()) {
                ReactionCapsules(row.reactions, me, { it.tapRemoves(row) }, actions.onToggleReaction, actions.onShowReactions)
            }
        }
        if (!row.isMine) Spacer(Modifier.width(Sizes.bubbleSideInset))
    }
}

/**
 * `/traduire` (2026-11-04): « 🌐 Traduit du français · Voir l'original » under the text; a tap shows the original in
 * grey under the mark (« Masquer l'original » folds it again). No original (a reader's translation): the label alone.
 */
@Composable
private fun TranslationMark(
    translation: TranslationDto, showsOriginal: Boolean, onToggle: () -> Unit, metaColor: Color, family: FontFamily?,
    modifier: Modifier = Modifier,
) {
    val original = translation.original
    Column(modifier, verticalArrangement = Arrangement.spacedBy(Spacing.xs)) {
        val meta = MaterialTheme.typography.labelSmall.copy(color = metaColor, fontFamily = family)
        Text(
            MessageText.translationLabel(translation, showsOriginal),
            style = meta,
            modifier = if (original != null) Modifier.clickable(onClick = onToggle).testTag("translation-toggle") else Modifier,
        )
        if (original != null && showsOriginal) {
            Text(original, color = metaColor, fontFamily = family, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.testTag("translation-original"))
        }
    }
}

/**
 * « Traduire » (2026-11-07): « 🌐 Traduit de l'anglais · Voir l'original » under my translation; a tap shows the
 * message as sent, and the line offers « Voir la traduction ». Same look as [TranslationMark].
 */
@Composable
private fun PrivateTranslationMark(
    translation: PrivateTranslationDto, showsOriginal: Boolean, onToggle: () -> Unit, metaColor: Color, family: FontFamily?,
    modifier: Modifier = Modifier,
) {
    Text(
        PrivateTranslation.label(translation, showsOriginal),
        style = MaterialTheme.typography.labelSmall.copy(color = metaColor, fontFamily = family),
        modifier = modifier.clickable(onClick = onToggle).testTag("privateTranslation-toggle"),
    )
}

@Composable
private fun Content(
    row: MessageRow, textColor: Color, metaColor: Color, cardSurface: Color, accent: Color, mentionNames: List<String>, family: FontFamily?,
    upload: UploadProgress?, actions: BubbleActions, playsAnimation: Boolean, isSaved: Boolean,
) {
    val message = row.message
    if (message.isDeleted) {
        Text("Message supprimé", color = metaColor, fontStyle = FontStyle.Italic, fontFamily = family)
        return
    }
    val image = message.image
    if (message.kind == "image" && image?.animated == true) {
        AnimatedBubbleImage(row, image, playsAnimation, upload?.fraction, actions, isSaved)
    } else if (message.kind == "image") {
        Box(Modifier.sizeIn(maxWidth = Sizes.thumbnailMaxWidth, maxHeight = Sizes.thumbnailMaxHeight).clip(RoundedCornerShape(Radius.thumbnail))) {
            val mediaId = message.mediaId
            val pending = row.pendingImage
            when {
                mediaId != null -> MediaImage(
                    mediaId, thumbnail = true,
                    Modifier.sizeIn(minWidth = 120.dp, minHeight = 90.dp).clickable { actions.onOpenImage(mediaId) }.testTag("bubble.photo"),
                    contentScale = ContentScale.Fit, contentDescription = "Photo, toucher pour agrandir",
                )
                pending != null -> PendingPhoto(pending, upload?.fraction)
                else -> Box(Modifier.size(200.dp, 150.dp).background(Bije.palette.placeholder))
            }
            if (isSaved && mediaId != null) SavedBadge(Modifier.align(Alignment.TopEnd).padding(6.dp))
        }
    }
    if (message.kind == "video") VideoBubble(row, upload, isSaved, actions.onOpenVideo)
    if (message.kind == "voice") {
        VoiceMessage(message, LocalVoicePlayback.current, textColor, metaColor, actions.onToggleVoice, actions.onSeekVoice)
    }
    if (message.kind == "file") {
        val mediaId = message.mediaId
        FileCard(
            message.file, textColor, family, isLoading = mediaId != null && mediaId in LocalOpeningFiles.current,
            onOpen = mediaId?.let { id -> { actions.onOpenFile(id, message.file) } }, onLongPress = actions.onLongPress,
            surface = cardSurface,
        )
    }
    if (message.kind == "poll") {
        message.poll?.let { PollCard(it, textColor, metaColor, family, actions) }
    }
    val bijou = message.bijou.takeIf { message.kind == "bijou" }
    if (bijou != null) BijouCard(bijou, row.authorText, row.isMine, actions.bijou)
    if (message.kind == "system") {
        Text(message.body, color = textColor, fontFamily = family)
    } else if (message.body.isNotEmpty() && (message.kind != "poll" || message.poll == null) && bijou == null) {
        // A poll or a Bijou card without its object (a server rolled back) shows its fallback text.
        MarkdownText(message.body, textColor, accent, row.isMine, mentionNames, family)
    }
    message.linkPreview?.takeIf { it.webUrl != null }?.let { LinkPreviewCard(it, textColor, family, actions.onLongPress, surface = cardSurface) }
}

/** An animated GIF or WebP (#13): its own size, the file playing or the JPEG thumbnail, « GIF » in a corner. */
@Composable
private fun AnimatedBubbleImage(row: MessageRow, image: ImageDto, playing: Boolean, uploadFraction: Double?, actions: BubbleActions, isSaved: Boolean) {
    val (width, height) = BubbleImageSize.fitted(image.width, image.height) ?: (200f to 150f)
    val base = LocalMediaBaseUrl.current
    val mediaId = row.message.mediaId
    val pendingGif = row.pendingGifId
    val pendingBytes = row.pendingImage
    Box(Modifier.size(width.dp, height.dp).clip(RoundedCornerShape(Radius.thumbnail)).background(Bije.palette.placeholder)) {
        when {
            mediaId != null -> Box(Modifier.fillMaxSize().clickable { actions.onOpenImage(mediaId) }.testTag("bubble.gif")) {
                // The JPEG thumbnail stays underneath: while the animated file loads, or when the slot changes, no blank bubble.
                MediaImage(
                    mediaId, thumbnail = true, Modifier.fillMaxSize(),
                    contentScale = ContentScale.Crop, contentDescription = GifText.BUBBLE_LABEL,
                )
                // No placeholder background on this layer: it would hide the thumbnail until the file is decoded.
                if (playing && base != null) {
                    coil3.compose.AsyncImage(
                        MediaAuth.url(base, mediaId, false), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop,
                    )
                }
            }
            pendingGif != null && base != null ->
                GifImage(MediaAuth.gifPreviewUrl(base, pendingGif), playing, Modifier.fillMaxSize(), key = "pending:${row.message.clientId}:$pendingGif")
            pendingBytes != null ->
                GifImage(pendingBytes, playing, Modifier.fillMaxSize(), key = "pending:${row.message.clientId}:${pendingBytes.size}")
        }
        if (mediaId == null && uploadFraction != null) {
            Box(Modifier.align(Alignment.Center)) { UploadRing(uploadFraction) }
        }
        GifBadge(Modifier.align(Alignment.BottomStart).padding(6.dp))
        if (isSaved && mediaId != null) SavedBadge(Modifier.align(Alignment.TopEnd).padding(6.dp))
    }
}

/** « GIF » in the bottom left corner of an animated picture (bubble, « Médias » grid); the label already says it. */
@Composable
fun GifBadge(modifier: Modifier = Modifier) = Text(
    GifText.BADGE, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold,
    modifier = modifier.background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(4.dp)).padding(horizontal = 5.dp, vertical = 1.dp)
        .clearAndSetSemantics {},
)

@Composable
fun BotTag() = NameTag("IA")

/** Next to the system account « bije_app » (#213), in place of « IA ». */
@Composable
fun SystemTag() = NameTag("Bije")

/** The tag after a name: « IA » for an AI, « Bije » for the system account, nothing for a person. */
@Composable
fun UserTag(user: UserRecord?) {
    when {
        user?.isBot == true -> BotTag()
        user?.isSystem == true -> SystemTag()
    }
}

/** A small brand-tinted tag: « IA » after a name, « Nouveau » after a public group's title. */
@Composable
fun NameTag(label: String, modifier: Modifier = Modifier) = Text(
    label, modifier.background(Bije.palette.secondary.copy(alpha = 0.18f), RoundedCornerShape(4.dp)).padding(horizontal = 4.dp),
    style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold,
)

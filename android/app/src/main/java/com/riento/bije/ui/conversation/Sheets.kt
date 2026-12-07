package com.riento.bije.ui.conversation

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Reply
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Done
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Translate
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.emoji2.emojipicker.EmojiPickerView
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.TranslationLanguage
import com.riento.bije.kit.presentation.MemberName
import com.riento.bije.kit.presentation.GifText
import com.riento.bije.kit.presentation.PhotoZoom
import com.riento.bije.kit.presentation.PrivateTranslation
import com.riento.bije.kit.presentation.ReactionDetails
import com.riento.bije.kit.presentation.ReactionSummary
import com.riento.bije.kit.presentation.ReadBy
import com.riento.bije.kit.session.SummaryOutcome
import com.riento.bije.kit.store.MemberRow
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.MediaImage
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import java.time.Instant

class MenuAction(val title: String, val icon: ImageVector, val destructive: Boolean = false, val perform: () -> Unit)

/**
 * The long-press menu, WhatsApp style (iPhone `MessageMenuOverlay`): the quick reactions (mine
 * outlined), « + » for any emoji, then the actions.
 */
@Composable
fun MessageMenu(
    quickEmojis: List<String>,
    myEmojis: Set<String>,
    actions: List<MenuAction>,
    onReact: ((String) -> Unit)?,
    onMoreEmoji: (() -> Unit)?,
    onDismiss: () -> Unit,
    preview: @Composable () -> Unit,
) {
    val palette = Bije.palette
    Dialog(onDismiss) {
        Column(Modifier.fillMaxWidth().testTag("messageMenu"), verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
            if (onReact != null) {
                Surface(shape = RoundedCornerShape(28.dp), tonalElevation = 3.dp, shadowElevation = 4.dp) {
                    Row(Modifier.padding(horizontal = Spacing.s, vertical = Spacing.xs), verticalAlignment = Alignment.CenterVertically) {
                        quickEmojis.forEach { emoji ->
                            Box(
                                Modifier.size(44.dp).background(if (emoji in myEmojis) palette.placeholder else Color.Transparent, CircleShape)
                                    .clickable { onReact(emoji); onDismiss() }.semantics { contentDescription = "Réagir $emoji" },
                                contentAlignment = Alignment.Center,
                            ) { Text(emoji, fontSize = 26.sp) }
                        }
                        if (onMoreEmoji != null) {
                            IconButton({ onMoreEmoji() }, Modifier.semantics { contentDescription = "Autre emoji" }) { Icon(Icons.Filled.Add, null) }
                        }
                    }
                }
            }
            Box(Modifier.heightIn(max = 320.dp).verticalScroll(rememberScrollState())) { preview() }
            if (actions.isNotEmpty()) {
                Surface(shape = RoundedCornerShape(14.dp), tonalElevation = 3.dp, shadowElevation = 4.dp, modifier = Modifier.fillMaxWidth(0.7f)) {
                    Column {
                        actions.forEach { action ->
                            Row(
                                Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).clickable { onDismiss(); action.perform() }
                                    .padding(horizontal = Spacing.l).testTag("messageMenu.${action.title}"),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                val color = if (action.destructive) palette.failure else MaterialTheme.colorScheme.onSurface
                                Text(action.title, Modifier.weight(1f), color = color)
                                Icon(action.icon, null, tint = color)
                            }
                        }
                    }
                }
            }
        }
    }
}

object MenuIcons {
    val reply = Icons.AutoMirrored.Filled.Reply
    val copy = Icons.Filled.ContentCopy
    val edit = Icons.Filled.Edit
    val delete = Icons.Filled.Delete
    val retry = Icons.Filled.Refresh
    val save = Icons.Filled.Download
    val readBy = Icons.Filled.Visibility
    val closePoll = Icons.Filled.Done
    val translate = Icons.Filled.Translate
}

/**
 * « Traduire en… » (2026-11-07): the server's languages, in its order; null while the list loads. A tap translates the
 * message into that language, for me alone.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TranslationLanguageSheet(languages: List<TranslationLanguage>?, onPick: (TranslationLanguage) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismiss, modifier = Modifier.testTag("translation.languages")) {
        Column(Modifier.fillMaxWidth().padding(bottom = Spacing.xl)) {
            Text(
                PrivateTranslation.PICK_LANGUAGE, Modifier.padding(horizontal = Spacing.l, vertical = Spacing.s),
                style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold,
            )
            if (languages == null) {
                Box(Modifier.fillMaxWidth().padding(Spacing.l), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            } else {
                LazyColumn {
                    items(languages, key = { it.code }) { language ->
                        Text(
                            language.name.replaceFirstChar { it.titlecase(java.util.Locale.FRENCH) },
                            Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget)
                                .clickable { onDismiss(); onPick(language) }
                                .padding(horizontal = Spacing.l, vertical = Spacing.m)
                                .testTag("translation.language.${language.code}"),
                        )
                    }
                }
            }
        }
    }
}

/** Any emoji (androidx emoji picker), for a reaction. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EmojiPickerSheet(onPick: (String) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        AndroidView(
            factory = { context ->
                EmojiPickerView(context).apply { setOnEmojiPickedListener { onPick(it.emoji) } }
            },
            modifier = Modifier.fillMaxWidth().height(420.dp),
        )
    }
}

/** « Réactions »: who reacted with what; a tap on one of mine removes it (iPhone `ReactionsSheet`). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReactionsSheet(
    reactions: List<ReactionSummary>,
    me: String,
    onRemove: (String) -> Unit,
    /** Current members' names in this conversation (#261); someone who left keeps the real name. */
    names: Map<String, MemberName> = emptyMap(),
    onDismiss: () -> Unit,
) {
    var filter by remember { mutableStateOf<String?>(null) }
    ModalBottomSheet(onDismiss) {
        Column(Modifier.fillMaxWidth().padding(bottom = Spacing.xl)) {
            Text("Réactions", Modifier.padding(horizontal = Spacing.l), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            LazyRow(Modifier.padding(Spacing.s), horizontalArrangement = Arrangement.spacedBy(Spacing.xs)) {
                items(ReactionDetails.filters(reactions), key = { it.id }) { f ->
                    FilterChip(filter == f.emoji, { filter = f.emoji }, { Text(f.label) })
                }
            }
            LazyColumn {
                items(ReactionDetails.entries(reactions, me, filter), key = { it.id }) { entry ->
                    Row(
                        Modifier.fillMaxWidth().then(if (entry.isMine) Modifier.clickable { onRemove(entry.emoji); onDismiss() } else Modifier)
                            .padding(horizontal = Spacing.l, vertical = Spacing.s),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                    ) {
                        Avatar(entry.user, 36.dp)
                        Column(Modifier.weight(1f)) {
                            Text(if (entry.isMine) "Toi" else names[entry.userId]?.text ?: entry.user?.displayName ?: "?")
                            if (entry.isMine) Text("Touche pour retirer", style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText)
                        }
                        Text(entry.emoji, fontSize = 24.sp)
                    }
                }
            }
        }
    }
}

/**
 * « Qui a lu » (spec 2026-10-14-read-by-design.md): who of the message's audience read it, then who has not
 * yet, an empty section hidden. Same look as [ReactionsSheet]; the caller passes lists kept live.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReadBySheet(readBy: ReadBy, me: String, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismiss) {
        Column(Modifier.fillMaxWidth().padding(bottom = Spacing.xl).testTag("readBy")) {
            Text("Qui a lu", Modifier.padding(horizontal = Spacing.l), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            if (readBy.isEmpty) {
                Text(
                    "Personne d'autre n'était dans la conversation quand ce message a été envoyé.",
                    Modifier.padding(horizontal = Spacing.l, vertical = Spacing.m), color = Bije.palette.secondaryText,
                )
            }
            LazyColumn {
                readBySection("Lu", readBy.read, me)
                readBySection("Pas encore lu", readBy.unread, me)
            }
        }
    }
}

private fun LazyListScope.readBySection(title: String, members: List<MemberRow>, me: String) {
    if (members.isEmpty()) return
    item(key = "section:$title") { SectionHeader("$title (${members.size})") }
    // Keyed by person: someone who reads it moves from one section to the other.
    items(members, key = { it.id }) { member ->
        Row(
            Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
        ) {
            Avatar(member.user, 36.dp)
            Text(if (member.id == me) "Toi" else member.name.text)
        }
    }
}

/**
 * A photo full screen: pinch to zoom where the fingers are, kept when they lift, one finger pans the zoomed
 * photo, double tap to zoom on a point or back (#151, [PhotoZoom]); back or ✕ to close, « Enregistrer la photo »
 * (#93). [date]: the message's, for the saved file's name; null for a profile photo. [image]: an animated GIF or
 * WebP plays here and is saved with its own type (#13).
 */
@Composable
fun PhotoViewer(mediaId: String, date: Instant?, image: ImageDto? = null, onDismiss: () -> Unit) {
    val savePhoto = rememberPhotoSaver()
    var zoom by remember { mutableStateOf(PhotoZoom(0.0, 0.0)) }
    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black).testTag("photoViewer")) {
            MediaImage(
                mediaId, thumbnail = false,
                Modifier.fillMaxSize()
                    .onSizeChanged { zoom = zoom.resized(it.width.toDouble(), it.height.toDouble(), zoom.photoWidth, zoom.photoHeight) }
                    .pointerInput(Unit) {
                        detectTapGestures(onDoubleTap = { zoom = zoom.doubleTapped(it.x.toDouble(), it.y.toDouble()) })
                    }
                    .pointerInput(Unit) {
                        detectTransformGestures { centroid, pan, factor, _ ->
                            zoom = zoom.transformed(centroid.x.toDouble(), centroid.y.toDouble(), pan.x.toDouble(), pan.y.toDouble(), factor.toDouble())
                        }
                    }
                    .graphicsLayer {
                        scaleX = zoom.scale.toFloat(); scaleY = zoom.scale.toFloat()
                        translationX = zoom.offsetX.toFloat(); translationY = zoom.offsetY.toFloat()
                    },
                contentScale = ContentScale.Fit, contentDescription = if (image?.animated == true) GifText.BADGE else "Photo",
                onImageSize = { width, height -> zoom = zoom.resized(zoom.viewWidth, zoom.viewHeight, width.toDouble(), height.toDouble()) },
            )
            IconButton({ savePhoto(mediaId, date, image?.mime) }, colors = viewerButtonColors, modifier = Modifier.align(Alignment.TopStart).systemBarsPadding().padding(Spacing.s).testTag("photoViewer.save").semantics { contentDescription = "Enregistrer la photo" }) {
                Icon(MenuIcons.save, null, tint = Color.White)
            }
            IconButton(onDismiss, colors = viewerButtonColors, modifier = Modifier.align(Alignment.TopEnd).systemBarsPadding().padding(Spacing.s).semantics { contentDescription = "Fermer" }) {
                Icon(Icons.Filled.Close, null, tint = Color.White)
            }
        }
    }
}

/** White icons on a dark disc: readable on a light photo as on the black background. */
private val viewerButtonColors @Composable get() =
    IconButtonDefaults.iconButtonColors(containerColor = Color.Black.copy(alpha = 0.6f), contentColor = Color.White)

/** « Ce que tu as raté »: the AI summary of my unread messages, private (iPhone `SummarySheet`). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SummarySheet(unreadCount: Long, outcome: SummaryOutcome?, onRetry: () -> Unit, onDismiss: () -> Unit) {
    val palette = Bije.palette
    ModalBottomSheet(onDismiss) {
        Column(
            Modifier.fillMaxWidth().padding(horizontal = Spacing.l).padding(bottom = Spacing.xl).verticalScroll(rememberScrollState()).testTag("summary"),
            verticalArrangement = Arrangement.spacedBy(Spacing.m),
        ) {
            Text("Ce que tu as raté", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            when (outcome) {
                null -> Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
                    CircularProgressIndicator()
                    Text("Résumé de $unreadCount messages non lus…", fontWeight = FontWeight.SemiBold)
                    Text("Ça peut prendre jusqu'à une minute.", color = palette.secondaryText)
                }
                is SummaryOutcome.Summary -> {
                    Text("${outcome.response.unreadCount} messages non lus", color = palette.secondaryText, style = MaterialTheme.typography.labelMedium)
                    MarkdownText(outcome.response.summary, MaterialTheme.colorScheme.onSurface, palette.accent, false, emptyList())
                    Text("Visible uniquement par toi.", color = palette.secondaryText, style = MaterialTheme.typography.bodySmall)
                }
                SummaryOutcome.AiOffline -> Problem("L'IA est hors ligne", "La messagerie fonctionne, réessaie le résumé plus tard.", onRetry)
                SummaryOutcome.TimedOut -> Problem("L'IA a mis trop de temps", "Le modèle est peut-être en train de démarrer.", onRetry)
                SummaryOutcome.NothingToSummarize -> Problem("Rien à résumer", "Tu as tout lu.", null)
                is SummaryOutcome.Failed -> Problem("Résumé impossible", outcome.message, onRetry)
            }
        }
    }
}

@Composable
private fun Problem(title: String, message: String, onRetry: (() -> Unit)?) {
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
        Text(title, fontWeight = FontWeight.SemiBold)
        Text(message, color = Bije.palette.secondaryText, textAlign = TextAlign.Center)
        if (onRetry != null) androidx.compose.material3.TextButton(onRetry) { Text("Réessayer") }
    }
}

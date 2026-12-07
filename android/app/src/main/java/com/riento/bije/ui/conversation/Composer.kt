package com.riento.bije.ui.conversation

import android.content.ClipData
import android.net.Uri
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.content.MediaType
import androidx.compose.foundation.content.ReceiveContentListener
import androidx.compose.foundation.content.TransferableContent
import androidx.compose.foundation.content.consume
import androidx.compose.foundation.content.contentReceiver
import androidx.compose.foundation.content.hasMediaType
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AlternateEmail
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.riento.bije.kit.model.BotUser
import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.kit.presentation.EmojiComposer
import com.riento.bije.kit.presentation.GifText
import com.riento.bije.kit.presentation.ImagePaste
import com.riento.bije.kit.presentation.MarkdownDocument
import com.riento.bije.kit.presentation.MentionComposer
import com.riento.bije.kit.presentation.MessageStyle
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Radius
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.flow.drop

/** « Réponse à Léa » / « Modifier le message » strip above the composer. */
@Composable
fun ComposerContextBar(title: String, text: String, onCancel: () -> Unit) {
    val palette = Bije.palette
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(start = Spacing.l), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(3.dp).heightIn(min = 32.dp).background(palette.primary, RoundedCornerShape(2.dp)))
        Column(Modifier.weight(1f).padding(start = Spacing.s)) {
            Text(title, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = palette.primary)
            Text(text, style = MaterialTheme.typography.bodySmall, color = palette.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        IconButton(onCancel, Modifier.semantics { contentDescription = "Annuler" }) { Icon(Icons.Filled.Cancel, null, tint = palette.secondaryText) }
    }
}

/** People first, then the AI personas folded under one « IA (n) » row ([MentionComposer.menu]). */
@Composable
fun MentionSuggestions(
    menu: MentionComposer.Menu,
    botNames: Set<String> = setOf(BotUser.DISPLAY_NAME),
    nicknames: Map<String, String> = emptyMap(),
    onPick: (String) -> Unit,
) {
    var aiUnfolded by remember { mutableStateOf(false) }
    // Every match is listed; past VISIBLE_SUGGESTIONS rows the list scrolls.
    Column(
        Modifier.fillMaxWidth()
            .heightIn(max = Sizes.minTapTarget * MentionComposer.VISIBLE_SUGGESTIONS)
            .verticalScroll(rememberScrollState()),
    ) {
        menu.rows.forEach { MentionRow(it, it in botNames, onPick, nickname = nicknames[it]) }
        if (menu.folded.isNotEmpty()) {
            val label = "IA (${menu.folded.size})"
            Row(
                Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).clickable { aiUnfolded = !aiUnfolded }.padding(horizontal = Spacing.l)
                    .semantics(mergeDescendants = true) {
                        contentDescription = label
                        stateDescription = if (aiUnfolded) "dépliées" else "repliées"
                    },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
            ) {
                Icon(Icons.Filled.AutoAwesome, null, tint = Bije.palette.accent)
                Text(label, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(if (aiUnfolded) "▾" else "▸", color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (aiUnfolded) menu.folded.forEach { MentionRow(it, true, onPick, Modifier.padding(start = Spacing.l)) }
        }
    }
}

@Composable
private fun MentionRow(name: String, isBot: Boolean, onPick: (String) -> Unit, modifier: Modifier = Modifier, nickname: String? = null) {
    Row(
        modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).clickable { onPick(name) }.padding(horizontal = Spacing.l)
            .semantics(mergeDescendants = true) { contentDescription = "Mentionner ${nickname?.let { "$it @$name" } ?: name}" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
    ) {
        Icon(if (isBot) Icons.Filled.AutoAwesome else Icons.Filled.AlternateEmail, null, tint = Bije.palette.accent)
        // A nickname first, the real name the mention writes under it (#261).
        if (nickname != null) {
            Column {
                Text(nickname)
                Text("@$name", style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText)
            }
        } else {
            Text(name)
        }
    }
}

/** The « :nom » list (#160): each row is the emoji and its `:code:`; the first one, highlighted, is the best match. */
@Composable
fun EmojiSuggestions(suggestions: List<EmojiComposer.Suggestion>, onPick: (EmojiComposer.Suggestion) -> Unit) {
    val palette = Bije.palette
    Column(Modifier.fillMaxWidth().testTag("composer.emojiSuggestions")) {
        suggestions.forEachIndexed { index, suggestion ->
            Row(
                Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget)
                    .then(if (index == 0) Modifier.background(MaterialTheme.colorScheme.secondaryContainer) else Modifier)
                    .clickable { onPick(suggestion) }.padding(horizontal = Spacing.l)
                    .testTag("composer.emoji.${suggestion.code}")
                    .semantics(mergeDescendants = true) { contentDescription = "Insérer :${suggestion.code}:" },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
            ) {
                Text(suggestion.emoji, style = MaterialTheme.typography.titleLarge)
                Text(":${suggestion.code}:", color = palette.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** The « / » list (#267): `/nom` in bold and its usage in grey, the description below; the first row is highlighted. */
@Composable
fun SlashCommandSuggestions(commands: List<SlashCommand>, onPick: (SlashCommand) -> Unit) {
    val palette = Bije.palette
    Column(Modifier.fillMaxWidth().testTag("composer.slashSuggestions")) {
        commands.forEachIndexed { index, command ->
            Column(
                Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget)
                    .then(if (index == 0) Modifier.background(MaterialTheme.colorScheme.secondaryContainer) else Modifier)
                    .clickable { onPick(command) }.padding(horizontal = Spacing.l, vertical = Spacing.s)
                    .testTag("composer.slash.${command.name}")
                    .semantics(mergeDescendants = true) { contentDescription = "/${command.name} ${command.usage}, ${command.description}" },
                verticalArrangement = Arrangement.Center,
            ) {
                Row(horizontalArrangement = Arrangement.spacedBy(Spacing.s), verticalAlignment = Alignment.CenterVertically) {
                    Text("/${command.name}", style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold)
                    if (command.usage.isNotEmpty()) {
                        Text(command.usage, style = MaterialTheme.typography.bodyMedium, color = palette.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                if (command.description.isNotEmpty()) {
                    Text(command.description, style = MaterialTheme.typography.bodySmall, color = palette.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

/** « Aperçu » strip while the draft has Markdown: the draft drawn as my bubble will draw it. */
@Composable
fun ComposerPreviewBar(text: String, style: MessageStyle?, mentionNames: List<String>) {
    val palette = Bije.palette
    Column(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs).testTag("composer.preview")) {
        Text("Aperçu", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = palette.primary)
        Box(Modifier.fillMaxWidth().heightIn(max = 104.dp).verticalScroll(rememberScrollState()), contentAlignment = Alignment.CenterEnd) {
            Box(
                Modifier.background(style?.bubble?.color() ?: palette.bubbleOutgoing, RoundedCornerShape(Radius.bubble))
                    .padding(horizontal = Spacing.m, vertical = Spacing.s),
            ) {
                MarkdownText(text, style?.text?.color() ?: palette.onBrand, palette.accent, true, mentionNames, style?.typeface?.family())
            }
        }
    }
}

/**
 * The text field and its buttons (iPhone `ComposerView`). « + » offers a photo, a video or a file; the one chosen
 * waits above the field until « Envoyer » (a video once prepared). A pasted image without text is staged as the photo to send
 * ([ImagePaste]); anything else pastes as text.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun Composer(
    draft: TextFieldState,
    isEditing: Boolean,
    enabled: Boolean,
    focusRequest: Int,
    onTyping: () -> Unit,
    onSend: () -> Unit,
    /** « Photos et vidéos »: the system's picker, images and videos (2026-11-12). */
    onPickPhoto: () -> Unit,
    onTakePhoto: (() -> Unit)?,
    /** « Filmer une vidéo »; null without a camera. */
    onRecordVideo: (() -> Unit)? = null,
    /** The video chosen, compressing (« Préparation… », « Envoyer » off) then ready. */
    pendingVideo: PendingVideo? = null,
    onRemoveVideo: () -> Unit = {},
    onPasteImage: (Uri) -> Unit,
    pendingPhoto: Uri? = null,
    onRemovePhoto: () -> Unit = {},
    /** Files: « Choisir un fichier » in the « + » menu, and the file chosen (one item waits at a time). */
    onPickFile: () -> Unit = {},
    onCreatePoll: () -> Unit = {},
    /** « Bijou » in the « + » menu: an event made from this conversation; null hides it (a Bijou's own discussion). */
    onCreateBijou: (() -> Unit)? = null,
    /** « GIF » in the « + » menu (#13). */
    onPickGif: () -> Unit = {},
    pendingFile: PendingFile? = null,
    onRemoveFile: () -> Unit = {},
    /** Voice messages (#14): the take under way (its bar replaces the field) and the microphone button. */
    voice: VoiceTakeState = VoiceTakeState(),
    onStartVoice: (() -> Unit)? = null,
    onDiscardVoice: () -> Unit = {},
    onPauseVoice: () -> Unit = {},
    onListenVoice: () -> Unit = {},
    onSendVoice: () -> Unit = {},
) {
    val palette = Bije.palette
    var attachMenu by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(focusRequest) { if (focusRequest > 0) runCatching { focus.requestFocus() } }
    LaunchedEffect(draft) { snapshotFlow { draft.text.toString() }.drop(1).collect { if (it.isNotBlank()) onTyping() } }
    val receiver = remember(onPasteImage) {
        ReceiveContentListener { content: TransferableContent ->
            val hasImage = content.hasMediaType(MediaType.Image)
            val hasText = content.hasMediaType(MediaType.Text)
            if (!ImagePaste.sendsImage(hasImageFiles = false, hasImageData = hasImage, hasText = hasText)) return@ReceiveContentListener content
            content.consume { item: ClipData.Item ->
                val uri = item.uri
                if (uri != null) onPasteImage(uri)
                uri != null
            }
        }
    }
    Column {
        if (voice.phase != VoiceTakeState.Phase.IDLE) {
            VoiceRecordingBar(voice, onDiscardVoice, onPauseVoice, onListenVoice, onSendVoice)
        } else {
            pendingPhoto?.let { PendingPhotoBar(it, onRemovePhoto) }
            pendingFile?.let { PendingFileBar(it, onRemoveFile) }
            pendingVideo?.let { PendingVideoBar(it, onRemoveVideo) }
            Row(
                Modifier.fillMaxWidth().padding(horizontal = Spacing.xs, vertical = Spacing.xs),
                verticalAlignment = Alignment.Bottom,
            ) {
                if (!isEditing) {
                    Box {
                        IconButton({ attachMenu = true }, Modifier.testTag("composer.photo").semantics { contentDescription = "Joindre une photo, une vidéo ou un fichier" }, enabled = enabled) {
                            Icon(Icons.Filled.Add, null, tint = palette.accent)
                        }
                        DropdownMenu(attachMenu, { attachMenu = false }) {
                            onTakePhoto?.let { DropdownMenuItem({ Text("Prendre une photo") }, { attachMenu = false; it() }, Modifier.testTag("composer.attach.camera")) }
                            onRecordVideo?.let { DropdownMenuItem({ Text("Filmer une vidéo") }, { attachMenu = false; it() }, Modifier.testTag("composer.attach.video")) }
                            DropdownMenuItem({ Text("Photos et vidéos") }, { attachMenu = false; onPickPhoto() }, Modifier.testTag("composer.attach.library"))
                            DropdownMenuItem({ Text(GifText.MENU_ITEM) }, { attachMenu = false; onPickGif() }, Modifier.testTag("composer.attach.gif"))
                            DropdownMenuItem({ Text("Choisir un fichier") }, { attachMenu = false; onPickFile() }, Modifier.testTag("composer.attach.file"))
                            DropdownMenuItem({ Text("Sondage") }, { attachMenu = false; onCreatePoll() }, Modifier.testTag("composer.attach.poll"))
                            onCreateBijou?.let { DropdownMenuItem({ Text("Bijou") }, { attachMenu = false; it() }, Modifier.testTag("composer.attach.bijou")) }
                        }
                    }
                }
                BasicTextField(
                    draft,
                    Modifier.weight(1f).heightIn(min = 40.dp).focusRequester(focus).contentReceiver(receiver).testTag("composer.text")
                        .background(palette.bubbleIncoming, RoundedCornerShape(Radius.field))
                        .padding(horizontal = Spacing.m, vertical = 10.dp),
                    enabled = enabled,
                    textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface),
                    cursorBrush = SolidColor(palette.primary),
                    lineLimits = TextFieldLineLimits.MultiLine(maxHeightInLines = 6),
                    decorator = { field ->
                        Box(contentAlignment = Alignment.CenterStart) {
                            if (draft.text.isEmpty()) Text("Message", color = palette.secondaryText, style = MaterialTheme.typography.bodyLarge)
                            field()
                        }
                    },
                )
                val hasAttachment = pendingPhoto != null || pendingFile != null || pendingVideo != null
                // A video still being prepared cannot leave yet.
                val canSend = enabled && pendingVideo?.isReady != false && (hasAttachment || draft.text.isNotBlank())
                if (onStartVoice != null && !isEditing && !hasAttachment && draft.text.isBlank()) {
                    IconButton(onStartVoice, Modifier.testTag("composer.mic").semantics { contentDescription = "Enregistrer un vocal" }, enabled = enabled) {
                        Box(Modifier.size(34.dp).background(if (enabled) palette.primary else palette.placeholder, RoundedCornerShape(17.dp)), contentAlignment = Alignment.Center) {
                            Icon(Icons.Filled.Mic, null, Modifier.size(18.dp), tint = palette.onBrand)
                        }
                    }
                } else {
                    IconButton(onSend, Modifier.testTag("composer.send").semantics { contentDescription = if (isEditing) "Enregistrer" else "Envoyer" }, enabled = canSend || (isEditing && enabled)) {
                        Box(Modifier.size(34.dp).background(if (canSend || isEditing) palette.primary else palette.placeholder, RoundedCornerShape(17.dp)), contentAlignment = Alignment.Center) {
                            Icon(if (isEditing) Icons.Filled.Check else Icons.AutoMirrored.Filled.Send, null, Modifier.size(18.dp), tint = palette.onBrand)
                        }
                    }
                }
            }
        }
    }
}

/** The photo chosen but not sent yet: a thumbnail with a ✕ to drop it, above the field. */
@Composable
fun PendingPhotoBar(uri: Uri, onRemove: () -> Unit) {
    Box(Modifier.padding(start = Spacing.l, top = Spacing.m, bottom = Spacing.xs).testTag("composer.pendingPhoto")) {
        AsyncImage(
            model = uri,
            contentDescription = "Photo à envoyer",
            modifier = Modifier.size(96.dp).clip(RoundedCornerShape(Radius.bubble)),
            contentScale = ContentScale.Crop,
        )
        Box(
            Modifier.align(Alignment.TopEnd).offset(x = 12.dp, y = (-12).dp).size(Sizes.minTapTarget)
                .clickable(onClick = onRemove).testTag("composer.pendingPhoto.remove")
                .semantics { contentDescription = "Retirer la photo" },
            contentAlignment = Alignment.Center,
        ) {
            Box(Modifier.size(26.dp).background(Color.Black.copy(alpha = 0.65f), CircleShape), contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Close, null, Modifier.size(16.dp), tint = Color.White)
            }
        }
    }
}

/** Whether the draft needs the « Aperçu » strip. */
fun needsPreview(text: String) = text.isNotBlank() && MarkdownDocument.cached(text).hasFormatting

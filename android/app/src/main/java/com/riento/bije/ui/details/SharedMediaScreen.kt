package com.riento.bije.ui.details

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.PrimaryTabRow
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Tab
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.BijeApplication
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.SharedTab
import com.riento.bije.kit.model.webUrl
import com.riento.bije.kit.presentation.FileAttachment
import com.riento.bije.kit.presentation.MarkdownDocument
import com.riento.bije.kit.presentation.SavePhotos
import com.riento.bije.kit.presentation.SavedPhoto
import com.riento.bije.kit.presentation.SavedPhotoError
import com.riento.bije.kit.presentation.SharedItems
import com.riento.bije.kit.presentation.SharedList
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.observeSavedMedia
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.LocalMediaBaseUrl
import com.riento.bije.ui.components.MediaImage
import com.riento.bije.ui.conversation.FileOpener
import com.riento.bije.ui.conversation.GifBadge
import com.riento.bije.ui.conversation.PhotoSaver
import com.riento.bije.ui.conversation.PhotoViewer
import com.riento.bije.ui.conversation.SavedBadge
import com.riento.bije.ui.conversation.VideoDurationPill
import com.riento.bije.ui.conversation.VideoPlayMark
import com.riento.bije.ui.conversation.VideoPlayerDialog
import com.riento.bije.ui.conversation.rememberFileOpener
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * « Médias, liens et fichiers » of a conversation (spec 2026-10-20-media-links-files-design.md): three tabs read
 * from the server, page after page, newest first. « Sélectionner » then « Enregistrer » (photos to the gallery,
 * files to « Téléchargements ») or « Copier » (links, one per line).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SharedMediaScreen(live: LiveSession, conversationId: String, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val baseUrl = LocalMediaBaseUrl.current
    val uriHandler = LocalUriHandler.current
    var tab by rememberSaveable { mutableStateOf(SharedTab.MEDIA) }
    // Kept while the screen lives: a tab shown again keeps its pages.
    val lists = remember { mutableStateMapOf<SharedTab, SharedList>() }
    val names = remember { mutableStateMapOf<String, String>() }
    val saved by remember { live.store.observeSavedMedia() }.collectAsStateWithLifecycle(emptySet())
    /** The chosen message ids while selecting, null otherwise. */
    var selection by remember { mutableStateOf<Set<String>?>(null) }
    var saving by remember { mutableStateOf(false) }
    var viewer by remember { mutableStateOf<MessageDto?>(null) }
    var waiting by remember { mutableStateOf<Pair<SharedTab, List<MessageDto>>?>(null) }
    val fileOpener = rememberFileOpener()
    val list = lists[tab] ?: SharedList()

    /** The next page of [t]; after a failure only [retry] asks again. */
    fun load(t: SharedTab, retry: Boolean = false) {
        val current = lists[t] ?: SharedList()
        if (current.loading || current.end || (current.error != null && !retry)) return
        lists[t] = current.started()
        scope.launch {
            try {
                val page = live.shared(conversationId, t, current.before)
                // Names from the store: someone who left the group keeps theirs.
                val unknown = page.messages.map { it.authorId }.distinct().filter { it !in names }
                if (unknown.isNotEmpty()) {
                    val found = withContext(Dispatchers.IO) { unknown.associateWith { id -> runCatching { live.store.user(id)?.displayName }.getOrNull() } }
                    found.forEach { (id, name) -> names[id] = name ?: "?" }
                }
                lists[t] = (lists[t] ?: current).appending(page)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                lists[t] = (lists[t] ?: current).failed(UserFacingError.message(e))
            }
        }
    }
    fun author(id: String) = if (id == live.me) "Toi" else names[id] ?: "?"
    LaunchedEffect(tab) { if (lists[tab] == null) load(tab) }
    BackHandler(selection != null) { selection = null }

    /** Photos to the gallery (`Pictures/Bije`), files to « Téléchargements », one after the other; each one saved is marked. */
    fun save(t: SharedTab, items: List<MessageDto>) {
        val base = baseUrl ?: return
        saving = true
        scope.launch {
            val services = (context.applicationContext as BijeApplication).services
            val generation = live.store.generation
            var done = 0
            for (message in items) {
                val mediaId = message.mediaId ?: continue
                try {
                    if (t == SharedTab.MEDIA && message.kind == "video") {
                        // A video goes to « Téléchargements », as from its player.
                        val local = FileOpener.cachedFile(context, mediaId, "video.mp4")
                        if (!local.exists()) services.downloadMedia(base, mediaId, local)
                        withContext(Dispatchers.IO) { FileOpener.saveToDownloads(context, local, "video/mp4") }
                    } else if (t == SharedTab.MEDIA) {
                        val mime = message.image?.mime ?: "image/jpeg"
                        val bytes = services.mediaBytes(base, mediaId)
                        withContext(Dispatchers.IO) { PhotoSaver.insert(context, bytes, SavedPhoto.fileName(message.createdAt, mime = mime), mime) }
                    } else {
                        val file = message.file
                        val local = FileOpener.cachedFile(context, mediaId, file?.name)
                        if (!local.exists() || (file != null && local.length() != file.size)) services.downloadMedia(base, mediaId, local)
                        withContext(Dispatchers.IO) { FileOpener.saveToDownloads(context, local, FileOpener.viewType(file?.mime, local.name)) }
                    }
                    done++
                    withContext(Dispatchers.IO) { runCatching { live.store.markSaved(mediaId, generation = generation) } }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // Counted as not saved: the feedback says how many went.
                }
            }
            saving = false
            selection = null
            val videos = if (t == SharedTab.MEDIA) items.count { it.kind == "video" } else 0
            Toast.makeText(context, SharedItems.savedFeedback(t, done, items.size, videos), Toast.LENGTH_LONG).show()
        }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val pending = waiting
        waiting = null
        if (pending == null) return@rememberLauncherForActivityResult
        if (granted) save(pending.first, pending.second)
        else Toast.makeText(context, UserFacingError.message(SavedPhotoError.StorageDenied), Toast.LENGTH_LONG).show()
    }
    fun act() {
        val chosen = list.messages.filter { it.id in selection.orEmpty() }
        if (chosen.isEmpty()) return
        if (tab == SharedTab.LINKS) {
            val urls = chosen.mapNotNull(SharedItems::link)
            context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Bije", SharedItems.copiedText(urls)))
            // Android 13 and later confirm a copy themselves.
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) Toast.makeText(context, SharedItems.copiedFeedback(urls.size), Toast.LENGTH_SHORT).show()
            selection = null
        } else if (PhotoSaver.needsPermission(context)) {
            waiting = tab to chosen
            permission.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
        } else {
            save(tab, chosen)
        }
    }

    Scaffold(
        topBar = {
            BackBar(SharedItems.TITLE, onBack) {
                if (!list.isEmpty) TextButton({ selection = if (selection == null) emptySet() else null }, Modifier.testTag("shared.select")) {
                    Text(if (selection == null) SharedItems.SELECT else SharedItems.CANCEL)
                }
            }
        },
        bottomBar = {
            selection?.let { chosen ->
                SelectionBar(chosen.size, if (tab == SharedTab.LINKS) SharedItems.COPY else SharedItems.SAVE, enabled = chosen.isNotEmpty() && !saving, busy = saving, onAct = ::act)
            }
        },
    ) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().testTag("shared")) {
            PrimaryTabRow(tab.ordinal) {
                SharedTab.entries.forEach { t ->
                    Tab(
                        t == tab, { if (t != tab) { tab = t; selection = null } }, Modifier.testTag("shared.tab.${t.wire}"),
                        text = { Text(SharedItems.title(t)) },
                    )
                }
            }
            SharedTabContent(
                tab, list, saved, selection, ::author, fileOpener.loading,
                SharedTabActions(
                    onOpen = { message ->
                        when (tab) {
                            SharedTab.MEDIA -> viewer = message
                            SharedTab.LINKS -> SharedItems.link(message)?.let { url -> runCatching { uriHandler.openUri(url) } }
                            SharedTab.FILES -> message.mediaId?.let { fileOpener.open(it, message.file) }
                        }
                    },
                    onToggle = { id -> selection = selection?.let { if (id in it) it - id else it + id } },
                    onLoadMore = { load(tab) },
                    onRetry = { load(tab, retry = true) },
                ),
                Modifier.weight(1f),
            )
        }
    }
    viewer?.let { message ->
        message.mediaId?.let {
            if (message.kind == "video") VideoPlayerDialog(it) { viewer = null } else PhotoViewer(it, message.createdAt, message.image) { viewer = null }
        }
    }
}

/** What the rows of a tab do; the state stays in [SharedMediaScreen]. */
class SharedTabActions(
    val onOpen: (MessageDto) -> Unit,
    val onToggle: (String) -> Unit,
    /** The end of the list came near: the next page, unless one is on its way. */
    val onLoadMore: () -> Unit,
    val onRetry: () -> Unit,
)

/**
 * One tab: the grid of photos and GIFs, or the rows of links or files; while loading, empty, or failed, a line
 * that says so. [selection]: the chosen message ids while selecting (a tap then chooses), null otherwise.
 */
@Composable
fun SharedTabContent(
    tab: SharedTab,
    list: SharedList,
    saved: Set<String>,
    selection: Set<String>?,
    author: (String) -> String,
    openingFiles: Set<String>,
    actions: SharedTabActions,
    modifier: Modifier = Modifier,
) {
    val error = list.error
    // One composition per tab: a list never inherits another tab's scroll or its « load more ».
    key(tab) {
        when {
            list.isEmpty && error != null -> Problem(error, actions.onRetry, modifier)
            list.isEmpty && !list.end -> Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            list.isEmpty -> Box(modifier.fillMaxSize().testTag("shared.empty"), contentAlignment = Alignment.Center) {
                Text(SharedItems.empty(tab), color = Bije.palette.secondaryText)
            }
            tab == SharedTab.MEDIA -> LazyVerticalGrid(
                GridCells.Fixed(3), modifier.fillMaxSize().testTag("shared.media"),
                horizontalArrangement = Arrangement.spacedBy(2.dp), verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                items(list.messages, key = { it.id }) { message ->
                    MediaCell(message, message.mediaId in saved, selection?.let { message.id in it }, author(message.authorId), actions)
                }
                if (!list.end) item(key = "more", span = { GridItemSpan(maxLineSpan) }) { More(list, actions) }
            }
            else -> LazyColumn(modifier.fillMaxSize().testTag("shared.${tab.wire}")) {
                items(list.messages, key = { it.id }) { message ->
                    val chosen = selection?.let { message.id in it }
                    if (tab == SharedTab.LINKS) LinkRow(message, chosen, author(message.authorId), actions)
                    else FileRow(message, message.mediaId in saved, message.mediaId in openingFiles, chosen, author(message.authorId), actions)
                    HorizontalDivider(Modifier.padding(start = Spacing.l))
                }
                more(list, actions)
            }
        }
    }
}

private fun LazyListScope.more(list: SharedList, actions: SharedTabActions) {
    if (!list.end) item(key = "more") { More(list, actions) }
}

/** The end of a list not fully loaded: the next page loads as it comes near; after a failure, « Réessayer ». */
@Composable
private fun More(list: SharedList, actions: SharedTabActions) {
    val error = list.error
    if (error != null) {
        Problem(error, actions.onRetry, Modifier.heightIn(min = 120.dp))
        return
    }
    LaunchedEffect(list.pages) { actions.onLoadMore() }
    Box(Modifier.fillMaxWidth().padding(Spacing.l), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(24.dp)) }
}

/** Offline, or an older server: what happened, and « Réessayer ». */
@Composable
private fun Problem(message: String, onRetry: () -> Unit, modifier: Modifier = Modifier) {
    Column(
        modifier.fillMaxWidth().padding(Spacing.l).testTag("shared.error"),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Spacing.s, Alignment.CenterVertically),
    ) {
        Text(message, color = Bije.palette.secondaryText)
        TextButton(onRetry, Modifier.testTag("shared.retry")) { Text(SharedItems.RETRY) }
    }
}

/** A square thumbnail: « GIF » bottom left, « déjà enregistrée » top right, the selection's mark bottom right. */
@Composable
private fun MediaCell(message: MessageDto, isSaved: Boolean, chosen: Boolean?, author: String, actions: SharedTabActions) {
    val mediaId = message.mediaId ?: return
    Box(
        Modifier.aspectRatio(1f).background(Bije.palette.placeholder)
            .choosing(chosen, message, actions)
            .semantics { contentDescription = SharedItems.mediaLabel(message, author) }
            .testTag("shared.media.${message.id}"),
    ) {
        val video = message.video.takeIf { message.kind == "video" }
        // A video without a poster stays dark grey, with its ▶︎ and its length.
        if (message.kind == "video" && video?.poster != true) Box(Modifier.fillMaxSize().background(Color(0xFF2B2B2B)))
        else MediaImage(mediaId, thumbnail = true, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        if (message.image?.animated == true) GifBadge(Modifier.align(Alignment.BottomStart).padding(4.dp))
        if (message.kind == "video") {
            VideoPlayMark(Modifier.align(Alignment.Center), 28.dp)
            VideoDurationPill(video?.durationMs, Modifier.align(Alignment.BottomStart).padding(4.dp))
        }
        if (isSaved) SavedBadge(Modifier.align(Alignment.TopEnd).padding(4.dp))
        if (chosen != null) SelectionMark(chosen, Modifier.align(Alignment.BottomEnd).padding(4.dp))
    }
}

/** Selecting, a tap chooses (a checkbox for TalkBack); otherwise it opens. */
private fun Modifier.choosing(chosen: Boolean?, message: MessageDto, actions: SharedTabActions, opens: Boolean = true): Modifier = when {
    chosen != null -> toggleable(chosen, role = Role.Checkbox) { actions.onToggle(message.id) }
    opens -> clickable { actions.onOpen(message) }
    else -> this
}

@Composable
private fun SelectionMark(chosen: Boolean, modifier: Modifier = Modifier) {
    if (chosen) {
        Icon(Icons.Filled.CheckCircle, null, modifier.size(24.dp).background(Color.White, CircleShape), tint = Bije.palette.primary)
    } else {
        Icon(Icons.Outlined.RadioButtonUnchecked, null, modifier.size(24.dp).background(Color.Black.copy(alpha = 0.25f), CircleShape), tint = Color.White)
    }
}

/** The card's image (else a link icon), its title (else the site), the address, « Auteur · date ». */
@Composable
private fun LinkRow(message: MessageDto, chosen: Boolean?, author: String, actions: SharedTabActions) {
    val palette = Bije.palette
    val url = SharedItems.link(message)
    Row(
        Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).choosing(chosen, message, actions, opens = url != null)
            .padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("shared.link.${message.id}"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        if (chosen != null) Checkbox(chosen, null)
        val image = message.linkPreview?.takeIf { it.webUrl != null }?.imageMediaId
        Box(Modifier.size(48.dp).clip(RoundedCornerShape(8.dp)).background(palette.placeholder), contentAlignment = Alignment.Center) {
            if (image != null) MediaImage(image, thumbnail = true, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            else Icon(Icons.Filled.Link, null, tint = palette.accent)
        }
        Column(Modifier.weight(1f)) {
            Text(
                url?.let { SharedItems.linkTitle(message, it) } ?: MarkdownDocument.cached(message.body).plainText,
                fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            url?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = palette.accent, maxLines = 1, overflow = TextOverflow.Ellipsis) }
            Text(SharedItems.byline(author, message.createdAt), style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
        }
    }
}

/** Icon, name, « PDF · 1,2 Mo », « Auteur · date », then « déjà enregistré » (or the download under way). */
@Composable
private fun FileRow(message: MessageDto, isSaved: Boolean, opening: Boolean, chosen: Boolean?, author: String, actions: SharedTabActions) {
    val palette = Bije.palette
    val file = message.file ?: FileDto(FileAttachment.DEFAULT_NAME, 0)
    Row(
        Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).choosing(chosen, message, actions, opens = message.mediaId != null)
            .padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("shared.file.${message.id}"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        if (chosen != null) Checkbox(chosen, null)
        Icon(Icons.Filled.Description, null, Modifier.size(32.dp), tint = palette.accent)
        Column(Modifier.weight(1f)) {
            Text(FileAttachment.shownName(file.name), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(FileAttachment.details(file), style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
            Text(SharedItems.byline(author, message.createdAt), style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
        }
        when {
            opening -> CircularProgressIndicator(Modifier.size(20.dp))
            isSaved -> SavedBadge(label = SavePhotos.SAVED_FILE_LABEL)
        }
    }
}

/** « 3 sélectionnés » and the tab's action, « Enregistrer » or « Copier ». */
@Composable
private fun SelectionBar(count: Int, action: String, enabled: Boolean, busy: Boolean, onAct: () -> Unit) {
    Surface(tonalElevation = 3.dp, shadowElevation = 4.dp) {
        Row(
            Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("shared.selectionBar"),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
        ) {
            Text(SharedItems.selectionCount(count), Modifier.weight(1f))
            if (busy) CircularProgressIndicator(Modifier.size(20.dp))
            Button(
                onAct, Modifier.testTag("shared.act"), enabled = enabled,
                colors = ButtonDefaults.buttonColors(containerColor = Bije.palette.primary),
            ) { Text(action) }
        }
    }
}

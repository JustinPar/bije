package com.riento.bije.share

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import com.riento.bije.ui.components.CornerBadge
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.presentation.ConversationSearch
import com.riento.bije.kit.presentation.FileAttachment
import com.riento.bije.kit.presentation.ShareKind
import com.riento.bije.kit.presentation.VideoRules
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.AvatarKind
import com.riento.bije.ui.list.ConversationKindIcon
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Radius
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing

/** What the sheet shows; [content] null while the share is read, [conversations] null while the list loads. */
data class ShareScreenState(
    val signedIn: Boolean,
    val content: SharedContent?,
    val conversations: List<ConversationListItem>?,
    val text: String,
    val query: String,
    val selected: String?,
    val sending: Boolean,
    val canSend: Boolean,
    /** The refusal (`SharePlan`) or the last send's error, under the preview. */
    val message: String?,
    /** A shared video is being compressed (#356): « Préparation… » under the preview. */
    val preparing: Boolean = false,
    /** Multi-server: each conversation's server badge (empty with one account), and its server for its photos. */
    val badges: Map<String, com.riento.bije.kit.accounts.ServerBadge> = emptyMap(),
    val mediaBases: Map<String, String> = emptyMap(),
)

interface ShareActions {
    fun close()
    fun send()
    fun setText(text: String)
    fun setQuery(query: String)
    fun toggle(conversationId: String)
    /** Without a session: the app, to sign in. */
    fun openApp()
}

/** « Envoyer à… »: the preview, the text, the search and the conversations, « Envoyer » in the bar. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShareScreen(state: ShareScreenState, actions: ShareActions) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Envoyer à…") },
                navigationIcon = { IconButton(actions::close, Modifier.testTag("share.close")) { Icon(Icons.Filled.Close, "Annuler") } },
                actions = {
                    if (state.sending) {
                        CircularProgressIndicator(Modifier.padding(end = Spacing.l).size(24.dp).testTag("share.sending"), strokeWidth = 2.dp)
                    } else {
                        TextButton(actions::send, enabled = state.canSend, modifier = Modifier.testTag("share.send")) {
                            Text("Envoyer", fontWeight = FontWeight.SemiBold)
                        }
                    }
                },
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).imePadding()) {
            val conversations = state.conversations
            val content = state.content
            when {
                !state.signedIn -> SignedOut(actions)
                content == null || conversations == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                else -> {
                    Preview(content)
                    OutlinedTextField(
                        state.text, actions::setText, Modifier.fillMaxWidth().padding(horizontal = Spacing.l).testTag("share.text"),
                        label = { Text(if (content.items.isEmpty()) "Ajouter un message" else "Légende") }, maxLines = 4,
                    )
                    val note = state.message ?: VideoRules.PREPARING.takeIf { state.preparing } ?: ShareIntake.skippedNote(content.skipped)
                    note?.let {
                        Text(
                            it, color = if (state.message != null) MaterialTheme.colorScheme.error else Bije.palette.secondaryText,
                            style = MaterialTheme.typography.bodyMedium,
                            modifier = Modifier.padding(horizontal = Spacing.l, vertical = Spacing.xs).testTag("share.message"),
                        )
                    }
                    OutlinedTextField(
                        state.query, actions::setQuery, Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("share.search"),
                        placeholder = { Text("Rechercher") }, leadingIcon = { Icon(Icons.Filled.Search, null) }, singleLine = true,
                    )
                    Conversations(conversations, state, actions)
                }
            }
        }
    }
}

@Composable
private fun SignedOut(actions: ShareActions) {
    Column(
        Modifier.fillMaxSize().padding(Spacing.xl), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Text("Connecte-toi dans Bije pour partager.", style = MaterialTheme.typography.titleMedium)
        Spacer(Modifier.size(Spacing.l))
        Button(actions::openApp, Modifier.testTag("share.openApp")) { Text("Ouvrir Bije") }
    }
}

/** Photos as thumbnails, a video or a file as a card (icon, name, « MOV · 12 Mo »). */
@Composable
private fun Preview(content: SharedContent) {
    if (content.items.isEmpty()) return
    LazyRow(
        contentPadding = PaddingValues(horizontal = Spacing.l, vertical = Spacing.s),
        horizontalArrangement = Arrangement.spacedBy(Spacing.s), modifier = Modifier.testTag("share.preview"),
    ) {
        items(content.items, key = { it.uri.toString() }) { item ->
            if (item.kind == ShareKind.PHOTO) {
                AsyncImage(
                    item.uri, item.name, Modifier.size(72.dp).clip(RoundedCornerShape(Radius.thumbnail)), contentScale = ContentScale.Crop,
                )
            } else {
                Row(
                    Modifier.width(220.dp).clip(RoundedCornerShape(Radius.thumbnail)).background(Bije.palette.primary.copy(alpha = 0.1f))
                        .padding(Spacing.s),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
                ) {
                    Icon(if (item.kind == ShareKind.VIDEO) Icons.Filled.Movie else Icons.Filled.Description, null, tint = Bije.palette.accent)
                    Column {
                        Text(FileAttachment.shownName(item.name, 28), maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold)
                        Text(
                            FileAttachment.details(FileDto(item.name, item.size, item.mime)), style = MaterialTheme.typography.labelMedium,
                            color = Bije.palette.secondaryText,
                        )
                    }
                }
            }
        }
    }
}

/** Most recent first, filtered by name (case and accents ignored); a tap picks one, a second tap drops it. */
@Composable
private fun Conversations(items: List<ConversationListItem>, state: ShareScreenState, actions: ShareActions) {
    val query = state.query.trim()
    val shown = if (query.isEmpty()) items else items.filter { ConversationSearch.matches(it.title, query) }
    if (items.isEmpty()) {
        Text(
            "Aucune conversation. Ouvre Bije pour en commencer une.", color = Bije.palette.secondaryText,
            modifier = Modifier.padding(Spacing.l),
        )
        return
    }
    LazyColumn(Modifier.fillMaxSize()) {
        items(shown, key = { it.id }) { item ->
            val isSelected = item.id == state.selected
            Row(
                Modifier.fillMaxWidth().clickable(enabled = !state.sending) { actions.toggle(item.id) }
                    .semantics { selected = isSelected }
                    .padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("share.row-${item.id}"),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
            ) {
                androidx.compose.runtime.CompositionLocalProvider(
                    com.riento.bije.ui.components.LocalMediaBaseUrl provides (state.mediaBases[item.id] ?: com.riento.bije.ui.components.LocalMediaBaseUrl.current),
                ) {
                    Box {
                        Avatar(if (item.isGroup) AvatarKind.Group else AvatarKind.Person(item.title), item.avatarMediaId, Sizes.listAvatar, emoji = item.avatarEmoji)
                        CornerBadge(state.badges[item.id], Sizes.listAvatar)
                    }
                }
                if (item.kind.hasIcon) ConversationKindIcon(item.kind)
                val spoken = if (!item.kind.hasIcon) Modifier.semantics { contentDescription = "${item.kind.spoken}, ${item.title}" } else Modifier
                Text(
                    item.title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f).then(spoken),
                )
                if (isSelected) Icon(Icons.Filled.CheckCircle, "choisie", tint = Bije.palette.primary)
            }
        }
    }
}

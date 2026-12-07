package com.riento.bije.ui.conversation

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.AskAiState
import com.riento.bije.kit.presentation.DateLabels
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.presentation.MessageSearchResults
import com.riento.bije.ui.components.AskAiItem
import com.riento.bije.ui.components.SearchMoreProgress
import com.riento.bije.ui.components.SearchStatus
import com.riento.bije.ui.components.searchExcerpt
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing

/*
 * The search in a conversation (#31, spec docs/superpowers/specs/2026-11-05-message-search-design.md): the header's
 * field, the results over the messages, and the bar that replaces the composer once a result is shown.
 */

/** The header in search mode: « Rechercher dans la conversation », focused with the keyboard open. */
@Composable
internal fun ConversationSearchField(text: String, onChange: (String) -> Unit, modifier: Modifier = Modifier) {
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    LaunchedEffect(Unit) {
        focus.requestFocus()
        keyboard?.show()
    }
    OutlinedTextField(
        text, onChange, modifier.fillMaxWidth().focusRequester(focus).testTag("conversation.search.field"),
        placeholder = { Text(MessageSearch.SEARCH_IN_CONVERSATION, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        leadingIcon = { Icon(Icons.Filled.Search, null) },
        singleLine = true,
        shape = RoundedCornerShape(24.dp),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { keyboard?.hide() }),
    )
}

/**
 * The results over the messages: « Demander à l'IA » about this conversation first ([ask], [onAsk]; a source tapped
 * goes to [onOpenSource]), then the author (« Toi » for me) and the date, then the excerpt, its words in bold; the
 * states instead of the rows; the next page near the end. [onOpen] gets the result's index. With [conversationId]
 * (spec 2026-11-20-conversation-bijoux-design.md), a result from one of its Bijoux' discussions says « 💎 <discussion>
 * · <author> », its discussion's title read in [titles]; one from a discussion the app does not know is left out.
 */
@Composable
internal fun ConversationSearchResults(
    state: MessageSearchResults, onOpen: (Int) -> Unit, onLoadMore: () -> Unit, onRetry: () -> Unit, modifier: Modifier = Modifier,
    ask: AskAiState = AskAiState(), onAsk: () -> Unit = {}, onOpenSource: (MessageSearch.Hit) -> Unit = {},
    conversationId: String? = null, titles: Map<String, String> = emptyMap(),
) {
    val rows = conversationId?.let { MessageSearch.rows(state.hits, it, titles) }
        ?: state.hits.mapIndexed { index, hit -> MessageSearch.Row(index, hit, null) }
    // Pages of results all left out: nothing to show, the search over, as for no result at all; while pages remain, the
    // next one at once (no row to scroll near the bottom of).
    val status = state.status(inConversation = true)
        ?: MessageSearch.NO_MESSAGES_HERE.takeIf { state.phase == MessageSearchResults.Phase.RESULTS && rows.isEmpty() && !state.hasMore }
    val needsNextPage = rows.isEmpty() && state.canLoadMore
    LaunchedEffect(needsNextPage, state.nextBefore) { if (needsNextPage) onLoadMore() }
    // The keyboard stays open while typing: the last rows stay above it.
    LazyColumn(modifier.background(MaterialTheme.colorScheme.background).imePadding().testTag("conversation.search.results")) {
        if (ask.shows(state.phase)) {
            item("ask") {
                AskAiItem(ask, onAsk) { source ->
                    ResultRow(source, "", "conversation.search.ask.source.${source.message.id}") { onOpenSource(source) }
                }
            }
        }
        status?.let { text ->
            item("status") { SearchStatus(text, if (state.offersRetry) onRetry else null) }
        }
        itemsIndexed(rows, key = { _, row -> row.hit.message.id }) { position, row ->
            if (position >= rows.size - 3) LaunchedEffect(row.hit.message.id, state.hits.size) { onLoadMore() }
            ResultRow(row.hit, state.query, "conversation.search.result.${row.hit.message.id}", row.author) { onOpen(row.index) }
            HorizontalDivider()
        }
        state.moreError?.let { error -> item("more-error") { SearchStatus(error, onRetry) } }
        if (state.loadingMore) item("more-loading") { SearchMoreProgress() }
    }
}

/**
 * A message found, or cited by « Demander à l'IA » (an empty [query]: nothing in bold): the author (« Toi » for me;
 * « 💎 Pique-nique · Toi » from a Bijou's discussion) and the date, then the excerpt.
 */
@Composable
private fun ResultRow(hit: MessageSearch.Hit, query: String, tag: String, author: String = hit.author, onClick: () -> Unit) {
    Column(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = Spacing.l, vertical = Spacing.s).testTag(tag)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                author, Modifier.weight(1f), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.width(Spacing.s))
            Text(DateLabels.listTimestamp(hit.message.createdAt), style = MaterialTheme.typography.labelMedium, color = Bije.palette.secondaryText)
        }
        Text(
            searchExcerpt(hit, query), style = MaterialTheme.typography.bodyMedium, color = Bije.palette.secondaryText,
            maxLines = 2, overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * In place of the composer once a result is shown: « 3 sur 12 » (« 3 sur 12+ » while pages remain), ↑ « Plus ancien »
 * (greyed on the last result), ↓ « Plus récent » (greyed on the first), « Résultats » that opens the list again. With
 * [conversationId], only its own results count and are reached, not those of its Bijoux' discussions.
 */
@Composable
internal fun ConversationSearchBar(
    state: MessageSearchResults, index: Int, onOlder: () -> Unit, onNewer: () -> Unit, onResults: () -> Unit,
    conversationId: String? = null,
) {
    val position = conversationId?.let { state.position(index, it) } ?: state.position(index)
    val hasOlder = conversationId?.let { state.hasOlder(index, it) } ?: state.hasOlder(index)
    val hasNewer = conversationId?.let { state.hasNewer(index, it) } ?: state.hasNewer(index)
    Column(Modifier.navigationBarsPadding().imePadding()) {
        HorizontalDivider()
        Row(
            Modifier.fillMaxWidth().padding(horizontal = Spacing.s, vertical = Spacing.xs).testTag("conversation.search.bar"),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                position, Modifier.weight(1f).padding(start = Spacing.s).testTag("conversation.search.position"),
                style = MaterialTheme.typography.bodyMedium,
            )
            IconButton(
                onOlder, Modifier.testTag("conversation.search.older").semantics { contentDescription = MessageSearch.OLDER },
                enabled = hasOlder && !state.loadingMore,
            ) { Icon(Icons.Filled.KeyboardArrowUp, null) }
            IconButton(
                onNewer, Modifier.testTag("conversation.search.newer").semantics { contentDescription = MessageSearch.NEWER },
                enabled = hasNewer,
            ) { Icon(Icons.Filled.KeyboardArrowDown, null) }
            TextButton(onResults, Modifier.testTag("conversation.search.list")) { Text(MessageSearch.RESULTS) }
        }
    }
}

/** « Chargement du message… » over the messages while older history loads up to a message to show. */
@Composable
internal fun LoadingMessageBanner(modifier: Modifier = Modifier) {
    Row(
        modifier.padding(Spacing.s).background(Bije.palette.secondaryText, RoundedCornerShape(16.dp))
            .padding(horizontal = Spacing.m, vertical = Spacing.xs).testTag("conversation.loadingMessage"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
    ) {
        CircularProgressIndicator(Modifier.size(14.dp), color = Bije.palette.onBrand, strokeWidth = 2.dp)
        Text(MessageSearch.LOADING_MESSAGE, color = Bije.palette.onBrand, style = MaterialTheme.typography.labelMedium)
    }
}

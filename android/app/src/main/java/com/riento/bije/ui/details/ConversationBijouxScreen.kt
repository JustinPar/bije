package com.riento.bije.ui.details

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Scaffold
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.presentation.ConversationBijoux
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.ui.bijoux.BijouRow
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.NavRow
import com.riento.bije.ui.components.SectionHeader
import java.time.Instant

/*
 * The Bijoux born in a conversation (spec docs/superpowers/specs/2026-11-20-conversation-bijoux-design.md): the
 * « Bijoux » section of its « Infos », and the page « Voir les N Bijoux » opens.
 */

/**
 * The Bijoux born in [conversationId], in the server's order: asked at once ([initial] shown meanwhile), and again at
 * each `bijou.changed` of one of them. Null while nothing came; also on an error (offline, a server older than the
 * route) when [hideOnError], as the section wants; the page keeps what it had.
 */
@Composable
internal fun rememberConversationBijoux(
    live: LiveSession, conversationId: String, initial: List<BijouDto>? = null, hideOnError: Boolean = true,
): List<BijouDto>? {
    var bijoux by remember(conversationId) { mutableStateOf(initial) }
    var reload by remember(conversationId) { mutableIntStateOf(0) }
    LaunchedEffect(conversationId, reload) {
        suspendRunCatching { live.bijoux.ofConversation(conversationId) }
            .onSuccess { bijoux = it }
            .onFailure { if (hideOnError) bijoux = null }
    }
    LaunchedEffect(conversationId) {
        live.bijoux.changes.collect { id -> if (ConversationBijoux.reloads(bijoux, id)) reload++ }
    }
    return bijoux
}

/**
 * « Bijoux » in « Infos », after « Médias, liens et fichiers »: up to 3 rows of the Bijoux tab, then « Voir les 7
 * Bijoux › » ([onSeeAll]); nothing at all while none came, when empty, or on an error. A row opens the Bijou's page.
 */
@Composable
internal fun ConversationBijouxSection(bijoux: List<BijouDto>?, now: Instant, onOpen: (String) -> Unit, onSeeAll: () -> Unit) {
    if (!ConversationBijoux.shows(bijoux)) return
    val all = bijoux.orEmpty()
    SectionHeader(ConversationBijoux.TITLE)
    Column(Modifier.testTag("details.bijoux")) {
        ConversationBijoux.rows(all).forEach { bijou -> key(bijou.id) { BijouRow(bijou, now, onOpen) } }
        ConversationBijoux.seeAll(all)?.let { NavRow(it, tag = "details.bijoux.all", onClick = onSeeAll) }
    }
}

/** « Voir les N Bijoux »: every row, in the same order; [initial] is the list « Infos » had. */
@Composable
fun ConversationBijouxScreen(
    live: LiveSession, conversationId: String, initial: List<BijouDto>?, onOpenBijou: (String) -> Unit, onBack: () -> Unit,
) {
    val bijoux = rememberConversationBijoux(live, conversationId, initial, hideOnError = false)
    val now = remember { live.bijoux.clock() }
    Scaffold(topBar = { BackBar(ConversationBijoux.TITLE, onBack) }) { padding ->
        LazyColumn(Modifier.padding(padding).fillMaxSize().testTag("conversationBijoux.list")) {
            items(bijoux.orEmpty(), key = { it.id }) { BijouRow(it, now, onOpenBijou) }
        }
    }
}

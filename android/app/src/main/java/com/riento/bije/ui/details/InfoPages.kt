package com.riento.bije.ui.details

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.EmojiEmotions
import androidx.compose.material.icons.filled.Groups
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.model.LeaderboardResponse
import com.riento.bije.kit.presentation.QuickReactions
import com.riento.bije.kit.presentation.ReactionStats
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.store.AgentsState
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.kit.store.observeConversationDetails
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.NavRow
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The leaderboard since the group began, opened by « Classement » in Infos (iPhone `leaderboardPage`).
 * `loaded`: the board Infos already fetched; asked to the server only without it (Infos offline).
 */
@Composable
fun LeaderboardScreen(live: LiveSession, conversationId: String, loaded: LeaderboardResponse?, onBack: () -> Unit) {
    val palette = Bije.palette
    var board by remember { mutableStateOf<LeaderboardResponse?>(null) }
    var users by remember { mutableStateOf<Map<String, UserRecord>>(emptyMap()) }
    var offline by remember { mutableStateOf(false) }
    LaunchedEffect(conversationId, loaded) {
        try {
            val fetched = loaded ?: live.leaderboard(conversationId)
            users = withContext(Dispatchers.IO) { fetched.entries.mapNotNull { live.store.user(it.userId) }.associateBy { it.id } }
            board = fetched
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            offline = true
        }
    }
    Scaffold(topBar = { BackBar("Classement", onBack) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).testTag("leaderboard")) {
            SectionHeader("Depuis le début")
            val loaded = board
            when {
                loaded != null -> {
                    if (loaded.entries.isEmpty()) Text("Pas encore de réactions.", Modifier.padding(horizontal = Spacing.l), color = palette.secondaryText)
                    loaded.entries.forEach { entry ->
                        val user = users[entry.userId]
                        Row(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m)) {
                            Box { Avatar(user, 28.dp); if (entry.userId == loaded.kingUserId) Text("👑", Modifier.align(Alignment.TopCenter).padding(bottom = 20.dp), style = MaterialTheme.typography.labelSmall) }
                            Text(ReactionStats.displayName(user), Modifier.weight(1f))
                            Text("${entry.score}", Modifier.testTag("leaderboard.score.${entry.userId}"), color = palette.secondaryText)
                        }
                    }
                }
                offline -> Text("Classement indisponible hors ligne", Modifier.padding(horizontal = Spacing.l), color = palette.secondaryText)
                else -> Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(24.dp)) }
            }
        }
    }
}

/** « Réactions rapides » of a conversation: mine here, and the group's for its admins (iPhone `quickReactionsPage`). */
@Composable
fun QuickReactionsHubScreen(live: LiveSession, conversationId: String, onOpen: (QuickReactions.Scope) -> Unit, onBack: () -> Unit) {
    val details by remember { live.store.observeConversationDetails(conversationId, live.me) }.collectAsStateWithLifecycle(null)
    Scaffold(topBar = { BackBar("Réactions rapides", onBack) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            NavRow("Mes réactions rapides ici", Icons.Filled.EmojiEmotions, tag = "details.quickReactions") { onOpen(QuickReactions.Scope.MineIn(conversationId)) }
            if (details?.isGroup == true && details?.amAdmin == true) {
                NavRow("Réactions rapides du groupe", Icons.Filled.Groups, tag = "details.groupQuickReactions") { onOpen(QuickReactions.Scope.Group(conversationId)) }
            }
            SectionFooter("Les emojis du menu d'appui long sur un message.")
        }
    }
}

/** Texts of the external agents switch (spec 2026-10-20, same as the iPhone's `AgentsText`). */
object AgentsText {
    const val TITLE = "Agents IA externes"

    /** My switch is on while I do not refuse them: a direct conversation blocked by the other side keeps it on. */
    fun switchIsOn(state: AgentsState) = state == AgentsState.Allowed || state is AgentsState.BlockedByOther

    /** [isSelf]: the conversation with myself (« Toi »), where only my own agent could read. */
    fun footer(state: AgentsState, isGroup: Boolean, canSwitch: Boolean, other: String, isSelf: Boolean = false): String? {
        if (isGroup) {
            if (canSwitch) return "Désactivé : les agents (Claude, ChatGPT…) branchés par les membres ne voient plus cette conversation. @ia n'est pas concernée."
            return if (state == AgentsState.Allowed) null
            else "Bloqués par un admin : les agents branchés par les membres ne voient pas cette conversation."
        }
        if (isSelf) {
            return if (state == AgentsState.BlockedByMe) "Ton agent ne voit pas cette conversation."
            else "Désactivé : ton agent ne verra pas cette conversation."
        }
        return when (state) {
            AgentsState.BlockedByMe -> "Ni ton agent ni celui de $other ne voient cette conversation."
            is AgentsState.BlockedByOther -> "${state.name} a bloqué les agents IA externes : ni ton agent ni le sien ne voient cette conversation."
            else -> "Désactivé : ni ton agent ni celui de $other ne verront cette conversation."
        }
    }
}

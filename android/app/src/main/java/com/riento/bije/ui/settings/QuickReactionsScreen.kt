package com.riento.bije.ui.settings

import android.widget.Toast
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.sp
import com.riento.bije.kit.presentation.QuickReactions
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.observeQuickReactionEditState
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.NavRow
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.conversation.EmojiPickerSheet
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch

/** « Mes réactions rapides », « Mes réactions » (one conversation) or « Réactions du groupe » (iPhone `QuickReactionsView`). */
@Composable
fun QuickReactionsScreen(live: LiveSession, scope: QuickReactions.Scope, onBack: () -> Unit) {
    val context = LocalContext.current
    val coroutines = rememberCoroutineScope()
    val palette = Bije.palette
    val state by remember(scope) { live.store.observeQuickReactionEditState(scope) }.collectAsStateWithLifecycle(null)
    var pending by remember { mutableStateOf<Pair<List<String>, Boolean>?>(null) }
    var adding by remember { mutableStateOf(false) }

    val title = when (scope) {
        QuickReactions.Scope.Mine -> "Mes réactions rapides"
        is QuickReactions.Scope.MineIn -> "Mes réactions"
        is QuickReactions.Scope.Group -> "Réactions du groupe"
    }
    fun applies(source: QuickReactions.Source) = when (source) {
        QuickReactions.Source.MINE_IN_CONVERSATION -> "ma liste pour cette conversation s'applique"
        QuickReactions.Source.GROUP -> "la liste du groupe s'applique"
        QuickReactions.Source.MINE -> "ma liste générale s'applique"
        QuickReactions.Source.BUILT_IN -> "les emojis par défaut s'appliquent"
    }

    Scaffold(topBar = { BackBar(title, onBack) }) { padding ->
        val s = state ?: return@Scaffold
        val shown = pending?.first ?: s.shown.emojis
        fun save(emojis: List<String>?) {
            val change = QuickReactions.change(emojis) ?: return
            pending = when (change) {
                is QuickReactions.Change.Set -> change.list to true
                QuickReactions.Change.Reset -> s.fallback.emojis to false
            }
            coroutines.launch {
                try {
                    live.setQuickReactions(change.emojis, scope)
                } catch (e: Exception) {
                    Toast.makeText(context, UserFacingError.message(e), Toast.LENGTH_LONG).show()
                }
                pending = null
            }
        }
        val header = when {
            scope == QuickReactions.Scope.Mine && s.own != null -> "Ma liste"
            scope == QuickReactions.Scope.Mine -> "Emojis par défaut"
            scope is QuickReactions.Scope.MineIn && s.own != null -> "Ma liste pour cette conversation"
            scope is QuickReactions.Scope.MineIn -> "Aucune liste à moi ici · ${applies(s.shown.source)}"
            s.own != null -> "Liste du groupe"
            else -> "Aucune liste du groupe : chacun voit la sienne"
        }
        val explanation = when (scope) {
            QuickReactions.Scope.Mine -> "S'applique à toutes tes conversations, sauf aux groupes dont un admin a choisi une liste et aux conversations où tu as choisi la tienne. Modifier la liste en crée une."
            is QuickReactions.Scope.MineIn -> "Remplace, pour toi seul, la liste du groupe et ta liste générale dans cette conversation. Modifier la liste en crée une."
            is QuickReactions.Scope.Group -> "Tous les membres voient ces emojis, sauf ceux qui ont choisi leur propre liste pour ce groupe. Modifier la liste en crée une."
        }
        val resetTitle = if (scope is QuickReactions.Scope.Group) "Retirer la liste du groupe" else when (s.fallback.source) {
            QuickReactions.Source.GROUP -> "Revenir à la liste du groupe"
            QuickReactions.Source.MINE -> "Revenir à ma liste générale"
            else -> "Revenir aux emojis par défaut"
        }
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).testTag("quickReactions")) {
            SectionHeader(header)
            shown.forEachIndexed { index, emoji ->
                Row(Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).padding(horizontal = Spacing.l), verticalAlignment = Alignment.CenterVertically) {
                    Text(emoji, Modifier.weight(1f), fontSize = 28.sp)
                    if (index > 0) IconButton({ save(shown.toMutableList().apply { add(index - 1, removeAt(index)) }) }, Modifier.semantics { contentDescription = "Monter $emoji" }) {
                        Icon(Icons.Filled.KeyboardArrowUp, null)
                    }
                    if (shown.size > 1) IconButton({ save(shown - emoji) }, Modifier.semantics { contentDescription = "Retirer $emoji" }) {
                        Icon(Icons.Filled.Delete, null, tint = palette.failure)
                    }
                }
            }
            if (shown.size < QuickReactions.MAX_COUNT) NavRow("Ajouter un emoji", Icons.Filled.Add, chevron = false, tag = "quickReactions.add") { adding = true }
            SectionFooter(explanation)
            TextButton({ save(null) }, Modifier.padding(Spacing.s).testTag("quickReactions.reset"), enabled = pending?.second ?: s.canReset) {
                Text(resetTitle, color = palette.failure)
            }
        }
        if (adding) EmojiPickerSheet({ adding = false; save(QuickReactions.adding(it, shown)) }) { adding = false }
    }
}

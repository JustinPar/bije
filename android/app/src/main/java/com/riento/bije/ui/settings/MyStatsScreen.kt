package com.riento.bije.ui.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.model.MyStatsResponse
import com.riento.bije.kit.model.PersonCount
import com.riento.bije.kit.model.StatsPeriod
import com.riento.bije.kit.presentation.ReactionStats
import com.riento.bije.kit.session.FeatureUnavailable
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** « Mes stats » (iPhone `MyStatsView`): my reactions over a period. */
@Composable
fun MyStatsScreen(live: LiveSession, onBack: () -> Unit) {
    var period by remember { mutableStateOf(StatsPeriod.WEEK) }
    var stats by remember { mutableStateOf<MyStatsResponse?>(null) }
    var users by remember { mutableStateOf<Map<String, UserRecord>>(emptyMap()) }
    var titles by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var failure by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(period) {
        failure = null
        stats = null
        try {
            val result = live.myStats(period)
            val (people, names) = withContext(Dispatchers.IO) {
                val ids = (result.fans + result.favorites).map { it.userId }
                val conversationIds = result.crowns + listOfNotNull(result.starMessage?.conversationId)
                ids.mapNotNull { live.store.user(it) }.associateBy { it.id } to
                    live.store.db.read { db -> conversationIds.mapNotNull { id -> Queries.conversationDetails(db, id, live.me)?.let { id to it.title } }.toMap() }
            }
            users = people
            titles = names
            stats = result
        } catch (e: FeatureUnavailable) {
            failure = "Ton serveur ne propose pas encore les stats."
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = "Stats indisponibles hors ligne."
        }
    }
    val palette = Bije.palette
    Scaffold(topBar = { BackBar("Mes stats", onBack) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).testTag("myStats")) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(Spacing.l)) {
                listOf(StatsPeriod.WEEK to "7 jours", StatsPeriod.MONTH to "Ce mois-ci", StatsPeriod.ALL to "Depuis le début").forEachIndexed { i, (p, label) ->
                    SegmentedButton(period == p, { period = p }, SegmentedButtonDefaults.itemShape(i, 3)) { Text(label) }
                }
            }
            val s = stats
            when {
                failure != null -> Text(failure!!, Modifier.padding(Spacing.l), color = palette.secondaryText)
                s == null -> Box(Modifier.fillMaxWidth().padding(Spacing.xl), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                else -> {
                    if (s.received == 0 && s.given == 0) Text("Pas encore de réactions sur cette période.", Modifier.padding(horizontal = Spacing.l), color = palette.secondaryText)
                    Count("Reçues", s.received, s.receivedPrevious)
                    Count("Données", s.given, s.givenPrevious)
                    s.starMessage?.let { star ->
                        SectionHeader("Ton message star")
                        Text(ReactionStats.starText(star.kind, star.body), Modifier.padding(horizontal = Spacing.l), maxLines = 4)
                        Text(
                            "${titles[star.conversationId] ?: "Conversation"} · ${star.count} réaction${if (star.count > 1) "s" else ""}",
                            Modifier.padding(horizontal = Spacing.l), style = MaterialTheme.typography.bodySmall, color = palette.secondaryText,
                        )
                    }
                    if (s.fans.isNotEmpty()) People("Tes fans", s.fans, users)
                    if (s.favorites.isNotEmpty()) People("Tes coups de cœur", s.favorites, users)
                    if (s.topReceivedEmoji != null || s.topGivenEmoji != null) {
                        SectionHeader("Emojis")
                        s.topReceivedEmoji?.let { Labeled("Le plus reçu", it) }
                        s.topGivenEmoji?.let { Labeled("Le plus donné", it) }
                    }
                    if (s.crowns.isNotEmpty()) {
                        SectionHeader("Tes couronnes 👑")
                        s.crowns.forEach { Text(titles[it] ?: "Groupe", Modifier.padding(horizontal = Spacing.l, vertical = Spacing.xs)) }
                    }
                    Box(Modifier.padding(bottom = Spacing.xl))
                }
            }
        }
    }
}

@Composable
private fun Count(title: String, value: Int, previous: Int?) {
    Column(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f))
            Text("$value", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
        }
        ReactionStats.evolution(value, previous)?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = if (previous == null || value >= previous) Color(0xFF2E7D32) else Color(0xFFC62828))
        }
    }
}

@Composable
private fun People(title: String, list: List<PersonCount>, users: Map<String, UserRecord>) {
    SectionHeader(title)
    list.forEach { person ->
        val user = users[person.userId]
        Row(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m)) {
            Avatar(user, 28.dp)
            Text(ReactionStats.displayName(user), Modifier.weight(1f))
            Text("${person.count}", color = Bije.palette.secondaryText)
        }
    }
}

@Composable
private fun Labeled(title: String, value: String) = Row(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs)) {
    Text(title, Modifier.weight(1f))
    Text(value)
}

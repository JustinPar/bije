package com.riento.bije.ui.details

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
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
import androidx.compose.ui.text.font.FontWeight
import com.riento.bije.kit.model.AiMemoryResponse
import com.riento.bije.kit.presentation.AiMemoryLayout
import com.riento.bije.kit.presentation.AiMemoryText
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.Instant

/** « Ce que l'IA retient » (spec 2026-10-15-ai-memory-design.md): read-only, reloaded on `ai_memory.changed`. */
@Composable
fun AiMemoryScreen(live: LiveSession, conversationId: String, onBack: () -> Unit) {
    val revisions by live.aiMemoryRevisions.collectAsStateWithLifecycle()
    val revision = revisions[conversationId] ?: 0
    var memory by remember { mutableStateOf<AiMemoryResponse?>(null) }
    var names by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var failure by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(revision) {
        try {
            val loaded = live.aiMemory(conversationId)
            names = withContext(Dispatchers.IO) { loaded.people.mapNotNull { live.store.user(it.userId) }.associate { it.id to it.displayName } }
            memory = loaded
            failure = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = UserFacingError.message(e)
        }
    }
    Scaffold(topBar = { BackBar(AiMemoryText.ROW, onBack) }) { padding ->
        Box(Modifier.padding(padding).fillMaxSize()) {
            val loaded = memory
            val error = failure
            when {
                loaded != null -> AiMemoryList(loaded, names, Instant.now())
                error != null -> Text(error, Modifier.padding(Spacing.l), color = Bije.palette.secondaryText)
                else -> CircularProgressIndicator(Modifier.align(Alignment.Center))
            }
        }
    }
}

/** The list itself, without loading: what the tests show. */
@Composable
fun AiMemoryList(memory: AiMemoryResponse, names: Map<String, String>, now: Instant) {
    val sections = AiMemoryLayout.sections(memory, names)
    LazyColumn(Modifier.fillMaxSize().testTag("aiMemory")) {
        memory.backfill?.let { progress ->
            item { Text(AiMemoryText.backfill(progress), Modifier.padding(Spacing.l).testTag("aiMemory.backfill"), color = Bije.palette.secondaryText) }
        }
        if (sections.isEmpty()) {
            val text = if (memory.enabled) AiMemoryText.EMPTY else AiMemoryText.DISABLED
            item { Text(text, Modifier.padding(Spacing.l), color = Bije.palette.secondaryText) }
        }
        sections.forEach { section ->
            item { SectionHeader(section.title) }
            section.groups.forEach { group ->
                group.subtitle?.let { name ->
                    item { Text(name, Modifier.padding(horizontal = Spacing.l, vertical = Spacing.xs), fontWeight = FontWeight.SemiBold) }
                }
                items(group.items, key = { it.id }) { entry ->
                    Column(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s)) {
                        Text(entry.text)
                        Text(AiMemoryText.age(entry.updatedAt, now), style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText)
                    }
                }
            }
        }
        if (memory.enabled) item { SectionFooter(AiMemoryText.FOOTER) }
    }
}

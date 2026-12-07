package com.riento.bije.ui.conversation

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.model.BijouSuggestionDto
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing

/** « Qui est chaud ? »: « Bière demain soir · Justin, Gabou et Rom1 sont chauds ». */
fun suggestionLine(suggestion: BijouSuggestionDto, name: (String) -> String): String {
    val who = BijouRules.names(suggestion.yesUserIds.take(3).map(name), suggestion.yesUserIds.size, BijouRules.NamesVerb.IsKeen)
    return if (who.isEmpty()) suggestion.title else "${suggestion.title} · $who"
}

/**
 * The suggestion above the composer (to its proposer only): « 💎 Créer un Bijou ? », the outing and who is keen,
 * « Créer » (the form opens filled) and ✕ (« Ignorer »).
 */
@Composable
fun BijouSuggestionBar(suggestion: BijouSuggestionDto, name: (String) -> String, onCreate: () -> Unit, onDismiss: () -> Unit) {
    val palette = Bije.palette
    Row(
        Modifier.fillMaxWidth().padding(horizontal = Spacing.s, vertical = Spacing.xs)
            .background(palette.primary.copy(alpha = 0.10f), RoundedCornerShape(14.dp)).padding(start = Spacing.m, end = Spacing.xxs)
            .heightIn(min = 56.dp).testTag("bijouSuggestion"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
    ) {
        Column(Modifier.weight(1f).padding(vertical = Spacing.s)) {
            Text("💎 Créer un Bijou ?", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold)
            Text(
                suggestionLine(suggestion, name), style = MaterialTheme.typography.bodySmall, color = palette.secondaryText,
                maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
        }
        Button(
            onCreate, Modifier.testTag("bijouSuggestion.create"), shape = RoundedCornerShape(12.dp),
            colors = ButtonDefaults.buttonColors(containerColor = palette.primary, contentColor = palette.onBrand),
        ) { Text("Créer", fontWeight = FontWeight.SemiBold) }
        IconButton(onDismiss, Modifier.semantics { contentDescription = "Ignorer" }.testTag("bijouSuggestion.dismiss")) {
            Icon(Icons.Filled.Close, null, tint = palette.secondaryText)
        }
    }
}

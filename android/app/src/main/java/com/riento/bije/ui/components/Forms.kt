package com.riento.bije.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing

/** Top bar with a back arrow, for pushed screens. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BackBar(title: String, onBack: () -> Unit, actions: @Composable () -> Unit = {}) = TopAppBar(
    title = { Text(title, fontWeight = FontWeight.SemiBold) },
    navigationIcon = { IconButton(onBack, Modifier.semantics { contentDescription = "Retour" }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, null) } },
    actions = { actions() },
)

@Composable
fun SectionHeader(text: String) = Text(
    text, Modifier.padding(start = Spacing.l, end = Spacing.l, top = Spacing.xl, bottom = Spacing.xs),
    style = MaterialTheme.typography.titleSmall, color = Bije.palette.primary, fontWeight = FontWeight.SemiBold,
)

@Composable
fun SectionFooter(text: String) = Text(
    text, Modifier.padding(horizontal = Spacing.l, vertical = Spacing.xs),
    style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText,
)

/**
 * A tappable row: icon, title, optional value, chevron when it opens a screen. Not [enabled]: a read-only value.
 * [subtitle]: a value too long to sit beside the title, shown under it.
 */
@Composable
fun NavRow(
    title: String, icon: ImageVector? = null, value: String? = null, color: Color? = null, chevron: Boolean = true, tag: String? = null,
    enabled: Boolean = true, subtitle: String? = null, onClick: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget + Spacing.s).clickable(enabled = enabled, onClick = onClick).padding(horizontal = Spacing.l)
            .then(if (tag != null) Modifier.testTag(tag) else Modifier),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        icon?.let { Icon(it, null, tint = color ?: Bije.palette.accent) }
        Column(Modifier.weight(1f)) {
            Text(title, color = color ?: MaterialTheme.colorScheme.onSurface)
            subtitle?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText) }
        }
        value?.let { Text(it, color = Bije.palette.secondaryText) }
        if (chevron) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = Bije.palette.secondaryText)
    }
}

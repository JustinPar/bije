package com.riento.bije.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

/** Design tokens, the iPhone's `Theme.swift` (colors from its asset catalog, light and dark). */
@Immutable
data class BijePalette(
    /** Accent, unread badges, links, filled buttons with white content. */
    val primary: Color,
    /** Tint for text buttons and links (lighter in dark mode so tinted text stays readable). */
    val accent: Color,
    /** Bot avatar, reply bars on incoming bubbles. */
    val secondary: Color,
    val bubbleOutgoing: Color,
    val bubbleIncoming: Color,
    /** Footer and deleted-message text on incoming bubbles; secondary text everywhere. */
    val secondaryText: Color,
    val onBrand: Color = Color.White,
    val failure: Color = Color(0xFFC8102E),
    val placeholder: Color,
    /** A card (link, file) on an incoming bubble: a raised surface, as the iPhone's `cardOnIncoming`. */
    val cardOnIncoming: Color,
    /** Bijoux: « À répondre » and the weekday of the date pill (AA on a 15 % tint of itself, like the iPhone). */
    val invitePink: Color,
    /** Bijoux: « ✓ J'y vais » and the confirmed answer button. */
    val goingGreen: Color,
    /** Bijoux: the other list tags (« Peut-être », « Annulé »). */
    val tagNeutral: Color,
    /** The date pill over a banner: white in light, a raised grey in dark that stands out from the card's body. */
    val pillSurface: Color,
    /** Its edge: none in light (the shadow does it), a faint light line in dark. */
    val pillBorder: Color,
    /** A notification dot without a number (« Groupes publics »): the iPhone's system red. */
    val notificationDot: Color,
) {
    /** A Bijou without a banner photo: the brand's two blues, diagonal (iPhone `Theme.brandGradient`). */
    val brandGradient: Brush get() = Brush.linearGradient(listOf(primary, secondary))

}

/** A Bijou without a banner photo in a list: one of these, picked by its id, so the rows differ (iPhone `bijouGradients`). */
fun BijePalette.bijouGradient(seed: String?): Brush {
    if (seed == null) return brandGradient
    val others = listOf(
        listOf(Color(0xFFFF8A5C), Color(0xFFE8467C), Color(0xFF7A3CFF)),
        listOf(Color(0xFF40C9A2), Color(0xFF2A7DE1)),
        listOf(Color(0xFFF7C948), Color(0xFFF0803C)),
    )
    val index = com.riento.bije.kit.presentation.AuthorColor.index(seed) % (others.size + 1)
    return if (index == 0) brandGradient else Brush.linearGradient(others[index - 1])
}

val LightPalette = BijePalette(
    primary = Color(0xFF1F4FFF), accent = Color(0xFF1F4FFF), secondary = Color(0xFF5F73FF),
    bubbleOutgoing = Color(0xFF1F4FFF), bubbleIncoming = Color(0xFFF2F2F7), secondaryText = Color(0xFF5F5F66),
    placeholder = Color(0x1F767680), cardOnIncoming = Color.White,
    invitePink = Color(0xFFAD1457), goingGreen = Color(0xFF1B6E2A), tagNeutral = Color(0xFF55555C),
    pillSurface = Color.White, pillBorder = Color.Transparent, notificationDot = Color(0xFFFF3B30),
)

val DarkPalette = BijePalette(
    primary = Color(0xFF4466FF), accent = Color(0xFF7A90FF), secondary = Color(0xFF6F82FF),
    bubbleOutgoing = Color(0xFF2F5BFF), bubbleIncoming = Color(0xFF1C1C1E), secondaryText = Color(0xFFA0A0A8),
    placeholder = Color(0x3D767680), cardOnIncoming = Color(0xFF2C2C2E),
    invitePink = Color(0xFFF48FB1), goingGreen = Color(0xFF81C784), tagNeutral = Color(0xFFA0A0A8),
    pillSurface = Color(0xFF3A3A3C), pillBorder = Color.White.copy(alpha = 0.22f), notificationDot = Color(0xFFFF453A),
)

val LocalPalette = staticCompositionLocalOf { LightPalette }

object Spacing {
    val xxs = 2.dp
    val xs = 4.dp
    val s = 8.dp
    val m = 12.dp
    val l = 16.dp
    val xl = 24.dp
    /** Between bubbles of one run (same author, < 2 min). */
    val inRun = 2.dp
    /** Before the first bubble of a run. */
    val betweenRuns = 10.dp
}

object Radius {
    val bubble = 18.dp
    val thumbnail = 14.dp
    val field = 20.dp
}

object Sizes {
    val listAvatar = 52.dp
    val bubbleAvatar = 28.dp
    val headerAvatar = 32.dp
    val profileAvatar = 88.dp
    val minTapTarget = 48.dp
    val thumbnailMaxWidth = 240.dp
    val thumbnailMaxHeight = 320.dp
    val bubbleSideInset = 48.dp
}

@Composable
fun BijeTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val palette = if (dark) DarkPalette else LightPalette
    val scheme = if (dark) {
        darkColorScheme(secondaryContainer = palette.primary.copy(alpha = 0.3f), onSecondaryContainer = Color.White, background = Color.Black, surface = Color.Black, primary = palette.primary, secondary = palette.secondary, onPrimary = Color.White, error = palette.failure)
    } else {
        lightColorScheme(secondaryContainer = palette.primary.copy(alpha = 0.15f), onSecondaryContainer = Color.Black, background = Color.White, surface = Color.White, primary = palette.primary, secondary = palette.secondary, onPrimary = Color.White, error = palette.failure)
    }
    androidx.compose.runtime.CompositionLocalProvider(LocalPalette provides palette) {
        MaterialTheme(colorScheme = scheme, content = content)
    }
}

/** Shortcut: `Bije.palette.primary`. */
object Bije {
    val palette: BijePalette @Composable get() = LocalPalette.current
}

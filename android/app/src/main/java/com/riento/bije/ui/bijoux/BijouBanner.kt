package com.riento.bije.ui.bijoux

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.riento.bije.kit.model.BannerDto
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.ui.components.MediaImage
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.bijouGradient
import java.time.Instant

/** The large date leaf: its size, so a banner leaves room under it. */
internal val PILL_LARGE_WIDTH = 46.dp
internal val PILL_LARGE_HEIGHT = 50.dp

/**
 * A Bijou's banner (iPhone `BijouBanner`): its photo, or a gradient without one (the brand's, or one picked by
 * [seed], the Bijou's id). With [showsPill], the date leaf sits astride the bottom edge on the start side, and the
 * banner is taller by half of it so what follows never runs under it.
 */
@Composable
fun BijouBanner(
    banner: BannerDto?, startsAt: Instant, height: Dp, modifier: Modifier = Modifier, showsPill: Boolean = false, seed: String? = null,
    thumbnail: Boolean = false,
) {
    Box(modifier.fillMaxWidth().height(if (showsPill) height + PILL_LARGE_HEIGHT / 2 else height)) {
        BannerPicture(banner, seed, Modifier.fillMaxWidth().height(height), thumbnail)
        if (showsPill) {
            BijouDatePill(startsAt, large = true, modifier = Modifier.align(Alignment.BottomStart).padding(start = 16.dp))
        }
    }
}

/** The photo or the gradient, cropped to [modifier]'s size. */
@Composable
fun BannerPicture(banner: BannerDto?, seed: String?, modifier: Modifier, thumbnail: Boolean = false) {
    val palette = Bije.palette
    if (banner != null) {
        MediaImage(banner.id, thumbnail = thumbnail, modifier = modifier.clearAndSetSemantics {}, contentScale = ContentScale.Crop)
    } else {
        Box(modifier.background(palette.bijouGradient(seed)))
    }
}

/**
 * The day of a Bijou: a calendar leaf, « SAM » over « 24 », on the card and the detail page ([large]); a small tag
 * « SAM 24 » on the corner of a list's tile.
 */
@Composable
fun BijouDatePill(startsAt: Instant, large: Boolean, modifier: Modifier = Modifier) {
    val palette = Bije.palette
    val pill = BijouRules.pill(startsAt)
    val spoken = Modifier.semantics(mergeDescendants = true) { contentDescription = pill.label }
    if (large) {
        Surface(
            modifier.size(PILL_LARGE_WIDTH, PILL_LARGE_HEIGHT).then(spoken), shape = RoundedCornerShape(10.dp), color = palette.pillSurface,
            shadowElevation = 2.dp, border = BorderStroke(1.dp, palette.pillBorder),
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center) {
                Text(pill.weekday, color = palette.invitePink, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clearAndSetSemantics {})
                Text(
                    pill.day, color = MaterialTheme.colorScheme.onSurface, fontSize = 20.sp, fontWeight = FontWeight.Bold, lineHeight = 22.sp,
                    modifier = Modifier.clearAndSetSemantics {},
                )
            }
        }
    } else {
        Surface(modifier.then(spoken), shape = RoundedCornerShape(5.dp), color = palette.pillSurface, shadowElevation = 1.dp, border = BorderStroke(1.dp, palette.pillBorder)) {
            Text(
                buildAnnotatedString {
                    withStyle(SpanStyle(color = palette.invitePink)) { append(pill.weekday + " ") }
                    withStyle(SpanStyle(color = MaterialTheme.colorScheme.onSurface)) { append(pill.day) }
                },
                fontSize = 10.sp, fontWeight = FontWeight.Bold, lineHeight = 12.sp,
                modifier = Modifier.padding(horizontal = 4.dp, vertical = 1.dp).clearAndSetSemantics {},
            )
        }
    }
}

/** A list tile: the banner's thumbnail (or gradient) with the small date tag on its corner. */
@Composable
fun BijouTile(banner: BannerDto?, startsAt: Instant, seed: String, size: Dp = 56.dp) {
    Box(Modifier.size(size + 4.dp)) {
        BannerPicture(
            banner, seed, Modifier.align(Alignment.BottomEnd).size(size).clip(RoundedCornerShape(12.dp)), thumbnail = true,
        )
        BijouDatePill(startsAt, large = false, modifier = Modifier.align(Alignment.TopStart).offset(y = 0.dp))
    }
}

/** A list tag: pink « À répondre », green « ✓ J'y vais », grey otherwise; « Annulé » struck through. */
@Composable
fun BijouTag(text: String, tone: BijouRules.TagTone, modifier: Modifier = Modifier, struck: Boolean = false) {
    val color = tagColor(tone)
    Text(
        text, modifier.clip(RoundedCornerShape(6.dp)).background(color.copy(alpha = TAG_TINT)).padding(horizontal = 6.dp, vertical = 1.dp),
        color = color, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold,
        textDecoration = if (struck) TextDecoration.LineThrough else null, maxLines = 1,
    )
}

/** Text colours on a tint of themselves. */
internal const val TAG_TINT = 0.15f

@Composable
internal fun tagColor(tone: BijouRules.TagTone): Color = when (tone) {
    BijouRules.TagTone.Invite -> Bije.palette.invitePink
    BijouRules.TagTone.Going -> Bije.palette.goingGreen
    BijouRules.TagTone.Neutral -> Bije.palette.tagNeutral
}

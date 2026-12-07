package com.riento.bije.ui.conversation

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import com.riento.bije.kit.model.LinkPreviewDto
import com.riento.bije.kit.model.webUrl
import com.riento.bije.ui.components.MediaImage
import java.net.URI

/** OpenGraph ratio, used when the server did not give the image size. */
private const val DEFAULT_RATIO = 1.91f
private val maxImageHeight = 180.dp
/** The card's width; a bubble with a card is as wide as it, its text wrapping to it. */
internal val maxCardWidth = 300.dp

/**
 * The card under a message that holds a link (iPhone `LinkPreviewCard`): image, site, title,
 * description. [tint] is the bubble's text color; [surface], set by the bubble, is the card's background
 * (raised on an incoming bubble, darker on mine, a tint of a custom style).
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun LinkPreviewCard(
    preview: LinkPreviewDto,
    tint: Color,
    family: FontFamily?,
    onLongPress: (() -> Unit)?,
    modifier: Modifier = Modifier,
    surface: Color = tint.copy(alpha = 0.1f),
) {
    val webUrl = preview.webUrl ?: return
    val uriHandler = LocalUriHandler.current
    val site = preview.siteName ?: host(preview.url)
    val title = preview.title ?: preview.url
    val secondary = tint.copy(alpha = 0.72f)
    Column(
        modifier
            .widthIn(max = maxCardWidth)
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(surface)
            .combinedClickable(
                onClick = { runCatching { uriHandler.openUri(webUrl) } },
                onLongClick = onLongPress,
            )
            .clearAndSetSemantics {
                contentDescription = listOfNotNull("Lien : $title", site).joinToString(", ")
                role = Role.Button
                testTag = "linkPreview"
            },
    ) {
        val image = preview.imageMediaId
        if (image != null) {
            val ratio = ratio(preview.imageWidth, preview.imageHeight)
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                MediaImage(
                    image, thumbnail = true,
                    Modifier.fillMaxWidth().height(min(maxWidth / ratio, maxImageHeight)),
                    contentScale = ContentScale.Crop,
                )
            }
        }
        Column(
            Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            val type = MaterialTheme.typography
            if (site != null) {
                Text(site, style = type.labelSmall, color = secondary, fontFamily = family, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(
                title, style = type.bodyMedium, fontWeight = FontWeight.SemiBold, color = tint, fontFamily = family,
                maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
            preview.description?.let {
                Text(it, style = type.bodySmall, color = secondary, fontFamily = family, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

private fun ratio(width: Int?, height: Int?): Float =
    if (width != null && height != null && width > 0 && height > 0) width.toFloat() / height else DEFAULT_RATIO

/** `www.exemple.fr` → `exemple.fr`, when the page names no site. */
private fun host(url: String): String? =
    runCatching { URI(url).host }.getOrNull()?.removePrefix("www.")?.takeIf { it.isNotEmpty() }

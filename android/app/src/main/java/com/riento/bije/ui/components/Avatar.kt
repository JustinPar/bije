package com.riento.bije.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Groups
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import com.riento.bije.kit.net.MediaAuth
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes

/** Server base URL for `GET /media/…`; null in previews and tests (images show a placeholder). */
val LocalMediaBaseUrl = compositionLocalOf<String?> { null }

sealed interface AvatarKind {
    data class Person(val name: String) : AvatarKind
    data object Group : AvatarKind
    data object Bot : AvatarKind
}

/**
 * Round avatar: photo if any, else initials; groups get their [emoji] or a people symbol, the bot sparkles (iPhone
 * `AvatarView`).
 */
@Composable
fun Avatar(kind: AvatarKind, mediaId: String? = null, size: Dp = Sizes.listAvatar, modifier: Modifier = Modifier, emoji: String? = null) {
    val palette = Bije.palette
    Box(modifier.size(size).clip(CircleShape).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
        when {
            kind == AvatarKind.Bot -> {
                Box(Modifier.size(size).background(palette.secondary))
                Icon(Icons.Filled.AutoAwesome, null, Modifier.size(size * 0.5f), tint = palette.onBrand)
            }
            mediaId != null -> MediaImage(mediaId, thumbnail = true, modifier = Modifier.size(size), contentScale = ContentScale.Crop)
            else -> {
                Box(Modifier.size(size).background(palette.primary.copy(alpha = 0.15f)))
                when {
                    // A line as tall as the letters keeps them centered, small avatars and large fonts included.
                    kind is AvatarKind.Person -> (size.value * 0.4f).sp.let {
                        Text(
                            initials(kind.name), fontSize = it, lineHeight = it, maxLines = 1, softWrap = false, fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                    }
                    // A line as tall as the glyph keeps it centered in the circle; one line, since the server
                    // accepts up to 16 characters, not only one emoji (the circle clips the rest).
                    emoji != null -> (size.value * 0.55f).sp.let {
                        Text(emoji, fontSize = it, lineHeight = it, maxLines = 1, softWrap = false)
                    }
                    else -> Icon(Icons.Filled.Groups, null, Modifier.size(size * 0.5f), tint = MaterialTheme.colorScheme.onSurface)
                }
            }
        }
    }
}

@Composable
fun Avatar(user: UserRecord?, size: Dp, modifier: Modifier = Modifier) = if (user?.isBot == true) {
    Avatar(AvatarKind.Bot, size = size, modifier = modifier)
} else {
    Avatar(AvatarKind.Person(user?.displayName ?: "?"), user?.avatarMediaId, size, modifier)
}

fun initials(name: String): String {
    val letters = name.split(" ").filter { it.isNotEmpty() }.take(2).map { it.substring(0, Character.charCount(it.codePointAt(0))) }
    return letters.joinToString("").uppercase().ifEmpty { "?" }
}

/** A photo from `GET /media/{id}` (or its thumbnail), with the Bearer header added by the app's image loader. */
@Composable
fun MediaImage(
    mediaId: String,
    thumbnail: Boolean,
    modifier: Modifier = Modifier,
    contentScale: ContentScale = ContentScale.Fit,
    contentDescription: String? = null,
    /** The loaded image's size in pixels (the photo viewer fits its zoom to it). */
    onImageSize: ((width: Float, height: Float) -> Unit)? = null,
) {
    val base = LocalMediaBaseUrl.current
    if (base == null) {
        Box(modifier.background(Bije.palette.placeholder))
        return
    }
    AsyncImage(
        model = MediaAuth.url(base, mediaId, thumbnail),
        contentDescription = contentDescription,
        modifier = modifier.background(Bije.palette.placeholder),
        contentScale = contentScale,
        onSuccess = onImageSize?.let { report -> { report(it.painter.intrinsicSize.width, it.painter.intrinsicSize.height) } },
    )
}

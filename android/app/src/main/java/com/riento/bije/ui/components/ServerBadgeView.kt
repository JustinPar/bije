package com.riento.bije.ui.components

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import com.riento.bije.kit.accounts.ServerBadge
import java.io.File

/** `#rrggbb` as a colour; the palette's blue for anything else. */
fun badgeColor(hex: String): Color = runCatching {
    Color(android.graphics.Color.parseColor(if (hex.startsWith("#")) hex else "#$hex"))
}.getOrDefault(Color(0xFF2450FF))

/**
 * A server's badge (multi-server): my image, else its logo, else its letter on its colour, in a circle. Its
 * description is the server's short name.
 */
@Composable
fun ServerBadgeView(badge: ServerBadge, size: Dp, modifier: Modifier = Modifier, ring: Color? = null) {
    val ringed = if (ring != null) modifier.border(1.5.dp, ring, CircleShape) else modifier
    Box(
        ringed.size(size).clip(CircleShape).background(badgeColor(badge.color))
            .semantics { contentDescription = badge.shortName }.testTag("badge.${badge.accountId}"),
        contentAlignment = Alignment.Center,
    ) {
        val image: Any? = badge.imagePath?.let(::File)?.takeIf { it.exists() } ?: badge.logoUrl
        Text(badge.letter, color = Color.White, fontWeight = FontWeight.Bold, fontSize = (size.value * 0.5f).sp, lineHeight = (size.value * 0.5f).sp)
        if (image != null) {
            AsyncImage(image, null, Modifier.size(size), contentScale = ContentScale.Crop)
        }
    }
}

/** The badge on the corner of a conversation's (or a Bijou's) avatar, ringed with the background. */
@Composable
fun BoxScope.CornerBadge(badge: ServerBadge?, avatarSize: Dp) {
    badge ?: return
    val size = (avatarSize.value * 0.4f).dp
    ServerBadgeView(
        badge, size, Modifier.align(Alignment.BottomEnd).offset(x = 2.dp, y = 2.dp), ring = MaterialTheme.colorScheme.background,
    )
}

/** My own image of a server (« Sur cet appareil »), kept in the app's files, one per account. */
object ServerImages {
    private fun dir(context: Context) = File(context.filesDir, "server-images")

    /** A new file name at each change, so the image cache never shows the previous one. */
    fun save(context: Context, accountId: String, jpeg: ByteArray): String {
        remove(context, accountId)
        val file = File(dir(context), "$accountId-${System.currentTimeMillis()}.jpg")
        file.parentFile?.mkdirs()
        file.writeBytes(jpeg)
        return file.path
    }

    fun remove(context: Context, accountId: String) {
        dir(context).listFiles { f -> f.name.startsWith("$accountId-") }?.forEach { it.delete() }
    }
}

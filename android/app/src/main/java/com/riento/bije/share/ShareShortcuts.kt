package com.riento.bije.share

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.createBitmap
import androidx.core.graphics.drawable.IconCompat
import coil3.ImageLoader
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.toBitmap
import com.riento.bije.MainActivity
import com.riento.bije.R
import com.riento.bije.kit.accounts.UnifiedList
import com.riento.bije.kit.net.MediaAuth
import com.riento.bije.kit.presentation.ShareSuggestions
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.kit.store.shareSuggestions
import com.riento.bije.push.MessageNotifications
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The conversations Android offers straight in its share sheet (« Direct Share », spec
 * `2026-10-16-share-to-bije-design.md`, « Conversations dans la feuille du système »): one shortcut each, matched to
 * [ShareActivity] by `res/xml/shortcuts.xml`. A long press on the app's icon shows them too, and opens the
 * conversation. They stay on the device, with a name and a picture, never a message.
 */
class ShareShortcuts(
    private val context: Context,
    /** The running sessions, by account id (multi-server). */
    private val sessions: StateFlow<Map<String, LiveSession>>,
    private val images: () -> ImageLoader,
) {
    /** Held while the system's list changes: nothing of an account is written once its logout has erased it. */
    private val lock = Any()

    /** While the process lives: each message sent moves its conversation up in the system's ranking. */
    fun run(scope: CoroutineScope) {
        scope.launch {
            sessions.collectLatest { lives ->
                coroutineScope {
                    for ((account, live) in lives) launch { live.sentTo.collect { sent(account, live, it) } }
                }
            }
        }
    }

    /**
     * The app leaves the screen, so before any share: the recent conversations of every account replace the previous
     * ones.
     */
    suspend fun publish() = guarded {
        val lives = sessions.value
        val recent = UnifiedList.merge(lives.mapValues { (_, live) -> live.store.shareSuggestions(live.me) }, lives.keys.toList())
            .take(minOf(ShareSuggestions.MAX_OFFERED, ShortcutManagerCompat.getMaxShortcutCountPerActivity(context)))
        val built = recent.mapIndexed { rank, (account, item) -> account to shortcut(item, account, lives.getValue(account), rank).build() }
        synchronized(lock) {
            // An account may have gone while the pictures were loading.
            val shortcuts = built.filter { (account, _) -> isCurrent(account, lives.getValue(account)) }.map { it.second }
            // Left, deleted or blocked since: the system may keep a long-lived one that is only replaced.
            remove(offered().map { it.id } - shortcuts.map { it.id }.toSet())
            ShortcutManagerCompat.setDynamicShortcuts(context, shortcuts)
        }
    }

    /** I sent a message to [conversationId], from the app or from « Envoyer à… ». */
    suspend fun sent(accountId: String, live: LiveSession, conversationId: String) = guarded {
        val item = live.store.shareSuggestions(live.me).firstOrNull { it.id == conversationId } ?: return@guarded
        val builder = shortcut(item, accountId, live, rank = 0)
        if (item.isGroup) {
            builder.addCapabilityBinding(SEND_MESSAGE, "message.recipient.@type", listOf("Audience"))
        } else {
            builder.addCapabilityBinding(SEND_MESSAGE)
        }
        synchronized(lock) { if (isCurrent(accountId, live)) ShortcutManagerCompat.pushDynamicShortcut(context, builder.build()) }
    }

    /** The account is gone: none of its conversations stays in the system's sheet; the other accounts' do. */
    fun forget(accountId: String) {
        synchronized(lock) {
            try {
                remove(offered().filter { it.intent.getStringExtra(MessageNotifications.EXTRA_ACCOUNT_ID) == accountId }.map { it.id })
            } catch (e: Exception) {
                Log.e(TAG, "conversations still offered in the share sheet", e)
            }
        }
    }

    private fun isCurrent(accountId: String, live: LiveSession) = sessions.value[accountId] === live

    private fun offered(): List<ShortcutInfoCompat> =
        ShortcutManagerCompat.getShortcuts(context, ShortcutManagerCompat.FLAG_MATCH_DYNAMIC or ShortcutManagerCompat.FLAG_MATCH_CACHED)

    /** The published ones, and those the system kept after they were replaced. */
    private fun remove(ids: List<String>) {
        if (ids.isEmpty()) return
        ShortcutManagerCompat.removeDynamicShortcuts(context, ids)
        ShortcutManagerCompat.removeLongLivedShortcuts(context, ids)
    }

    /** The system refuses while the phone is locked after a restart, or past its rate: the next pass catches up. */
    private suspend fun guarded(work: suspend () -> Unit) = withContext(Dispatchers.IO) {
        try {
            work()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "conversations not offered in the share sheet", e)
        }
    }

    private suspend fun shortcut(item: ConversationListItem, accountId: String, live: LiveSession, rank: Int) =
        ShortcutInfoCompat.Builder(context, item.id)
            .setShortLabel(item.title.ifBlank { "Conversation" })
            .setIcon(IconCompat.createWithAdaptiveBitmap(icon(item, live)))
            .setIntent(
                Intent(context, MainActivity::class.java).setAction(MessageNotifications.ACTION_OPEN)
                    .putExtra(MessageNotifications.EXTRA_CONVERSATION_ID, item.id)
                    .putExtra(MessageNotifications.EXTRA_ACCOUNT_ID, accountId),
            )
            .setCategories(setOf(CATEGORY))
            .setLongLived(true)
            .setRank(rank)

    /** The conversation's photo, else its placeholder. */
    private suspend fun icon(item: ConversationListItem, live: LiveSession): Bitmap {
        val side = (ICON_DP * context.resources.displayMetrics.density).roundToInt()
        val photo = item.avatarMediaId?.let { mediaId ->
            val request = ImageRequest.Builder(context).data(MediaAuth.url(live.serverUrl, mediaId, thumbnail = true)).allowHardware(false).build()
            (images().execute(request) as? SuccessResult)?.image?.toBitmap()
        }
        return ShortcutIcon.draw(context, side, photo, ShareSuggestions.placeholder(item.isGroup, item.title, item.avatarEmoji))
    }

    companion object {
        /** Same as in `res/xml/shortcuts.xml`. */
        const val CATEGORY = "com.riento.bije.category.SHARE_TARGET"
        private const val SEND_MESSAGE = "actions.intent.SEND_MESSAGE"
        private const val ICON_DP = 108
        private const val TAG = "Bije"
    }
}

/** An adaptive icon: the system cuts its shape in the middle two thirds, so the picture fits there. */
internal object ShortcutIcon {
    private const val BRAND = 0xFF1F4FFF.toInt()
    private const val VISIBLE = 72f / 108f

    fun draw(context: Context, side: Int, photo: Bitmap?, placeholder: ShareSuggestions.Placeholder): Bitmap {
        val bitmap = createBitmap(side, side)
        val canvas = Canvas(bitmap)
        // The avatars' tint, opaque.
        canvas.drawColor(Color.WHITE)
        canvas.drawColor(BRAND and 0x00FFFFFF or (0x26 shl 24))
        val visible = side * VISIBLE
        when {
            photo != null -> drawPhoto(canvas, photo, side, visible)
            placeholder is ShareSuggestions.Placeholder.Emoji -> write(canvas, placeholder.emoji, visible * 0.5f, visible)
            placeholder is ShareSuggestions.Placeholder.Initials -> write(canvas, placeholder.initials, visible * 0.38f, visible)
            else -> ContextCompat.getDrawable(context, R.drawable.ic_shortcut_group)?.run {
                val half = (visible * 0.28f).roundToInt()
                setBounds(side / 2 - half, side / 2 - half, side / 2 + half, side / 2 + half)
                draw(canvas)
            }
        }
        return bitmap
    }

    /** Cropped to a square, over the visible part. */
    private fun drawPhoto(canvas: Canvas, photo: Bitmap, side: Int, visible: Float) {
        val scale = visible / minOf(photo.width, photo.height)
        val width = photo.width * scale
        val height = photo.height * scale
        val edge = (side - visible) / 2
        canvas.save()
        canvas.clipRect(edge, edge, side - edge, side - edge)
        canvas.drawBitmap(
            photo, null, RectF((side - width) / 2, (side - height) / 2, (side + width) / 2, (side + height) / 2),
            Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG),
        )
        canvas.restore()
    }

    /** One centered line, shrunk to fit: the server accepts up to 16 characters as a group's emoji. */
    private fun write(canvas: Canvas, text: String, size: Float, visible: Float) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = BRAND
            textAlign = Paint.Align.CENTER
            textSize = size
            typeface = Typeface.DEFAULT_BOLD
        }
        val width = paint.measureText(text)
        val widest = visible * 0.8f
        if (width > widest) paint.textSize = size * widest / width
        val middle = canvas.width / 2f
        canvas.drawText(text, middle, middle - (paint.ascent() + paint.descent()) / 2, paint)
    }
}

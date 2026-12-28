package com.riento.bije.push

import android.Manifest
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.service.notification.StatusBarNotification
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.os.bundleOf
import com.riento.bije.MainActivity
import com.riento.bije.R
import com.riento.bije.kit.presentation.PushPayload
import com.riento.bije.kit.presentation.ReadNotifications

/**
 * The notifications of new messages (#74). FCM pushes carry data only, so the app builds them:
 * one per message (tag = conversation, id from its `seq`), grouped per conversation under a
 * summary, and removed once read here or on another device (BijeKit `ReadNotifications`, #82).
 */
class MessageNotifications(private val context: Context) {
    companion object {
        const val CHANNEL_ID = "messages"

        /** The tap's intent opens the app on this conversation (MainActivity). */
        const val ACTION_OPEN = "com.riento.bije.action.OPEN_CONVERSATION"
        const val EXTRA_CONVERSATION_ID = "conversation_id"

        /** The account (multi-server) a tap opens the conversation or the Bijou in; absent in older notifications. */
        const val EXTRA_ACCOUNT_ID = "account_id"
        private const val FALLBACK_TAG = "fallback"

        /** A Bijou notice's tap opens the Bijou (invitation, reminders, change, cancellation). */
        const val ACTION_OPEN_BIJOU = "com.riento.bije.action.OPEN_BIJOU"
        const val EXTRA_BIJOU_ID = "bijou_id"
        const val BIJOU_CHANNEL_ID = "bijoux"

        /**
         * A suggestion's conversation, kept apart from [EXTRA_CONVERSATION_ID]: a read never removes it (it has no
         * `seq`, and is no summary).
         */
        private const val EXTRA_SUGGESTION_CONVERSATION = "suggestion_conversation_id"

        /** Only in a single message's tap (#50): the conversation opens on it. The summary's opens as usual. */
        const val EXTRA_MESSAGE_ID = "message_id"

        /** In each message notification's extras; the summary has none. */
        private const val EXTRA_SEQ = "seq"
        private const val SUMMARY_ID = 0

        /** The app's blue (`BijeTheme` primary). */
        private const val BRAND_COLOR = 0xFF1F4FFF.toInt()

        /** Where a tap's intent opens the app; null for any other intent. */
        fun target(intent: Intent): Target? {
            val account = intent.getStringExtra(EXTRA_ACCOUNT_ID)?.takeIf { it.isNotBlank() }
            if (intent.action == ACTION_OPEN_BIJOU) return intent.getStringExtra(EXTRA_BIJOU_ID)?.takeIf { it.isNotBlank() }?.let { Target.Bijou(it, account) }
            if (intent.action != ACTION_OPEN) return null
            val conversationId = intent.getStringExtra(EXTRA_CONVERSATION_ID)?.takeIf { it.isNotBlank() } ?: return null
            return Target.Conversation(conversationId, intent.getStringExtra(EXTRA_MESSAGE_ID)?.takeIf { it.isNotBlank() }, account)
        }
    }

    /** What a tap opens. */
    sealed interface Target {
        /** A conversation, on [messageId] when set (a single message's notification, #50). */
        data class Conversation(val conversationId: String, val messageId: String? = null, val accountId: String? = null) : Target

        /** A Bijou's page. */
        data class Bijou(val bijouId: String, val accountId: String? = null) : Target
    }

    private val manager = NotificationManagerCompat.from(context)

    /** [unreadTotal]: every account's unread messages, the launcher's count (multi-server: the app computes it). */
    fun show(accountId: String?, message: PushPayload.Message, unreadTotal: Int = 0) {
        // Refused (Android 13+), or notifications turned off in the system settings.
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        manager.createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_HIGH).setName("Messages").build(),
        )
        val conversationId = message.conversationId
        val group = "conversation:$conversationId"
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(BRAND_COLOR)
            .setContentTitle(message.title)
            .setContentText(message.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(message.body))
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(openIntent(Target.Conversation(conversationId, message.messageId, accountId), requestCode = "$conversationId/${message.seq}".hashCode()))
            .setGroup(group)
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .setNumber(unreadTotal)
            .addExtras(bundleOf(EXTRA_CONVERSATION_ID to conversationId, EXTRA_SEQ to message.seq, EXTRA_ACCOUNT_ID to accountId))
            .build()
        val summary = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(BRAND_COLOR)
            .setContentTitle(message.title)
            .setContentText(message.body)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setAutoCancel(true)
            .setContentIntent(openIntent(Target.Conversation(conversationId, accountId = accountId), requestCode = conversationId.hashCode()))
            .setGroup(group)
            .setGroupSummary(true)
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .addExtras(bundleOf(EXTRA_CONVERSATION_ID to conversationId, EXTRA_ACCOUNT_ID to accountId))
            .build()
        // seq starts at 1, so a message never takes the summary's id.
        manager.notify(conversationId, message.seq.hashCode(), notification)
        manager.notify(conversationId, SUMMARY_ID, summary)
    }

    /**
     * A Bijou notice (invitation, reminders, change, cancellation; no mute rule, the server decides): one per Bijou,
     * the latest replacing the previous, in its own « Bijoux » channel. A read never removes it. Its tap opens the Bijou.
     */
    fun showBijou(accountId: String?, notice: PushPayload.Bijou) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        manager.createNotificationChannel(
            NotificationChannelCompat.Builder(BIJOU_CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_HIGH).setName("Bijoux").build(),
        )
        val intent = Intent(context, MainActivity::class.java).setAction(ACTION_OPEN_BIJOU).putExtra(EXTRA_BIJOU_ID, notice.bijouId)
            .putExtra(EXTRA_ACCOUNT_ID, accountId)
        val notification = NotificationCompat.Builder(context, BIJOU_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(BRAND_COLOR)
            .setContentTitle(notice.title)
            .setContentText(notice.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(notice.body))
            .setCategory(NotificationCompat.CATEGORY_EVENT)
            .addExtras(bundleOf(EXTRA_ACCOUNT_ID to accountId))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(
                PendingIntent.getActivity(
                    context, "bijou:${notice.bijouId}".hashCode(), intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .build()
        manager.notify("bijou:${notice.bijouId}", 1, notification)
    }

    /**
     * « Qui est chaud ? » (to the proposer only): its tap opens the conversation, where the suggestion bar waits. Kept
     * out of the read rule: it has no message behind it.
     */
    fun showSuggestion(accountId: String?, suggestion: PushPayload.BijouSuggestion) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        manager.createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_HIGH).setName("Messages").build(),
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(BRAND_COLOR)
            .setContentTitle(suggestion.title)
            .setContentText(suggestion.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(suggestion.body))
            .setCategory(NotificationCompat.CATEGORY_RECOMMENDATION)
            .setAutoCancel(true)
            .setContentIntent(
                openIntent(Target.Conversation(suggestion.conversationId, accountId = accountId), requestCode = "suggestion:${suggestion.conversationId}".hashCode()),
            )
            .addExtras(bundleOf(EXTRA_SUGGESTION_CONVERSATION to suggestion.conversationId, EXTRA_ACCOUNT_ID to accountId))
            .build()
        manager.notify("suggestion:${suggestion.conversationId}", 1, notification)
    }

    /**
     * After every sync, local read and `read` push: the notifications of the messages read go. A
     * summary goes when its conversation has nothing unread, or no message notification left.
     */
    fun removeRead(positions: Map<String, ReadNotifications.Position>, accountId: String? = null) {
        // « Nouveau message sur Bije » of this account goes once it has nothing left to read.
        if (accountId != null && positions.values.none { it.lastSeq > it.lastReadSeq }) manager.cancel(fallbackTag(accountId), 1)
        val delivered = delivered()
        val gone = ReadNotifications.toRemove(delivered.map { it.second }, positions).toSet()
        val withMessages = delivered.map { it.second }.filter { it.seq != null && it.id !in gone }.map { it.conversationId }.toSet()
        for ((notification, entry) in delivered) {
            val orphanSummary = entry.seq == null && entry.conversationId !in withMessages
            if (entry.id in gone || orphanSummary) manager.cancel(notification.tag, notification.id)
        }
    }

    /**
     * A relayed push whose box did not open (#13), for a key of [accountId]: « Nouveau message sur Bije », one per
     * account at a time, opening the app on the list. It goes with a read of that account, or its removal.
     */
    fun showFallback(accountId: String) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        manager.createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_HIGH).setName("Messages").build(),
        )
        val intent = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_MAIN)
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(BRAND_COLOR)
            .setContentTitle(com.riento.bije.kit.push.IncomingPush.FALLBACK_TITLE)
            .setContentText(com.riento.bije.kit.push.IncomingPush.FALLBACK_BODY)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .addExtras(bundleOf(EXTRA_ACCOUNT_ID to accountId))
            .setContentIntent(
                PendingIntent.getActivity(context, fallbackTag(accountId).hashCode(), intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE),
            )
            .build()
        manager.notify(fallbackTag(accountId), 1, notification)
    }

    private fun fallbackTag(accountId: String) = "$FALLBACK_TAG:$accountId"

    /**
     * The launcher's count (every account's unread) after a sync: set again on the message notifications shown,
     * without sound nor vibration.
     */
    fun refreshCount(total: Int) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        for (shown in manager.activeNotifications) {
            val notification = shown.notification
            if (!notification.extras.containsKey(EXTRA_SEQ) || notification.number == total) continue
            val builder = android.app.Notification.Builder.recoverBuilder(context, notification).setNumber(total).setOnlyAlertOnce(true)
            runCatching { manager.notify(shown.tag, shown.id, builder.build()) }
        }
    }

    /** Logout or revoked device: no preview of the wiped account may stay (nor be tapped). */
    fun removeAll() = manager.cancelAll()

    /** One account removed (multi-server): its notifications only, « Nouveau message sur Bije » included. */
    fun removeAccount(accountId: String) {
        manager.cancel(fallbackTag(accountId), 1)
        for (notification in manager.activeNotifications) {
            if (notification.notification.extras.getString(EXTRA_ACCOUNT_ID) == accountId) manager.cancel(notification.tag, notification.id)
        }
    }

    /** Account 1 removed: the notifications posted before the migration, which name no account, go too. */
    fun removeWithoutAccount() {
        for (notification in manager.activeNotifications) {
            if (notification.notification.extras.getString(EXTRA_ACCOUNT_ID) == null) manager.cancel(notification.tag, notification.id)
        }
    }

    private fun delivered(): List<Pair<StatusBarNotification, ReadNotifications.Delivered>> =
        manager.activeNotifications.mapNotNull { notification ->
            val extras = notification.notification.extras
            val conversationId = extras.getString(EXTRA_CONVERSATION_ID) ?: return@mapNotNull null
            val seq = if (extras.containsKey(EXTRA_SEQ)) extras.getLong(EXTRA_SEQ) else null
            notification to ReadNotifications.Delivered("${notification.tag}/${notification.id}", conversationId, seq)
        }

    /**
     * Extras do not tell PendingIntents apart: each message and the summary get their own
     * [requestCode], or the last one posted would overwrite the others' message id.
     */
    private fun openIntent(target: Target.Conversation, requestCode: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java)
            .setAction(ACTION_OPEN)
            .putExtra(EXTRA_CONVERSATION_ID, target.conversationId)
        target.accountId?.let { intent.putExtra(EXTRA_ACCOUNT_ID, it) }
        target.messageId?.let { intent.putExtra(EXTRA_MESSAGE_ID, it) }
        return PendingIntent.getActivity(
            context, requestCode, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}

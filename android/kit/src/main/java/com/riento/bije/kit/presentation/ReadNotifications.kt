package com.riento.bije.kit.presentation

/**
 * Which delivered notifications to remove once their message is read, here or on another device
 * (BijeKit `ReadNotifications`, #82). Same rule as the unread count: a notification goes when its
 * message stops counting as unread. Its conversation and its message's `seq` are kept in the
 * notification's extras (`conversation_id`, `seq` of the FCM data).
 */
object ReadNotifications {
    /** [seq] is null for a notification that stands for the whole conversation (its group summary). */
    data class Delivered(val id: String, val conversationId: String, val seq: Long?)

    /** My read position in a conversation. */
    data class Position(val lastReadSeq: Long, val lastSeq: Long)

    /**
     * A notification goes once my read position reaches its message; one without `seq` once the
     * conversation has nothing unread. A conversation the store does not know yet (its push came
     * before the sync) has no position, so its notifications stay.
     */
    fun toRemove(delivered: List<Delivered>, positions: Map<String, Position>): List<String> =
        delivered.filter { notification ->
            val position = positions[notification.conversationId] ?: return@filter false
            (notification.seq ?: position.lastSeq) <= position.lastReadSeq
        }.map { it.id }

    /**
     * A push is shown only for a conversation of the signed-in account (the store knows it, after the
     * sync the push triggers) and a message still unread. A push for another account (a token left on
     * a device row of a previous session) or for a message read meanwhile shows nothing.
     */
    fun shouldShow(conversationId: String, seq: Long, positions: Map<String, Position>): Boolean =
        positions[conversationId]?.let { seq > it.lastReadSeq } ?: false
}

/** The data of an FCM push (API contract section 7b). Every value comes as a string. */
sealed interface PushPayload {
    /**
     * A new message: the server already applied mute and mentions, so the app shows it. [messageId]
     * opens the conversation on it when tapped (#50); null from a server older than that.
     */
    data class Message(
        val title: String,
        val body: String,
        val conversationId: String,
        val seq: Long,
        val messageId: String? = null,
    ) : PushPayload

    /** Something was read on another device: sync, then remove the notifications of what was read. */
    data object Read : PushPayload

    /**
     * A Bijou notice (invitation, reminders, change, cancellation): touching it opens the Bijou. Never removed by a
     * read (no conversation, no `seq`).
     */
    data class Bijou(val bijouId: String, val title: String, val body: String) : PushPayload

    /**
     * « Qui est chaud ? »: a `message` push with its `conversation_id` and no `seq`. Touching it opens the
     * conversation, where the suggestion bar waits. A `/rappelperso` come due (#285, `⏰ Rappel` / its text) has the
     * same shape and opens its conversation the same way.
     */
    data class BijouSuggestion(val conversationId: String, val title: String, val body: String) : PushPayload

    companion object {
        /** null for a type this version does not know, or a push missing a field. */
        fun parse(data: Map<String, String>): PushPayload? = when (data["type"]) {
            "message" -> {
                val conversationId = data["conversation_id"]?.takeIf { it.isNotBlank() }
                val seq = data["seq"]?.toLongOrNull()
                when {
                    conversationId == null -> null
                    seq == null -> if (data["seq"].isNullOrBlank()) BijouSuggestion(conversationId, data["title"].orEmpty(), data["body"].orEmpty()) else null
                    else -> {
                        val messageId = data["message_id"]?.takeIf { it.isNotBlank() }
                        Message(data["title"].orEmpty(), data["body"].orEmpty(), conversationId, seq, messageId)
                    }
                }
            }
            "bijou" -> data["bijou_id"]?.takeIf { it.isNotBlank() }?.let { Bijou(it, data["title"].orEmpty(), data["body"].orEmpty()) }
            "read" -> Read
            else -> null
        }
    }
}

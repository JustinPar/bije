package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.session.graphemeCount
import java.time.Duration
import java.time.Instant

/**
 * The device's own notification for a message that came over the live socket while Bije was not
 * in the foreground: the server pushes nothing to a device it sees online, so without it a visible
 * but unfocused window would never alert. Same text and the same mute rule as the push
 * (`server/src/push/fanout.rs`): a muted conversation stays silent unless the message mentions me.
 */
object LocalAlert {
    data class Content(val messageId: String, val conversationId: String, val title: String, val body: String)

    /** The push's `BODY_MAX_CHARS`. */
    const val BODY_MAX_CHARS = 180

    /** Older messages came with a catch-up sync: they were pushed already, or are stale. */
    const val MAX_AGE_SECONDS = 120L

    data class Conversation(val kind: String, val title: String?, val mutedUntil: Instant?)

    /**
     * null: no notification (mine, a system line, too old, or muted without a mention of me).
     * [memberNames]: the conversation's people, so that « @Marie Claire » does not count as « @Marie ».
     */
    fun content(
        message: MessageDto,
        me: String,
        myName: String?,
        memberNames: List<String>,
        authorName: String,
        authorIsHuman: Boolean,
        conversation: Conversation,
        now: Instant = Instant.now(),
        /**
         * The members' names in this group by user id (#261): when given, it decides whether I am mentioned, nicknames
         * included, a real name winning a tie ([Mentions.mentioned]); [memberNames] is then unused.
         */
        people: Map<String, MemberName>? = null,
    ): Content? {
        if (message.authorId == me || message.kind == "system" || message.deletedAt != null) return null
        if (Duration.between(message.createdAt, now) > Duration.ofSeconds(MAX_AGE_SECONDS)) return null
        // A poll is read by its question, not by the fallback body written for older apps (as the push).
        val text = if (message.kind == "poll") PollRules.question(message.poll, message.body) else message.body
        // Only a person's message mentions (as on the server: the bot's never do).
        val mentioned = authorIsHuman && myName != null &&
            if (people != null) {
                me in Mentions.mentioned(text, people)
            } else {
                Mentions.ranges(text, memberNames + myName).any { text.substring(it).drop(1).equals(myName, ignoreCase = true) }
            }
        val muted = conversation.mutedUntil?.let { it > now } ?: false
        if (muted && !mentioned) return null

        // « Martin (via son IA) » when the author's agent wrote it, as the push says (`agent_author`).
        val author = if (message.viaAgent) "$authorName (via son IA)" else authorName
        val group = if (conversation.kind == "group") conversation.title else null
        val title = when {
            mentioned && group != null -> "$author te mentionne dans $group"
            mentioned -> "$author te mentionne"
            group != null -> "$author dans $group"
            else -> author
        }
        val body = when (message.kind) {
            "image" -> if (message.image?.animated == true) GifText.PREVIEW else "📷 Photo"
            "voice" -> Voice.preview(message.voice?.durationMs)
            else -> {
                // A file shows its name, as the push does, never its caption.
                val shown = when (message.kind) {
                    "file" -> FileAttachment.preview(message.file?.name)
                    "video" -> VideoRules.preview(message.body, message.video?.durationMs)
                    "poll" -> "📊 $text"
                    else -> message.body
                }
                if (shown.graphemeCount() > BODY_MAX_CHARS) graphemePrefix(shown, BODY_MAX_CHARS) + "…" else shown
            }
        }
        return Content(message.id, message.conversationId, title, body)
    }
}

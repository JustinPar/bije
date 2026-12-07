package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.MemberRow
import com.riento.bije.kit.store.ReadReceipt
import java.time.Instant

/**
 * « Qui a lu » of one message (spec 2026-10-14-read-by-design.md, cases `contract/cases/read_by.json`).
 * Its audience: the current human members (no AI) but its author, who were there when it was sent
 * (`joinedAt <= createdAt`; the server starts a newcomer at the end of the conversation, which would
 * otherwise make them a reader of the whole history). They read it when `lastReadSeq >= seq`.
 * The receipt under my bubbles ([receipt]) counts the same audience, so the two never disagree.
 */
data class ReadBy(
    /**
     * Me first, then by lowercased name (plain comparison, not a collator: the same order on every client),
     * then by user id between equal names.
     */
    val read: List<MemberRow>,
    val unread: List<MemberRow>,
) {
    /** Nobody else was in the conversation when the message was sent. */
    val isEmpty: Boolean get() = read.isEmpty() && unread.isEmpty()

    companion object {
        /** Who can read a message of [authorId] sent at [createdAt], in [members]' order. */
        fun audience(members: List<MemberRow>, authorId: String, createdAt: Instant): List<MemberRow> =
            members.filter { it.user?.isBot != true && it.user?.isSystem != true && it.id != authorId && it.member.joinedAt <= createdAt }

        fun hasRead(member: MemberRow, seq: Long): Boolean = member.member.lastReadSeq >= seq

        fun of(members: List<MemberRow>, authorId: String, seq: Long, createdAt: Instant, me: String): ReadBy {
            val (read, unread) = audience(members, authorId, createdAt)
                .sortedWith(compareBy({ if (it.id == me) 0 else 1 }, { it.displayName.lowercase() }, { it.id }))
                .partition { hasRead(it, seq) }
            return ReadBy(read, unread)
        }

        /** « Lu », « Lu par n » under one of my bubbles: the [of] lists, counted. */
        fun receipt(members: List<MemberRow>, authorId: String, seq: Long, createdAt: Instant): ReadReceipt {
            val audience = audience(members, authorId, createdAt)
            return ReadReceipt(audience.count { hasRead(it, seq) }, audience.size)
        }
    }
}

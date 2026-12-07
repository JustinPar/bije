package com.riento.bije.kit.presentation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ReadNotificationsTest {
    private fun position(lastReadSeq: Long, lastSeq: Long) = ReadNotifications.Position(lastReadSeq, lastSeq)

    @Test
    fun notificationsGoUpToTheReadPosition() {
        val delivered = (1L..5L).map { ReadNotifications.Delivered("n$it", "g", it) }
        assertEquals(
            "read the first 2 of 5: only their notifications go",
            listOf("n1", "n2"), ReadNotifications.toRemove(delivered, mapOf("g" to position(2, 5))),
        )
    }

    @Test
    fun notificationsWithoutSeqWaitForTheWholeConversation() {
        val summary = listOf(ReadNotifications.Delivered("summary", "g", null))
        assertEquals(emptyList<String>(), ReadNotifications.toRemove(summary, mapOf("g" to position(2, 5))))
        assertEquals(listOf("summary"), ReadNotifications.toRemove(summary, mapOf("g" to position(5, 5))))
    }

    @Test
    fun notificationsOfAnUnknownConversationStay() {
        val delivered = listOf(ReadNotifications.Delivered("n1", "new", 1))
        assertEquals(emptyList<String>(), ReadNotifications.toRemove(delivered, mapOf("g" to position(9, 9))))
    }

    @Test
    fun aPushForAMessageAlreadyReadIsNotShown() {
        val positions = mapOf("g" to position(4, 6))
        assertFalse(ReadNotifications.shouldShow("g", 4, positions))
        assertTrue(ReadNotifications.shouldShow("g", 5, positions))
        assertFalse("not a conversation of this account: never shown", ReadNotifications.shouldShow("other", 1, positions))
    }

    @Test
    fun messagePushIsParsedFromStrings() {
        val data = mapOf(
            "type" to "message", "title" to "Léa dans Famille", "body" to "Salut", "badge" to "3",
            "conversation_id" to "g", "seq" to "42",
        )
        assertEquals("a server older than #50", PushPayload.Message("Léa dans Famille", "Salut", "g", 42), PushPayload.parse(data))
    }

    @Test
    fun messagePushCarriesItsMessageId() {
        val data = mapOf("type" to "message", "title" to "Léa", "body" to "Salut", "conversation_id" to "g", "seq" to "42")
        assertEquals("m-1", (PushPayload.parse(data + ("message_id" to "m-1")) as PushPayload.Message).messageId)
        assertNull("blank", (PushPayload.parse(data + ("message_id" to "")) as PushPayload.Message).messageId)
    }

    @Test
    fun readPushAndUnusablePushes() {
        assertEquals(PushPayload.Read, PushPayload.parse(mapOf("type" to "read", "badge" to "0")))
        assertNull("unknown type", PushPayload.parse(mapOf("type" to "typing")))
        assertNull("no type", PushPayload.parse(emptyMap()))
        assertEquals(
            "a suggestion: a message push without seq",
            PushPayload.BijouSuggestion("g", "Famille", "💎 3 personnes sont chaudes pour « Bière ». Créer le Bijou ?"),
            PushPayload.parse(mapOf("type" to "message", "conversation_id" to "g", "title" to "Famille", "body" to "💎 3 personnes sont chaudes pour « Bière ». Créer le Bijou ?")),
        )
        assertNull("a bad seq", PushPayload.parse(mapOf("type" to "message", "conversation_id" to "g", "seq" to "x")))
        assertEquals(
            "a personal reminder (#285): no seq, no message_id, it opens the conversation",
            PushPayload.BijouSuggestion("g", "⏰ Rappel", "Appeler le plombier"),
            PushPayload.parse(mapOf("type" to "message", "conversation_id" to "g", "title" to "⏰ Rappel", "body" to "Appeler le plombier", "badge" to "1")),
        )
        assertEquals(
            PushPayload.Bijou("b1", "💎 Tony t'invite : Les 30 ans de Rob", "Samedi 24 oct. à 21 h"),
            PushPayload.parse(mapOf("type" to "bijou", "bijou_id" to "b1", "title" to "💎 Tony t'invite : Les 30 ans de Rob", "body" to "Samedi 24 oct. à 21 h", "badge" to "2")),
        )
        assertNull("a bijou push without its id", PushPayload.parse(mapOf("type" to "bijou", "title" to "💎")))
        assertNull("no conversation", PushPayload.parse(mapOf("type" to "message", "seq" to "1")))
    }
}

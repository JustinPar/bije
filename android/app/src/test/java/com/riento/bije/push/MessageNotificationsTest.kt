package com.riento.bije.push

import android.Manifest
import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import androidx.test.core.app.ApplicationProvider
import com.riento.bije.kit.presentation.PushPayload
import com.riento.bije.kit.presentation.ReadNotifications
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
class MessageNotificationsTest {
    private val context: Application = ApplicationProvider.getApplicationContext()
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val notifications = MessageNotifications(context)

    @Before
    fun grant() = shadowOf(context).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)

    private fun show(conversationId: String, seq: Long, title: String = "Léa", body: String = "Salut", messageId: String? = null) =
        notifications.show(null, PushPayload.Message(title, body, conversationId, seq, messageId))

    /** The intent a tap on the notification `tag/id` sends. */
    private fun tap(tag: String, id: Int): Intent =
        shadowOf(manager.activeNotifications.first { it.tag == tag && it.id == id }.notification.contentIntent).savedIntent

    /** `tag/id` of what is in the notification shade; id 0 is a conversation's summary. */
    private fun shade() = manager.activeNotifications.map { "${it.tag}/${it.id}" }.sorted()

    private fun position(lastReadSeq: Long, lastSeq: Long) = ReadNotifications.Position(lastReadSeq, lastSeq)

    @Test
    fun aMessageIsShownInItsConversationGroupAndItsTapOpensTheConversation() {
        show("g", 7, title = "Léa dans Famille", body = "On mange à 20 h")
        assertEquals(listOf("g/0", "g/7"), shade())
        val notification = manager.activeNotifications.first { it.id == 7 }.notification
        assertEquals(MessageNotifications.CHANNEL_ID, notification.channelId)
        assertEquals("Léa dans Famille", notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertEquals("On mange à 20 h", notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString())
        assertEquals("conversation:g", notification.group)
        val tap = shadowOf(notification.contentIntent).savedIntent
        assertEquals(MessageNotifications.ACTION_OPEN, tap.action)
        assertEquals("g", tap.getStringExtra(MessageNotifications.EXTRA_CONVERSATION_ID))
        assertEquals(NotificationManager.IMPORTANCE_HIGH, manager.getNotificationChannel(MessageNotifications.CHANNEL_ID).importance)
    }

    @Test
    fun aMessageTapOpensOnItsMessageAndTheSummaryTapOnTheConversation() {
        show("g", 1, messageId = "m-1")
        show("g", 2, messageId = "m-2")
        assertEquals(MessageNotifications.Target.Conversation("g", "m-1"), MessageNotifications.target(tap("g", 1)))
        assertEquals(MessageNotifications.Target.Conversation("g", "m-2"), MessageNotifications.target(tap("g", 2)))
        assertEquals(MessageNotifications.Target.Conversation("g"), MessageNotifications.target(tap("g", 0)))
    }

    @Test
    fun aPushFromAnOlderServerOpensOnTheConversation() {
        show("g", 1)
        assertEquals(MessageNotifications.Target.Conversation("g"), MessageNotifications.target(tap("g", 1)))
    }

    @Test
    fun onlyANotificationTapIsATarget() {
        val open = Intent(MessageNotifications.ACTION_OPEN).putExtra(MessageNotifications.EXTRA_CONVERSATION_ID, "g")
        assertEquals(MessageNotifications.Target.Conversation("g", "m"), MessageNotifications.target(Intent(open).putExtra(MessageNotifications.EXTRA_MESSAGE_ID, "m")))
        assertNull("launcher", MessageNotifications.target(Intent(Intent.ACTION_MAIN).putExtra(MessageNotifications.EXTRA_CONVERSATION_ID, "g")))
        assertNull("no conversation", MessageNotifications.target(Intent(MessageNotifications.ACTION_OPEN)))
    }

    @Test
    fun readMessagesLeaveTheShadeAndTheSummaryGoesWithTheLastOne() {
        (1L..3L).forEach { show("g", it) }
        show("d", 1)
        notifications.removeRead(mapOf("g" to position(2, 3), "d" to position(0, 1)))
        assertEquals("read up to 2 of 3 in g", listOf("d/0", "d/1", "g/0", "g/3"), shade())
        notifications.removeRead(mapOf("g" to position(3, 3), "d" to position(0, 1)))
        assertEquals(listOf("d/0", "d/1"), shade())
    }

    @Test
    fun anUnknownConversationKeepsItsNotifications() {
        show("new", 1)
        notifications.removeRead(mapOf("g" to position(9, 9)))
        assertEquals(listOf("new/0", "new/1"), shade())
    }

    @Test
    fun aSummaryLeftWithoutMessagesGoes() {
        show("g", 5)
        manager.cancel("g", 5) // swiped away
        notifications.removeRead(mapOf("g" to position(2, 5)))
        assertTrue(shade().isEmpty())
    }

    @Test
    fun aBijouNoticeOpensTheBijouAndAReadLeavesIt() {
        notifications.showBijou(null, PushPayload.Bijou("b1", "💎 Tony t'invite : Les 30 ans de Rob", "Samedi 24 oct. à 21 h"))
        assertEquals(listOf("bijou:b1/1"), shade())
        val notification = manager.activeNotifications.single().notification
        assertEquals(MessageNotifications.BIJOU_CHANNEL_ID, notification.channelId)
        assertEquals(MessageNotifications.Target.Bijou("b1"), MessageNotifications.target(tap("bijou:b1", 1)))
        notifications.removeRead(mapOf("g" to position(9, 9)))
        assertEquals(listOf("bijou:b1/1"), shade())
    }

    @Test
    fun aSuggestionOpensItsConversationAndAReadLeavesIt() {
        notifications.showSuggestion(null, PushPayload.BijouSuggestion("g", "Famille", "💎 1 personne est chaude pour « Bière ». Créer le Bijou ?"))
        assertEquals(MessageNotifications.Target.Conversation("g"), MessageNotifications.target(tap("suggestion:g", 1)))
        notifications.removeRead(mapOf("g" to position(9, 9)))
        assertEquals(listOf("suggestion:g/1"), shade())
    }

    @Test
    fun refusedPermissionShowsNothing() {
        shadowOf(context).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)
        show("g", 1)
        assertTrue(shade().isEmpty())
    }

    @Test
    fun logoutClearsTheShade() {
        show("g", 1)
        show("d", 2)
        notifications.removeAll()
        assertTrue(shade().isEmpty())
    }

    /** Multi-server: a tap opens in its account; an account's removal takes only its notifications. */
    @Test
    fun notificationsCarryTheirAccount() {
        notifications.show("acc-a", PushPayload.Message("Asso · Léa", "Salut", "g", 3, "m-3"))
        notifications.show("acc-b", PushPayload.Message("Famille · Tom", "Coucou", "h", 4))
        notifications.showBijou("acc-b", PushPayload.Bijou("b1", "Famille · 💎", "Samedi"))
        assertEquals(MessageNotifications.Target.Conversation("g", "m-3", "acc-a"), MessageNotifications.target(tap("g", 3)))
        assertEquals(MessageNotifications.Target.Conversation("g", accountId = "acc-a"), MessageNotifications.target(tap("g", 0)))
        assertEquals(MessageNotifications.Target.Bijou("b1", "acc-b"), MessageNotifications.target(tap("bijou:b1", 1)))
        notifications.removeAccount("acc-b")
        assertEquals(listOf("g/0", "g/3"), shade())
    }

    /** A relayed push that did not open (#13). */
    @Test
    fun theFallbackSaysANewMessageCame() {
        notifications.showFallback("acc-a")
        val notification = manager.activeNotifications.single().notification
        assertEquals("Nouveau message sur Bije", notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString())
        // Again: still one.
        notifications.showFallback("acc-a")
        assertEquals(1, manager.activeNotifications.size)
    }

    /** It goes once its account has nothing left to read, or with its account; not for another account's read. */
    @Test
    fun theFallbackGoesWithAReadOrItsAccount() {
        notifications.showFallback("acc-a")
        notifications.removeRead(mapOf("g" to ReadNotifications.Position(lastReadSeq = 5, lastSeq = 5)), "acc-b")
        assertEquals(1, manager.activeNotifications.size)
        notifications.removeRead(mapOf("g" to ReadNotifications.Position(lastReadSeq = 4, lastSeq = 5)), "acc-a")
        assertEquals(1, manager.activeNotifications.size)
        notifications.removeRead(mapOf("g" to ReadNotifications.Position(lastReadSeq = 5, lastSeq = 5)), "acc-a")
        assertTrue(manager.activeNotifications.isEmpty())
        notifications.showFallback("acc-b")
        notifications.removeAccount("acc-b")
        assertTrue(manager.activeNotifications.isEmpty())
    }

    /** Account 1's removal also takes the notifications posted before the migration (no account in them). */
    @Test
    fun notificationsFromBeforeTheMigrationGoWithAccountOne() {
        notifications.show(null, PushPayload.Message("Léa", "Salut", "g", 3))
        notifications.show("acc-b", PushPayload.Message("Tom", "Coucou", "h", 4))
        notifications.removeWithoutAccount()
        assertTrue(shade().none { it.startsWith("g/") })
        assertTrue(shade().any { it.startsWith("h/") })
    }
}

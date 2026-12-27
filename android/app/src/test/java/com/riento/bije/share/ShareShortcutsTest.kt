package com.riento.bije.share

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Color
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.test.core.app.ApplicationProvider
import com.riento.bije.R
import com.riento.bije.kit.model.ConversationDto
import com.riento.bije.kit.model.MemberDto
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.Snapshot
import com.riento.bije.kit.model.UserDto
import com.riento.bije.kit.net.ApiClient
import com.riento.bije.kit.net.SocketClient
import com.riento.bije.kit.presentation.ShareSuggestions
import com.riento.bije.kit.session.InMemoryTokenStore
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.store.Store
import com.riento.bije.push.MessageNotifications
import java.lang.reflect.Proxy
import java.time.Instant
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode
import org.xmlpull.v1.XmlPullParser

/** The conversations offered straight in Android's share sheet. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ShareShortcutsTest {
    private val context: Application = ApplicationProvider.getApplicationContext()
    private val t0 = Instant.parse("2026-12-27T10:00:00Z")
    private val store = Store.inMemory().also { it.applySnapshot(snapshot("famille", "voisins"), cursor = 1) }
    private val live = session("http://localhost:8080", store)
    private val sessions = MutableStateFlow(mapOf("a1" to live))
    private val shortcuts = ShareShortcuts(context, sessions) { error("no photo here") }

    private fun session(server: String, store: Store) =
        LiveSession("me", server, store, unused<ApiClient>(), InMemoryTokenStore("tok"), unused<SocketClient>())

    @After
    fun tearDown() = live.stop()

    /** Never called: the session is not started. */
    private inline fun <reified T> unused(): T =
        Proxy.newProxyInstance(T::class.java.classLoader, arrayOf(T::class.java)) { _, method, _ ->
            if (method.returnType == Void.TYPE) null else error("${method.name} called")
        } as T

    /** The groups [groups], the first the most recent, then a direct conversation with Tom. */
    private fun snapshot(vararg groups: String, start: Instant = t0, direct: String = "tom-et-moi"): Snapshot {
        val conversations = groups.mapIndexed { i, id ->
            ConversationDto(id = id, kind = "group", title = id.replaceFirstChar { it.uppercase() }, lastSeq = 0, createdAt = start.minusSeconds(i.toLong()))
        } + ConversationDto(id = direct, kind = "direct", title = null, lastSeq = 0, createdAt = start.minusSeconds(3600))
        val members = conversations.map { MemberDto(it.id, "me", "member", t0, 0, null) } + MemberDto(direct, "tom", "member", t0, 0, null)
        return Snapshot(
            users = listOf(UserDto(id = "me", displayName = "Moi", kind = "human"), UserDto(id = "tom", displayName = "Tom", kind = "human")),
            conversations = conversations, members = members, messages = emptyList(),
        )
    }

    private fun offered(): List<ShortcutInfoCompat> = ShortcutManagerCompat.getDynamicShortcuts(context).sortedBy { it.rank }

    private fun ids() = offered().map { it.id }

    @Test
    fun theRecentConversationsAreOfferedAndReplaceThePreviousOnes() = runBlocking {
        shortcuts.publish()
        assertEquals(listOf("famille", "voisins", "tom-et-moi"), ids())
        val family = offered().first()
        assertEquals("Famille", family.shortLabel)
        assertEquals("matched to ShareActivity", setOf(ShareShortcuts.CATEGORY), family.categories)
        assertEquals("a tap on the app icon's menu opens it", MessageNotifications.Target.Conversation("famille", accountId = "a1"), MessageNotifications.target(family.intent))

        store.applySnapshot(snapshot("famille"), cursor = 2)
        store.replaceSettings(SettingsDto(blockedUserIds = listOf("tom")))
        shortcuts.publish()
        assertEquals("left, or with someone I blocked", listOf("famille"), ids())
    }

    @Test
    fun aMessageSentOffersItsConversation() = runBlocking {
        shortcuts.sent("a1", live, "voisins")
        assertEquals(listOf("voisins"), ids())
        shortcuts.sent("a1", live, "unknown")
        assertEquals(listOf("voisins"), ids())
    }

    @Test
    fun nothingStaysNorComesBackAfterTheLogout() = runBlocking {
        shortcuts.publish()
        sessions.value = emptyMap()
        shortcuts.forget("a1")
        assertEquals(emptyList<String>(), ids())
        // Under way when the session ended: its picture was still loading.
        shortcuts.sent("a1", live, "famille")
        assertEquals(emptyList<String>(), ids())
    }

    /** Multi-server: one list for every account, the most recent first; leaving one server keeps the others' conversations. */
    @Test
    fun everyAccountsConversationsAreOfferedAndALogoutOnlyRemovesItsOwn() = runBlocking {
        val asso = session("http://localhost:8081", Store.inMemory().also { it.applySnapshot(snapshot("asso", start = t0.minusMillis(500), direct = "asso-tom"), cursor = 1) })
        try {
            sessions.value = mapOf("a1" to live, "a2" to asso)
            shortcuts.publish()
            assertEquals(listOf("famille", "asso", "voisins", "tom-et-moi", "asso-tom"), ids())
            assertEquals(MessageNotifications.Target.Conversation("asso", accountId = "a2"), MessageNotifications.target(offered()[1].intent))
            sessions.value = mapOf("a2" to asso)
            shortcuts.forget("a1")
            assertEquals(listOf("asso", "asso-tom"), ids())
        } finally {
            asso.stop()
        }
    }

    /** `res/xml/shortcuts.xml` names the category and the activity by hand: a typo would only show on a phone. */
    @Test
    fun theDeclaredTargetIsTheShareSheet() {
        val found = mutableMapOf<String, String>()
        val xml = context.resources.getXml(R.xml.shortcuts)
        val android = "http://schemas.android.com/apk/res/android"
        while (xml.next() != XmlPullParser.END_DOCUMENT) {
            if (xml.eventType != XmlPullParser.START_TAG) continue
            if (xml.name == "share-target") found["target"] = xml.getAttributeValue(android, "targetClass")
            if (xml.name == "category") found["category"] = xml.getAttributeValue(android, "name")
        }
        assertEquals(mapOf("target" to ShareActivity::class.java.name, "category" to ShareShortcuts.CATEGORY), found)
    }

    @Test
    fun thePictureFitsTheVisiblePartAndIsOpaque() {
        val side = 324
        val photo = Bitmap.createBitmap(400, 200, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.RED) }
        val withPhoto = ShortcutIcon.draw(context, side, photo, ShareSuggestions.Placeholder.Group)
        assertEquals(side, withPhoto.width)
        assertEquals(Color.RED, withPhoto.getPixel(side / 2, side / 2))
        assertNotEquals("outside the visible part", Color.RED, withPhoto.getPixel(5, side / 2))

        val background = withPhoto.getPixel(2, 2)
        assertEquals(255, Color.alpha(background))
        for (placeholder in listOf(
            ShareSuggestions.Placeholder.Initials("LM"), ShareSuggestions.Placeholder.Emoji("🏡"), ShareSuggestions.Placeholder.Group,
        )) {
            val drawn = ShortcutIcon.draw(context, side, null, placeholder)
            val pixels = IntArray(side * side).also { drawn.getPixels(it, 0, side, 0, 0, side, side) }
            assertTrue("$placeholder is drawn", pixels.any { it != background })
            val edge = side / 6
            assertTrue("$placeholder fits", pixels.withIndex().all { (i, pixel) -> pixel == background || (i % side in edge..side - edge && i / side in edge..side - edge) })
        }
    }
}

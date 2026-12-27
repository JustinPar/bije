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
    private val live = LiveSession("me", "http://localhost:8080", store, unused<ApiClient>(), InMemoryTokenStore("tok"), unused<SocketClient>())
    private val sessions = MutableStateFlow<LiveSession?>(live)
    private val shortcuts = ShareShortcuts(context, sessions) { error("no photo here") }

    @After
    fun tearDown() = live.stop()

    /** Never called: the session is not started. */
    private inline fun <reified T> unused(): T =
        Proxy.newProxyInstance(T::class.java.classLoader, arrayOf(T::class.java)) { _, method, _ ->
            if (method.returnType == Void.TYPE) null else error("${method.name} called")
        } as T

    /** The groups [groups], the first the most recent, then a direct conversation with Tom. */
    private fun snapshot(vararg groups: String): Snapshot {
        val conversations = groups.mapIndexed { i, id ->
            ConversationDto(id = id, kind = "group", title = id.replaceFirstChar { it.uppercase() }, lastSeq = 0, createdAt = t0.minusSeconds(i.toLong()))
        } + ConversationDto(id = "tom-et-moi", kind = "direct", title = null, lastSeq = 0, createdAt = t0.minusSeconds(3600))
        val members = conversations.map { MemberDto(it.id, "me", "member", t0, 0, null) } + MemberDto("tom-et-moi", "tom", "member", t0, 0, null)
        return Snapshot(
            users = listOf(UserDto(id = "me", displayName = "Moi", kind = "human"), UserDto(id = "tom", displayName = "Tom", kind = "human")),
            conversations = conversations, members = members, messages = emptyList(),
        )
    }

    private fun offered(): List<ShortcutInfoCompat> = ShortcutManagerCompat.getDynamicShortcuts(context).sortedBy { it.rank }

    private fun ids() = offered().map { it.id }

    @Test
    fun theRecentConversationsAreOfferedAndReplaceThePreviousOnes() = runBlocking {
        shortcuts.publish(live)
        assertEquals(listOf("famille", "voisins", "tom-et-moi"), ids())
        val family = offered().first()
        assertEquals("Famille", family.shortLabel)
        assertEquals("matched to ShareActivity", setOf(ShareShortcuts.CATEGORY), family.categories)
        assertEquals("a tap on the app icon's menu opens it", MessageNotifications.Target.Conversation("famille"), MessageNotifications.target(family.intent))

        store.applySnapshot(snapshot("famille"), cursor = 2)
        store.replaceSettings(SettingsDto(blockedUserIds = listOf("tom")))
        shortcuts.publish(live)
        assertEquals("left, or with someone I blocked", listOf("famille"), ids())
    }

    @Test
    fun aMessageSentOffersItsConversation() = runBlocking {
        shortcuts.sent(live, "voisins")
        assertEquals(listOf("voisins"), ids())
        shortcuts.sent(live, "unknown")
        assertEquals(listOf("voisins"), ids())
    }

    @Test
    fun nothingStaysNorComesBackAfterTheLogout() = runBlocking {
        shortcuts.publish(live)
        sessions.value = null
        shortcuts.forgetAll()
        assertEquals(emptyList<String>(), ids())
        // Under way when the session ended: their pictures were still loading.
        shortcuts.publish(live)
        shortcuts.sent(live, "famille")
        assertEquals(emptyList<String>(), ids())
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

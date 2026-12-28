package com.riento.bije.share

import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Looper
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.test.core.app.ApplicationProvider
import com.riento.bije.kit.presentation.ConversationKind
import com.riento.bije.kit.session.ShareRefusal
import com.riento.bije.kit.session.SharedMessage
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.ui.theme.BijeTheme
import java.io.InputStream
import java.time.Instant
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

/** « Partager » from another app: what is read from the intent, which items are refused, the sheet. */
@RunWith(RobolectricTestRunner::class)
class ShareTest {
    @get:Rule val compose = createComposeRule()

    private val photo = Uri.parse("content://com.example.photos/media/1")
    private val video = Uri.parse("content://com.example.photos/media/2")

    @Test
    fun textAndStreamsAreReadFromBothActions() {
        val single = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, "https://exemple.fr")
            .putExtra(Intent.EXTRA_SUBJECT, "Le titre")
        assertTrue(ShareIntake.isShare(single))
        assertEquals(listOf("https://exemple.fr"), ShareIntake.texts(single))
        assertEquals(emptyList<Uri>(), ShareIntake.uris(single))

        val one = Intent(Intent.ACTION_SEND).setType("image/jpeg").putExtra(Intent.EXTRA_STREAM, photo)
        assertEquals(listOf(photo), ShareIntake.uris(one))

        val many = Intent(Intent.ACTION_SEND_MULTIPLE).setType("*/*")
            .putParcelableArrayListExtra(Intent.EXTRA_STREAM, arrayListOf(photo, video, photo))
            .putCharSequenceArrayListExtra(Intent.EXTRA_TEXT, arrayListOf<CharSequence>("Un", "Deux"))
        assertEquals("repeats dropped, order kept", listOf(photo, video), ShareIntake.uris(many))
        assertEquals(listOf("Un", "Deux"), ShareIntake.texts(many))

        val clipOnly = Intent(Intent.ACTION_SEND).setType("image/png")
        clipOnly.clipData = ClipData.newRawUri("", photo)
        assertEquals(listOf(photo), ShareIntake.uris(clipOnly))

        assertFalse(ShareIntake.isShare(Intent(Intent.ACTION_VIEW)))
        assertFalse(ShareIntake.isShare(null))
    }

    /** Another app could otherwise make Bije read (and send) its own private files. */
    @Test
    fun onlyAnotherAppsContentIsRead() {
        val context = ApplicationProvider.getApplicationContext<android.app.Application>()
        assertTrue(ShareIntake.isForeign(context, photo))
        assertFalse(ShareIntake.isForeign(context, Uri.parse("file:///data/data/com.riento.bije/databases/bije.db")))
        assertFalse(ShareIntake.isForeign(context, Uri.parse("content://${context.packageName}.files/cache/x")))
        assertFalse(ShareIntake.isForeign(context, Uri.parse("content:///no-authority")))
        assertFalse(
            "a user prefix hides this app's own provider",
            ShareIntake.isForeign(context, Uri.parse("content://0@${context.packageName}.files/files/x")),
        )
        assertFalse(ShareIntake.isForeign(context, Uri.parse("content://10@com.example.photos/media/1")))

        val intent = Intent(Intent.ACTION_SEND_MULTIPLE).setType("*/*").putParcelableArrayListExtra(
            Intent.EXTRA_STREAM, arrayListOf(Uri.parse("file:///data/data/com.riento.bije/shared_prefs/x.xml")),
        )
        val read = ShareIntake.read(context, intent)
        assertEquals(emptyList<SharedItem>(), read.items)
        assertEquals(1, read.skipped)
        assertEquals("Un élément n'a pas pu être lu : il ne part pas.", ShareIntake.skippedNote(read.skipped))
        assertEquals("2 éléments n'ont pas pu être lus : ils ne partent pas.", ShareIntake.skippedNote(2))
        assertNull(ShareIntake.skippedNote(0))
    }

    private val now = Instant.parse("2026-10-16T10:00:00Z")
    private val conversations = listOf(
        ConversationListItem("g", true, "Famille", null, 0, false, null, now),
        ConversationListItem("d", false, "Léa", null, 0, false, null, now.minusSeconds(60)),
        ConversationListItem("p", true, "Voisins", null, 0, false, null, now.minusSeconds(120), kind = ConversationKind.PublicGroup),
    )

    private class Recorder : ShareActions {
        val calls = mutableListOf<String>()
        override fun close() { calls += "close" }
        override fun send() { calls += "send" }
        override fun setText(text: String) { calls += "text:$text" }
        override fun setQuery(query: String) { calls += "query:$query" }
        override fun toggle(conversationId: String) { calls += "toggle:$conversationId" }
        override fun openApp() { calls += "openApp" }
    }

    private fun state(
        signedIn: Boolean = true, items: List<SharedItem> = emptyList(), text: String = "https://exemple.fr", query: String = "",
        selected: String? = null, canSend: Boolean = false, message: String? = null, preparing: Boolean = false,
    ) = ShareScreenState(signedIn, SharedContent(listOf(text), items), conversations, text, query, selected, sending = false, canSend, message, preparing)

    @Test
    fun theSheetShowsWhatLeavesAndWhereTo() {
        val actions = Recorder()
        compose.setContent { BijeTheme { ShareScreen(state(), actions) } }
        compose.onNodeWithText("Envoyer à…").assertIsDisplayed()
        compose.onNodeWithText("https://exemple.fr").assertIsDisplayed()
        compose.onNodeWithText("Ajouter un message").assertIsDisplayed()
        compose.onNodeWithTag("share.send").assertIsNotEnabled()
        compose.onNodeWithTag("share.row-d").performClick()
        compose.onNodeWithTag("share.search").performTextInput("vois")
        compose.onNodeWithTag("share.close").performClick()
        assertEquals(listOf("toggle:d", "query:vois", "close"), actions.calls)
    }

    @Test
    fun searchKeepsMatchingConversationsAndTheChoiceIsMarked() {
        compose.setContent { BijeTheme { ShareScreen(state(query = "lea", selected = "d", canSend = true), Recorder()) } }
        compose.onNodeWithTag("share.row-d").assertIsDisplayed()
        compose.onNodeWithTag("share.row-g").assertDoesNotExist()
        compose.onNodeWithContentDescription("choisie").assertIsDisplayed()
        compose.onNodeWithTag("share.send").assertIsEnabled()
    }

    @Test
    fun aFileShowsItsCardAndARefusalStopsTheSend() {
        val big = SharedItem(video, "clip.webm", 30_000_000, "video/webm")
        compose.setContent {
            BijeTheme { ShareScreen(state(items = listOf(big), text = "", message = "« clip.webm » est trop gros : 25 Mo au plus."), Recorder()) }
        }
        compose.onNodeWithText("clip.webm").assertIsDisplayed()
        compose.onNodeWithText("WEBM · 30 Mo").assertIsDisplayed()
        compose.onNodeWithText("Légende").assertIsDisplayed()
        compose.onNodeWithText("« clip.webm » est trop gros : 25 Mo au plus.").assertIsDisplayed()
        compose.onNodeWithTag("share.send").assertIsNotEnabled()
    }

    /** #356: an MP4, MOV or M4V is not limited to 25 Mo before its compression; « Préparation… » while compressed. */
    @Test
    fun aLargeVideoCanLeaveAndSaysItIsBeingPrepared() {
        val big = SharedItem(video, "IMG_0042.MOV", 200_000_000, "video/quicktime")
        assertNull(com.riento.bije.kit.presentation.SharePlan.refusal("", listOf(big.attachment)))
        compose.setContent { BijeTheme { ShareScreen(state(items = listOf(big), text = "", selected = "d", canSend = true, preparing = true), Recorder()) } }
        compose.onNodeWithText("IMG_0042.MOV").assertIsDisplayed()
        compose.onNodeWithText("Préparation…").assertIsDisplayed()
    }

    /** #356: a shared video that cannot be read is refused by its name, nothing queued. */
    @Test
    fun anUnreadableSharedVideoIsRefusedByName() = runBlocking {
        val clip = Uri.parse("content://com.example.photos/media/clip")
        serve(clip) { "not a video".byteInputStream() }
        val model = loaded(Intent(Intent.ACTION_SEND).setType("video/quicktime").putExtra(Intent.EXTRA_STREAM, clip))
        val item = model.content!!.items.single()
        assertEquals(com.riento.bije.kit.presentation.ShareKind.VIDEO, item.kind)
        val queued = mutableListOf<SharedMessage>()
        assertFalse(model.queueAll("g") { queued += it })
        assertEquals(emptyList<SharedMessage>(), queued)
        assertEquals("Impossible de préparer « ${item.name} ».", model.error)
        assertFalse(model.preparing)
    }

    @Test
    fun theModelPrefillsTheTextAndSendsOnlyWhenEverythingIsThere() {
        val model = ShareViewModel(ApplicationProvider.getApplicationContext())
        model.load(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, "  https://exemple.fr \n"))
        val end = System.currentTimeMillis() + 5_000
        while (model.content == null && System.currentTimeMillis() < end) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
        assertEquals("https://exemple.fr", model.text)
        assertFalse("no conversation chosen", model.canSend(signedIn = true))
        model.toggle("g")
        assertTrue(model.canSend(signedIn = true))
        assertFalse(model.canSend(signedIn = false))
        model.toggle("g")
        assertNull(model.selected)
        model.toggle("g")
        model.text = "é".repeat(4001)
        assertEquals("Ce texte est trop long : 4 000 caractères au plus.", model.refusal)
        assertFalse(model.canSend(signedIn = true))
        model.text = " "
        assertFalse("nothing to send", model.canSend(signedIn = true))
    }

    /** « Léa » tapped in the system's share sheet: her conversation is chosen, once, and the share still waits for « Envoyer ». */
    @Test
    fun theConversationTappedInTheSystemsSheetIsChosen() {
        val share = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, "Salut")
        val model = loaded(Intent(share).putExtra(ShortcutManagerCompat.EXTRA_SHORTCUT_ID, "d"))
        model.open(conversations)
        assertEquals("d", model.selected)
        assertTrue(model.canSend(signedIn = true))
        assertNull(model.sentTo)
        model.toggle("d")
        model.open(conversations)
        assertNull("the choice is mine once the sheet is open", model.selected)

        val unknown = loaded(Intent(share).putExtra(ShortcutManagerCompat.EXTRA_SHORTCUT_ID, "z"))
        unknown.open(conversations)
        assertNull("left since", unknown.selected)
        val bije = loaded(share)
        bije.open(conversations)
        assertNull("Bije itself was picked", bije.selected)
    }

    @Test
    fun withoutASessionTheSheetOpensTheApp() {
        val actions = Recorder()
        compose.setContent { BijeTheme { ShareScreen(state(signedIn = false), actions) } }
        compose.onNodeWithText("Connecte-toi dans Bije pour partager.").assertIsDisplayed()
        compose.onNodeWithText("Ouvrir Bije").performClick()
        assertEquals(listOf("openApp"), actions.calls)
    }

    private fun loaded(intent: Intent): ShareViewModel {
        val model = ShareViewModel(ApplicationProvider.getApplicationContext())
        model.load(intent)
        val end = System.currentTimeMillis() + 5_000
        while (model.content == null && System.currentTimeMillis() < end) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
        return model
    }

    /** Serves [content] at [uri], a fresh stream each time it is opened. */
    private fun serve(uri: Uri, content: () -> InputStream) {
        val resolver = ApplicationProvider.getApplicationContext<android.app.Application>().contentResolver
        shadowOf(resolver).registerInputStreamSupplier(uri) { content() }
    }

    /** A stream of [size] zeros, never held in memory at once. */
    private fun zeros(size: Long) = object : InputStream() {
        var left = size
        override fun read(): Int = if (left-- > 0) 0 else -1
        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (left <= 0) return -1
            val n = minOf(len.toLong(), left).toInt()
            java.util.Arrays.fill(b, off, off + n, 0)
            left -= n
            return n
        }
    }

    /** A huge photo would otherwise be read whole and exhaust the memory. */
    @Test
    fun aHugePhotoIsRefusedBeforeBeingReadWhole() = runBlocking {
        val huge = Uri.parse("content://com.example.photos/media/huge")
        serve(huge) { zeros(ShareViewModel.MAX_PHOTO_BYTES + 1) }
        val model = loaded(Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM, huge))
        assertEquals(1, model.content?.items?.size)
        val queued = mutableListOf<SharedMessage>()
        assertFalse(model.queueAll("g") { queued += it })
        assertEquals(emptyList<SharedMessage>(), queued)
        assertEquals(ShareViewModel.photoTooLarge(model.content!!.items[0].name), model.error)
    }

    /** After a stop, « Envoyer » resumes; another conversation or another text sends the whole share there. */
    @Test
    fun aResumedSendStartsOverWhenTheConversationOrTheTextChanges() = runBlocking {
        val uris = (1..3).map { Uri.parse("content://com.example.files/doc/$it") }
        uris.forEachIndexed { i, uri -> serve(uri) { "doc${i + 1}".byteInputStream() } }
        val model = loaded(
            Intent(Intent.ACTION_SEND_MULTIPLE).setType("text/plain")
                .putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris))
                .putExtra(Intent.EXTRA_TEXT, "Regarde"),
        )
        val sent = mutableListOf<String>()
        fun failingOnThird(): suspend (SharedMessage) -> Unit = { message ->
            if (sent.size == 2) throw ShareRefusal("Impossible de lire « doc3 ».")
            sent += String((message as SharedMessage.File).data)
        }
        fun record(): suspend (SharedMessage) -> Unit = { sent += String((it as SharedMessage.File).data) }

        assertFalse(model.queueAll("g", failingOnThird()))
        assertEquals(listOf("doc1", "doc2"), sent)
        assertEquals("Impossible de lire « doc3 ».", model.error)
        sent.clear()
        assertTrue("same conversation and text: resumes", model.queueAll("g", record()))
        assertEquals(listOf("doc3"), sent)
        assertNull(model.error)

        sent.clear()
        model.queueAll("g", record()) // all queued: nothing more
        assertEquals(emptyList<String>(), sent)
        assertTrue(model.queueAll("d", record()))
        assertEquals("another conversation: the whole share", listOf("doc1", "doc2", "doc3"), sent)

        sent.clear()
        assertFalse(model.queueAll("p", failingOnThird()))
        sent.clear()
        model.text = "Regarde ça"
        assertTrue(model.queueAll("p", record()))
        assertEquals("another text: the whole share", listOf("doc1", "doc2", "doc3"), sent)
    }
}

package com.riento.bije.share

import android.content.Intent
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.foundation.layout.Box
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.riento.bije.BijeApplication
import com.riento.bije.MainActivity
import com.riento.bije.kit.presentation.ShareSuggestions
import com.riento.bije.kit.session.SessionController
import com.riento.bije.kit.store.observeConversationList
import com.riento.bije.ui.components.LocalMediaBaseUrl
import com.riento.bije.ui.theme.BijeTheme
import kotlinx.coroutines.flow.flowOf

/**
 * Bije in the system's « Partager » sheet (spec `2026-10-16-share-to-bije-design.md`): a link, a text, photos,
 * videos or files go to one conversation, through the outbox. Its own task (`taskAffinity=""`): closing it goes
 * back to the app the share came from.
 */
class ShareActivity : ComponentActivity() {
    private val model: ShareViewModel by viewModels()
    private val services get() = (application as BijeApplication).services

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (!ShareIntake.isShare(intent)) {
            finish()
            return
        }
        model.load(intent)
        setContent {
            BijeTheme {
                Box(Modifier.semantics { testTagsAsResourceId = true }) { Root() }
            }
        }
    }

    @androidx.compose.runtime.Composable
    private fun Root() {
        val session = services.session
        val phase by session.phase.collectAsStateWithLifecycle()
        val live by session.live.collectAsStateWithLifecycle()
        val current = live?.takeIf { phase == SessionController.Phase.ACTIVE }
        val listFlow = remember(current) { current?.let { it.store.observeConversationList(it.me) } ?: flowOf(null) }
        val conversations by listFlow.collectAsStateWithLifecycle(initialValue = null)
        LaunchedEffect(conversations != null) { conversations?.let(model::open) }
        val ordered = remember(conversations, model.suggested) { conversations?.let { ShareSuggestions.opening(it, model.suggested).conversations } }
        val sentTo = model.sentTo
        LaunchedEffect(sentTo) {
            if (sentTo == null) return@LaunchedEffect
            Toast.makeText(this@ShareActivity, "Envoyé à $sentTo", Toast.LENGTH_SHORT).show()
            finish()
        }
        val signedIn = current != null
        val state = ShareScreenState(
            signedIn = signedIn, content = model.content, conversations = ordered, text = model.text, query = model.query,
            selected = model.selected, sending = model.sending, canSend = model.canSend(signedIn), message = model.error ?: model.refusal,
            preparing = model.preparing,
        )
        CompositionLocalProvider(LocalMediaBaseUrl provides current?.serverUrl) {
            ShareScreen(
                state,
                object : ShareActions {
                    override fun close() = finish()
                    override fun send() {
                        val target = current ?: return
                        val title = conversations?.firstOrNull { it.id == model.selected }?.title ?: return
                        model.send(target, title)
                    }
                    override fun setText(text: String) { model.text = text }
                    override fun setQuery(query: String) { model.query = query }
                    override fun toggle(conversationId: String) = model.toggle(conversationId)
                    override fun openApp() {
                        startActivity(Intent(this@ShareActivity, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        finish()
                    }
                },
            )
        }
    }
}

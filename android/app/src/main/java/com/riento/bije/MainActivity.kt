package com.riento.bije

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.riento.bije.kit.presentation.AppLink
import com.riento.bije.kit.session.InviteLink
import com.riento.bije.push.MessageNotifications
import com.riento.bije.ui.MainScreen
import com.riento.bije.ui.onboarding.OnboardingActions
import com.riento.bije.ui.onboarding.OnboardingScreen
import com.riento.bije.ui.theme.BijeTheme

class MainActivity : ComponentActivity() {
    /** An invite link that opened the app (`https://<server>/invite/<code>`), whole: it names the server (#5). */
    private var invite by mutableStateOf<String?>(null)

    /** Conversation (and message), or Bijou, of a tapped notification, until the navigation has opened it. */
    private var openConversation by mutableStateOf<MessageNotifications.Target?>(null)

    private val services get() = (application as BijeApplication).services

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        invite = inviteOf(intent)
        // A recreated activity (rotation) already went there.
        if (savedInstanceState == null) openConversation = intent?.let(::conversationOf)
        setContent {
            BijeTheme {
                // Test tags double as resource ids, so UI automation (adb, UI Automator) can find the fields.
                Box(Modifier.semantics { testTagsAsResourceId = true }) {
                    Root(services, invite, openConversation, onConversationOpened = { openConversation = null }, onInviteHandled = { invite = null })
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        inviteOf(intent)?.let { invite = it }
        conversationOf(intent)?.let { openConversation = it }
    }

    /** The whole link, so the onboarding screen reads its server too (#5). */
    private fun inviteOf(intent: Intent?): String? = intent?.data?.toString()?.takeIf { InviteLink.parse(it) != null }

    /**
     * A notification's tap (`MessageNotifications`), a conversation or a Bijou, or a Bijou's link of the session's
     * server (`AppLink`). Ignored without a session (a notification left from before a logout), and when Android
     * relaunches it from the recent apps.
     */
    private fun conversationOf(intent: Intent): MessageNotifications.Target? {
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        val lives = services.accounts.lives.value
        if (lives.isEmpty()) return null
        if (intent.action == Intent.ACTION_VIEW) {
            // A Bijou's link of one of my servers (multi-server): opened in that account.
            val url = intent.dataString ?: return null
            return lives.firstNotNullOfOrNull { (account, live) ->
                (AppLink.parse(url, live.serverUrl) as? AppLink.Bijou)?.let { MessageNotifications.Target.Bijou(it.bijouId, account) }
            }
        }
        return MessageNotifications.target(intent)
    }
}

@Composable
private fun Root(
    services: AppServices, invite: String?, openConversation: MessageNotifications.Target?, onConversationOpened: () -> Unit,
    onInviteHandled: () -> Unit,
) {
    val manager = services.accounts
    val lives by manager.lives.collectAsStateWithLifecycle()
    if (lives.isNotEmpty()) {
        MainScreen(services, openConversation, onConversationOpened, invite, onInviteHandled)
    } else {
        OnboardingScreen(
            object : OnboardingActions {
                override val serverUrl get() = services.registry.lastServerUrl
                override suspend fun register(serverUrl: String?, invite: String, displayName: String, password: String) {
                    manager.register(serverUrl, invite, displayName, password, services.deviceName)
                }
                override suspend fun login(serverUrl: String?, displayName: String, password: String) {
                    manager.login(serverUrl, displayName, password, services.deviceName)
                }
            },
            initialInvite = invite,
        )
    }
}

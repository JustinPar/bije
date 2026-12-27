package com.riento.bije.push

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.riento.bije.BijeApplication
import kotlinx.coroutines.runBlocking

/**
 * FCM's entry point (#74). Both callbacks run on a background thread and may be the reason the
 * process was started: `BijeApplication` has restored the session by then, with its socket closed.
 */
class BijeMessagingService : FirebaseMessagingService() {
    private val services get() = (application as BijeApplication).services

    /** A renewed token goes to every account's server, each with its own key (multi-server, #13). */
    override fun onNewToken(token: String) {
        val lives = services.accounts.lives.value.values // none: posted after the next sign-in
        runBlocking { lives.forEach { it.registerPushToken(token) } }
    }

    override fun onMessageReceived(message: RemoteMessage) {
        services.handlePush(message.data)
    }
}

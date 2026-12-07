package com.riento.bije.push

import android.content.Context
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import com.riento.bije.kit.session.PushTokenSource
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume

/** The FCM registration token. A renewed one comes through `BijeMessagingService.onNewToken`. */
class FirebasePushTokens(private val context: Context) : PushTokenSource {
    override suspend fun token(): String? {
        // Not set up (unit tests, a build without google-services.json): no push.
        if (FirebaseApp.getApps(context).isEmpty()) return null
        return withTimeoutOrNull(TIMEOUT_MS) {
            suspendCancellableCoroutine { continuation ->
                FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                    // Fails without Google Play services: the server then simply never pushes here.
                    continuation.resume(if (task.isSuccessful) task.result else null)
                }
            }
        }
    }

    /** After a logout: the token is dropped, the next session gets a fresh one (`onNewToken`). */
    fun forget() {
        if (FirebaseApp.getApps(context).isEmpty()) return
        FirebaseMessaging.getInstance().deleteToken()
    }

    private companion object {
        const val TIMEOUT_MS = 30_000L
    }
}

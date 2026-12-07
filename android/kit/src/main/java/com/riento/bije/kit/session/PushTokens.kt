package com.riento.bije.kit.session

/**
 * This device's push token: Firebase Cloud Messaging in the app, a fake in tests. null when there
 * is none (no Google Play services, Firebase not set up, a failed request).
 */
fun interface PushTokenSource {
    suspend fun token(): String?
}

package com.riento.bije.kit.session

import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** Server address resolution (BijeKit `AppConfig`). */
object AppConfig {
    const val DEFAULT_SERVER_URL = "https://bije.pariente.org"

    /**
     * Accepts `host`, `host:port`, `https://host/`; returns `scheme://host[:port]` without a trailing
     * slash, or null when unusable (empty, other scheme, no host).
     */
    fun normalizedServerUrl(raw: String): String? {
        var text = raw.trim()
        if (text.isEmpty() || text.contains("$(")) return null
        if (!text.contains("://")) text = "https://$text"
        text = text.trimEnd('/')
        val scheme = text.substringBefore("://").lowercase()
        if (scheme != "http" && scheme != "https") return null
        val url = text.toHttpUrlOrNull() ?: return null
        if (url.host.isEmpty()) return null
        return text
    }

    /** `http(s)://host[:port]` becomes `ws(s)://host[:port]/ws`. */
    fun webSocketUrl(server: String): String =
        if (server.startsWith("https://")) "wss://" + server.removePrefix("https://") + "/ws"
        else "ws://" + server.removePrefix("http://") + "/ws"

    /** The privacy page the server publishes (#88), from the « Serveur » field or the default. */
    fun privacyUrl(server: String): String = (normalizedServerUrl(server) ?: DEFAULT_SERVER_URL) + "/confidentialite.html"

    /** The terms of use the server publishes (#3). */
    fun termsUrl(server: String): String = (normalizedServerUrl(server) ?: DEFAULT_SERVER_URL) + "/conditions.html"

    /** The support page the server publishes (#88). */
    fun supportUrl(server: String): String = (normalizedServerUrl(server) ?: DEFAULT_SERVER_URL) + "/support.html"
}

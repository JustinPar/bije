package com.riento.bije.kit.session

import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * Server address resolution (BijeKit `AppConfig`). The app has no built-in server (#5): the user's invite link or
 * the « Adresse du serveur » field names it.
 */
object AppConfig {
    /** The project's showcase site: its privacy, support and terms pages stand in until a server is known (#5). */
    const val SHOWCASE_URL = "https://justinpar.github.io/bije/"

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

    /** The privacy page the server publishes (#88); the showcase site's before a server is known (null or unusable). */
    fun privacyUrl(server: String?): String = page(server, "confidentialite.html")

    /** The terms of use the server publishes (#3); the showcase site's before a server is known. */
    fun termsUrl(server: String?): String = page(server, "conditions.html")

    /** The support page the server publishes (#88); the showcase site's before a server is known. */
    fun supportUrl(server: String?): String = page(server, "support.html")

    private fun page(server: String?, name: String): String =
        server?.let(::normalizedServerUrl)?.let { "$it/$name" } ?: SHOWCASE_URL + name
}

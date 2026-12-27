package com.riento.bije.kit.session

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * Server address resolution (BijeKit `AppConfig`). The app has no built-in server (#5): the user's invite link or
 * the « Adresse du serveur » field names it.
 */
object AppConfig {
    /** The project's showcase site: its privacy, support and terms pages stand in until a server is known (#5). */
    const val SHOWCASE_URL = "https://justinpar.github.io/bije/"

    /** « Héberger ton serveur », opened in the browser from the welcome screen (spec 2026-12-27-one-click-server-design.md). */
    const val HOSTING_URL = SHOWCASE_URL + "heberger.html"

    /** The discreet link under the welcome form. */
    const val HOSTING_PROMPT = "Pas encore de serveur ? Héberger le tien"

    /**
     * Accepts `host`, `host:port`, `https://host/`; returns the canonical `scheme://host[:port]` (lowercase, no
     * trailing slash, no default port), or null when unusable: empty, other scheme, no host, or anything that could
     * hide another server (#5): user info (`user@`), a path other than `/`, a query or a fragment. Stored addresses
     * are already canonical and come back unchanged.
     */
    fun normalizedServerUrl(raw: String): String? {
        var text = raw.trim()
        if (text.isEmpty() || text.contains("$(")) return null
        if (!text.contains("://")) text = "https://$text"
        val scheme = text.substringBefore("://").lowercase()
        if (scheme != "http" && scheme != "https") return null
        val url = text.toHttpUrlOrNull() ?: return null
        if (url.host.isEmpty() || url.encodedUsername.isNotEmpty() || url.encodedPassword.isNotEmpty()) return null
        if (url.encodedPath != "/" || url.encodedQuery != null || url.encodedFragment != null) return null
        // `user@host` parses either way; a bare `@` with empty user info still hides the address.
        if (text.substringAfter("://").substringBefore('/').contains('@')) return null
        val host = if (url.host.contains(':')) "[${url.host}]" else url.host
        val port = if (url.port == HttpUrl.defaultPort(url.scheme)) "" else ":${url.port}"
        return "${url.scheme}://$host$port"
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

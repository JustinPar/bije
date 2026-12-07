package com.riento.bije.kit.presentation

import java.net.URI

/**
 * A link of the server that opens a screen of the app instead of the site (`contract/cases/app_links.json`): a Bijou's
 * page, `<server>/b/<id>`, the link of the Agenda Bije and 📅 events, opened from another app (verified link,
 * `AndroidManifest.xml`). Only a link of the session's server (same scheme, host in any case, and port); the id is
 * lowercased, as the server writes it.
 */
sealed interface AppLink {
    data class Bijou(val bijouId: String) : AppLink

    companion object {
        private val UUID = Regex("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")

        fun parse(url: String, server: String): AppLink? {
            val link = runCatching { URI(url) }.getOrNull() ?: return null
            val base = runCatching { URI(server) }.getOrNull() ?: return null
            val scheme = link.scheme?.lowercase() ?: return null
            val host = link.host?.lowercase() ?: return null
            if (scheme != base.scheme?.lowercase() || host != base.host?.lowercase() || port(link) != port(base)) return null
            val prefix = (base.rawPath ?: "").removeSuffix("/") + "/b/"
            val path = link.rawPath ?: return null
            if (!path.startsWith(prefix)) return null
            val id = path.removePrefix(prefix).removeSuffix("/")
            return if (UUID.matches(id)) Bijou(id.lowercase()) else null
        }

        private fun port(uri: URI): Int? = uri.port.takeIf { it != -1 } ?: when (uri.scheme?.lowercase()) {
            "https" -> 443
            "http" -> 80
            else -> null
        }
    }
}

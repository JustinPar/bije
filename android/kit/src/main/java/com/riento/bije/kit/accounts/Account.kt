package com.riento.bije.kit.accounts

import com.riento.bije.kit.model.ServerInfoDto
import kotlinx.serialization.Serializable
import java.net.URI

/**
 * What I chose for a server's badge on this device only (« Sur cet appareil »): never sent to the server. null:
 * the server's own. [imagePath]: a square photo kept in the app's files.
 */
@Serializable
data class LocalAppearance(val shortName: String? = null, val color: String? = null, val imagePath: String? = null) {
    val isEmpty: Boolean get() = shortName == null && color == null && imagePath == null
}

/**
 * One account = one server + one user (multi-server, spec 2026-12-27-multi-server-design.md). [id] names its files on
 * this device (database, token, push key); the account migrated from the single-account app is [AccountFiles.LEGACY_ID]
 * and keeps the files it had. [addedAt] orders the accounts (the oldest first) and decides the badge's anti-duplicate
 * rule; [lastUsedAt]: the last one I created a conversation, a group or a Bijou in (« DERNIER UTILISÉ »).
 */
@Serializable
data class Account(
    val id: String,
    val serverUrl: String,
    val userId: String,
    val addedAt: Long,
    /** `GET /server/info` as last read; null before it answered, and for a server older than it. */
    val server: ServerInfoDto? = null,
    val local: LocalAppearance = LocalAppearance(),
    val serverAdmin: Boolean = false,
    /** « Notifications de ce serveur »: off, nothing of this server is shown (the server still pushes). */
    val notifications: Boolean = true,
    val lastUsedAt: Long = 0,
    /** My name there, for « Moi : <nom> · <adresse> ». */
    val myName: String? = null,
) {
    /** The address without its scheme (`bije.example.org`), shown under my name and standing in for a missing name. */
    val host: String get() = Accounts.host(serverUrl)

    /** The server's full name: its own, else its host. */
    val serverName: String get() = server?.name?.takeIf { it.isNotBlank() } ?: host
}

/** The files of an account on this device. */
object AccountFiles {
    /** The single account of the app before the multi-server: it keeps its database and token (no re-download). */
    const val LEGACY_ID = "1"
    const val LEGACY_DATABASE = "bije.sqlite"
    const val LEGACY_TOKEN_KEY = "token.v2"

    fun databaseName(id: String): String = if (id == LEGACY_ID) LEGACY_DATABASE else "bije-$id.sqlite"

    fun tokenKey(id: String): String = if (id == LEGACY_ID) LEGACY_TOKEN_KEY else "token.$id"
}

object Accounts {
    /** At most 8 accounts. */
    const val LIMIT = 8

    fun host(serverUrl: String): String = runCatching { URI(serverUrl) }.getOrNull()?.let { uri ->
        val host = uri.host ?: return@let null
        if (uri.port != -1) "$host:${uri.port}" else host
    } ?: serverUrl.substringAfter("://").trimEnd('/')

    /**
     * The account a push, a link or a notification names by its `server` (the server's `PUBLIC_URL`, maybe with a
     * trailing slash or another case): same scheme, host and port. null when none matches.
     */
    fun forServer(accounts: List<Account>, server: String?): Account? {
        val key = server?.let(::canonical) ?: return null
        return accounts.firstOrNull { canonical(it.serverUrl) == key }
    }

    /**
     * The account a push names: by [server] when it carries one; without (an older server), the only account, or
     * null when several could be meant.
     */
    fun forPush(accounts: List<Account>, server: String?): Account? =
        if (server.isNullOrBlank()) accounts.singleOrNull() else forServer(accounts, server)

    internal fun canonical(server: String): String? {
        val uri = runCatching { URI(server.trim()) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        val host = uri.host?.lowercase() ?: return null
        val port = uri.port.takeIf { it != -1 } ?: if (scheme == "https") 443 else if (scheme == "http") 80 else -1
        return "$scheme://$host:$port"
    }

    /** The accounts « Sur quel serveur ? » lists: the last used first, then the order of addition. */
    fun pickerOrder(accounts: List<Account>): List<Account> {
        val last = accounts.filter { it.lastUsedAt > 0 }.maxByOrNull { it.lastUsedAt }
        val rest = accounts.sortedBy { it.addedAt }.filter { it.id != last?.id }
        return listOfNotNull(last) + rest
    }

    /** The account a new conversation, group or Bijou goes to without asking: the filtered one, or the only one. */
    fun implicitTarget(accounts: List<Account>, filter: String?): Account? =
        filter?.let { id -> accounts.firstOrNull { it.id == id } } ?: accounts.singleOrNull()

    /** The text of the notifications with two accounts or more: « Asso · Léa ». */
    fun notificationTitle(title: String, shortName: String, accountCount: Int): String =
        if (accountCount >= 2) "$shortName · $title" else title
}

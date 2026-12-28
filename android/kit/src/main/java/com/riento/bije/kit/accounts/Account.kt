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
    /** The canonical address without its scheme (`bije.example.org`, `bije.example.org:8443`), shown under my name. */
    val host: String get() = Accounts.host(serverUrl)

    /** The server's full name: its own, else its host without the port (a server older than `/server/info`). */
    val serverName: String get() = server?.name?.takeIf { it.isNotBlank() } ?: Accounts.hostName(serverUrl)
}

/** The files of an account on this device. */
object AccountFiles {
    /** The single account of the app before the multi-server: it keeps its database and token (no re-download). */
    const val LEGACY_ID = "1"
    const val LEGACY_DATABASE = "bije.sqlite"
    const val LEGACY_TOKEN_KEY = "token.v2"

    fun databaseName(id: String): String = if (id == LEGACY_ID) LEGACY_DATABASE else "bije-$id.sqlite"

    fun tokenKey(id: String): String = if (id == LEGACY_ID) LEGACY_TOKEN_KEY else "token.$id"

    private val ID = Regex("[0-9a-f]{8}")
    private val DATABASE = Regex("bije-([0-9a-f]{8})\\.sqlite")
    private val TOKEN = Regex("token\\.([0-9a-f]{8})")

    /**
     * The files an interrupted sign-in (or a logout cut short) left behind, swept at launch: only names this app makes
     * for an added account ([newId]'s 8 hex digits) whose id is in no account. Never account 1's files (`bije.sqlite`,
     * `token.v2`): its migration may still be due.
     */
    fun orphanDatabases(names: Collection<String>, known: Set<String>): List<String> =
        names.filter { name -> DATABASE.matchEntire(name)?.groupValues?.get(1)?.let { it !in known } == true }

    fun orphanTokenKeys(keys: Collection<String>, known: Set<String>): List<String> =
        keys.filter { key -> TOKEN.matchEntire(key)?.groupValues?.get(1)?.let { it !in known } == true }

    /** Ids (push keys, local images) of added accounts that are gone. */
    fun orphanIds(ids: Collection<String>, known: Set<String>): List<String> = ids.filter { ID.matches(it) && it !in known }
}

object Accounts {
    /** At most 8 accounts. */
    const val LIMIT = 8

    /** The canonical address without its scheme: the host, with its port when it is not the default one. */
    fun host(serverUrl: String): String =
        canonical(serverUrl)?.substringAfter("://") ?: serverUrl.substringAfter("://").trimEnd('/')

    /** The host alone, without scheme nor port: the name of a server older than `/server/info` (rule 7). */
    fun hostName(serverUrl: String): String = runCatching { URI(serverUrl.trim()) }.getOrNull()?.host?.lowercase()
        ?: host(serverUrl).substringBefore(':')

    /**
     * The account a push, a link or a notification names by its `server` (the server's `PUBLIC_URL`, maybe with a
     * trailing slash, another case or the default port): same canonical address. null when none matches.
     */
    fun forServer(accounts: List<Account>, server: String?): Account? {
        val key = server?.let(::canonical) ?: return null
        return accounts.firstOrNull { canonical(it.serverUrl) == key }
    }

    /**
     * The account a plain push names (a server without the relay, or an older one, rule 4): by its `server`, else by
     * the account whose conversations include [conversationId] ([knows]), else the only account. null: none found
     * (a tap still opens the app).
     */
    fun forPlainPush(
        accounts: List<Account>, server: String?, conversationId: String?, knows: (Account, String) -> Boolean,
    ): Account? {
        if (!server.isNullOrBlank()) forServer(accounts, server)?.let { return it }
        if (!conversationId.isNullOrBlank()) accounts.firstOrNull { knows(it, conversationId) }?.let { return it }
        return accounts.singleOrNull()
    }

    /**
     * The canonical address (rule 6, `contract/cases/server_color.json`): scheme and host in lowercase, no path nor
     * trailing slash, the port dropped when it is the scheme's default (443 in https, 80 in http). null for anything
     * that is no `scheme://host` address.
     */
    fun canonical(server: String): String? {
        val uri = runCatching { URI(server.trim()) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        val host = uri.host?.lowercase() ?: return null
        val port = uri.port.takeIf { it != -1 && !(scheme == "https" && it == 443) && !(scheme == "http" && it == 80) }
        return "$scheme://$host" + (port?.let { ":$it" } ?: "")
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

package com.riento.bije.kit.accounts

import android.content.Context
import android.content.SharedPreferences
import com.riento.bije.kit.model.BijeJson
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import java.security.SecureRandom

/** Where the list of accounts and the app-wide choices live: private preferences in the app, memory in tests. */
interface AccountStorage {
    fun read(key: String): String?
    fun write(key: String, value: String?)
}

class InMemoryAccountStorage : AccountStorage {
    private val values = mutableMapOf<String, String>()
    @Synchronized override fun read(key: String) = values[key]
    @Synchronized override fun write(key: String, value: String?) {
        if (value == null) values.remove(key) else values[key] = value
    }
}

class PreferencesAccountStorage(private val prefs: SharedPreferences) : AccountStorage {
    constructor(context: Context) : this(context.getSharedPreferences("bije.accounts", Context.MODE_PRIVATE))
    override fun read(key: String): String? = prefs.getString(key, null)
    override fun write(key: String, value: String?) {
        prefs.edit().apply { if (value == null) remove(key) else putString(key, value) }.commit()
    }
}

/** An account is already on this device for that server and user. */
class DuplicateAccountException(val account: Account) : Exception("account already added")

/** The 8 accounts are there. */
class AccountLimitException : Exception("at most ${Accounts.LIMIT} accounts")

/**
 * The accounts of this device, in their order of addition, persisted at each change; the list's filter, and the last
 * server address typed (kept across logouts, offered by the next sign-in).
 */
class AccountRegistry(private val storage: AccountStorage, private val random: SecureRandom = SecureRandom()) {
    private val serializer = ListSerializer(Account.serializer())
    private val _accounts = MutableStateFlow(load())
    val accounts: StateFlow<List<Account>> = _accounts

    private val _filter = MutableStateFlow(storage.read(FILTER))

    /** The list's filter: an account id, or null for « Tous ». Kept until changed. */
    val filter: StateFlow<String?> = _filter

    private fun load(): List<Account> =
        storage.read(ACCOUNTS)?.let { runCatching { BijeJson.decodeFromString(serializer, it) }.getOrNull() }.orEmpty()

    private fun save(accounts: List<Account>) = storage.write(ACCOUNTS, BijeJson.encodeToString(serializer, accounts))

    fun account(id: String): Account? = _accounts.value.firstOrNull { it.id == id }

    /** A new id, never used by an account of this device (nor by the migrated one). */
    @Synchronized
    fun newId(): String {
        while (true) {
            val id = (1..8).map { "0123456789abcdef"[random.nextInt(16)] }.joinToString("")
            if (account(id) == null && id != AccountFiles.LEGACY_ID) return id
        }
    }

    /** Throws [DuplicateAccountException] for the same server and user, [AccountLimitException] past 8. */
    @Synchronized
    fun add(account: Account) {
        val current = _accounts.value
        current.firstOrNull { it.userId == account.userId && Accounts.canonical(it.serverUrl) == Accounts.canonical(account.serverUrl) }
            ?.let { throw DuplicateAccountException(it) }
        if (current.size >= Accounts.LIMIT) throw AccountLimitException()
        val next = current + account
        save(next)
        _accounts.value = next
    }

    @Synchronized
    fun update(id: String, change: (Account) -> Account) {
        val next = _accounts.value.map { if (it.id == id) change(it) else it }
        if (next == _accounts.value) return
        save(next)
        _accounts.value = next
    }

    @Synchronized
    fun remove(id: String) {
        val next = _accounts.value.filter { it.id != id }
        save(next)
        _accounts.value = next
        if (_filter.value == id) setFilter(null)
    }

    fun setFilter(accountId: String?) {
        storage.write(FILTER, accountId)
        _filter.update { accountId }
    }

    var lastServerUrl: String?
        get() = storage.read(LAST_SERVER)
        set(value) = storage.write(LAST_SERVER, value)

    /** Whether the single-account app's data was already looked at (migration done, or nothing to migrate). */
    var migrated: Boolean
        get() = storage.read(MIGRATED) == "1"
        set(value) = storage.write(MIGRATED, if (value) "1" else null)

    private companion object {
        const val ACCOUNTS = "accounts.v1"
        const val FILTER = "filter"
        const val LAST_SERVER = "lastServerUrl"
        const val MIGRATED = "migrated"
    }
}

/**
 * Migration from the single-account app: at the first launch of this version, its database, token and server become
 * account n° 1 ([AccountFiles.LEGACY_ID], same files), with nothing downloaded again. Runs once.
 */
object AccountMigration {
    /**
     * [legacyServer] and [legacyUser]: what the old database names (its meta); [hasLegacyToken]: a token is stored
     * under the old key. Returns the migrated account, or null when there was nothing to migrate.
     */
    fun run(registry: AccountRegistry, legacyServer: () -> String?, legacyUser: () -> String?, hasLegacyToken: () -> Boolean, now: Long): Account? {
        if (registry.migrated) return null
        registry.migrated = true
        if (registry.accounts.value.isNotEmpty()) return null
        val server = legacyServer()
        if (server != null) registry.lastServerUrl = server
        val user = legacyUser() ?: return null
        if (server == null || !hasLegacyToken()) return null
        val account = Account(AccountFiles.LEGACY_ID, server, user, addedAt = now)
        registry.add(account)
        return account
    }
}

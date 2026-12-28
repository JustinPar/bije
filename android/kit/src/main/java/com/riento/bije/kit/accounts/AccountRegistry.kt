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

/** An account is already on this device for that server (one account per server, rule 1). */
class DuplicateAccountException(val account: Account) : Exception("account already added")

/** The 8 accounts are there. */
class AccountLimitException : Exception("at most ${Accounts.LIMIT} accounts")

/**
 * The accounts of this device, in their order of addition, persisted at each change; the list's filter, and the last
 * server address typed (kept across logouts, offered by the next sign-in).
 */
class AccountRegistry(private val storage: AccountStorage, private val random: SecureRandom = SecureRandom()) {
    private val serializer = ListSerializer(Account.serializer())

    /**
     * false when the stored list exists but cannot be read (rule 2): it is then never written over (the accounts stay
     * empty for this launch, nothing is migrated), and read again at the next launch.
     */
    var isReadable: Boolean = true
        private set

    private val _accounts = MutableStateFlow(load())
    val accounts: StateFlow<List<Account>> = _accounts

    private val _filter = MutableStateFlow(storage.read(FILTER))

    /** The list's filter: an account id, or null for « Tous ». Kept until changed. */
    val filter: StateFlow<String?> = _filter

    private fun load(): List<Account> {
        val stored = try {
            storage.read(ACCOUNTS)
        } catch (e: Exception) {
            unreadable(e)
            return emptyList()
        } ?: return emptyList()
        return try {
            BijeJson.decodeFromString(serializer, stored)
        } catch (e: Exception) {
            unreadable(e)
            emptyList()
        }
    }

    private fun unreadable(e: Exception) {
        isReadable = false
        runCatching { android.util.Log.e("Bije", "the list of accounts cannot be read; kept as it is", e) }
    }

    /** Never over a list that could not be read: the change lives in memory only, for this launch. */
    private fun save(accounts: List<Account>) {
        if (!isReadable) return
        storage.write(ACCOUNTS, BijeJson.encodeToString(serializer, accounts))
    }

    fun account(id: String): Account? = _accounts.value.firstOrNull { it.id == id }

    /** A new id, never used by an account of this device (nor by the migrated one). */
    @Synchronized
    fun newId(): String {
        while (true) {
            val id = (1..8).map { "0123456789abcdef"[random.nextInt(16)] }.joinToString("")
            if (account(id) == null && id != AccountFiles.LEGACY_ID) return id
        }
    }

    /** Throws [DuplicateAccountException] for a server I already have an account on, [AccountLimitException] past 8. */
    @Synchronized
    fun add(account: Account) {
        val current = _accounts.value
        Accounts.forServer(current, account.serverUrl)?.let { throw DuplicateAccountException(it) }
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
 * account n° 1 ([AccountFiles.LEGACY_ID], same files), with nothing downloaded again. Idempotent, and marked done only
 * once it succeeded (rule 2): a database or token that cannot be read now is tried again at the next launch.
 */
object AccountMigration {
    /**
     * [legacyServer] and [legacyUser]: what the old database names (its meta), throwing when it cannot be read;
     * [hasLegacyToken]: a token is stored under the old key (present, readable or not). Returns the migrated account,
     * or null when there was nothing to migrate, or it must be tried again.
     */
    fun run(registry: AccountRegistry, legacyServer: () -> String?, legacyUser: () -> String?, hasLegacyToken: () -> Boolean, now: Long): Account? {
        if (registry.migrated || !registry.isReadable) return null
        // Already there (a launch stopped before marking it), or accounts added since: done.
        if (registry.accounts.value.isNotEmpty()) {
            registry.migrated = true
            return null
        }
        val (server, user, hasToken) = try {
            Triple(legacyServer(), legacyUser(), hasLegacyToken())
        } catch (e: Exception) {
            runCatching { android.util.Log.w("Bije", "migration postponed: the old account cannot be read", e) }
            return null
        }
        if (server != null) registry.lastServerUrl = server
        if (server == null || user == null || !hasToken) {
            registry.migrated = true
            return null
        }
        val account = Account(AccountFiles.LEGACY_ID, server, user, addedAt = now)
        registry.add(account)
        registry.migrated = true
        return account
    }
}

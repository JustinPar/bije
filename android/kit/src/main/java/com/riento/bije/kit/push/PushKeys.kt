package com.riento.bije.kit.push

import android.content.Context
import android.content.SharedPreferences
import com.riento.bije.kit.session.KeystoreCipher
import com.riento.bije.kit.session.TokenCipher
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import java.security.SecureRandom
import java.util.Base64

/** What `POST /devices/push-token` carries for the relay (#13): the public key (base64) and its id. */
data class PushKey(val publicKey: String, val keyId: String)

/**
 * One X25519 key pair per account on this device (#13), made on first use and kept: the secret key sealed by
 * [cipher] (the Android Keystore in the app) in private preferences. A push names its key by `key_id`, which
 * gives the account.
 */
class PushKeyStore(private val prefs: SharedPreferences, private val cipher: TokenCipher, private val random: SecureRandom = SecureRandom()) {
    constructor(context: Context) : this(context.getSharedPreferences("bije.push", Context.MODE_PRIVATE), KeystoreCipher("bije.push.key"))

    class Entry(val accountId: String, val keyId: String, val keys: PushKeyPair) {
        val publicKey: PushKey get() = PushKey(Base64.getEncoder().encodeToString(keys.publicKey), keyId)
    }

    /**
     * The account's pair, made now if it has none, or if its secret can no longer be decrypted for good (Keystore key
     * gone after a restore elsewhere, altered value). A passing Keystore error throws instead: the key stays, the
     * account goes without relay key this time.
     */
    @Synchronized
    fun keyFor(accountId: String): Entry {
        when (val read = read(accountId)) {
            is Read.Found -> return read.entry
            is Read.Passing -> throw read.error
            Read.Absent, Read.Lost -> Unit
        }
        val pair = PushSeal.generateKeyPair(random)
        val keyId = newKeyId()
        val sealed = Base64.getEncoder().encodeToString(cipher.encrypt(pair.secretKey))
        prefs.edit().putString(PREFIX + accountId, "$keyId:$sealed").commit()
        return Entry(accountId, keyId, pair)
    }

    /** The account whose key a push names, readable or not; null for a key forgotten since, or another install's. */
    @Synchronized
    fun accountOfKeyId(keyId: String): String? = prefs.all.entries.firstOrNull { (key, value) ->
        key.startsWith(PREFIX) && (value as? String)?.substringBefore(':') == keyId
    }?.key?.removePrefix(PREFIX)

    /** The pair a push names, or null (unknown key, or a secret that cannot be read now). */
    @Synchronized
    fun byKeyId(keyId: String): Entry? = accountOfKeyId(keyId)?.let { (read(it) as? Read.Found)?.entry }

    /** An account's pair, or null (none, or a secret that cannot be read now); never makes one. */
    @Synchronized
    fun pairOf(accountId: String): PushKeyPair? = (read(accountId) as? Read.Found)?.entry?.keys

    /** The accounts that have a key on this device (the sweep of orphans at launch). */
    @Synchronized
    fun accountIds(): Set<String> = prefs.all.keys.filter { it.startsWith(PREFIX) }.map { it.removePrefix(PREFIX) }.toSet()

    /** Logout of an account: its key goes; a later sign-in makes a new one. */
    @Synchronized
    fun remove(accountId: String) {
        prefs.edit().remove(PREFIX + accountId).commit()
    }

    private sealed interface Read {
        data class Found(val entry: Entry) : Read
        data object Absent : Read
        /** Can never be decrypted again: made anew. */
        data object Lost : Read
        /** A passing Keystore error: kept, tried again later. */
        data class Passing(val error: Exception) : Read
    }

    private fun read(accountId: String): Read {
        val stored = prefs.getString(PREFIX + accountId, null) ?: return Read.Absent
        val keyId = stored.substringBefore(':')
        return try {
            val secret = cipher.decrypt(Base64.getDecoder().decode(stored.substringAfter(':')))
            Read.Found(Entry(accountId, keyId, PushKeyPair(secret, PushSeal.publicKey(secret))))
        } catch (e: Exception) {
            if (isPermanent(e)) Read.Lost else Read.Passing(e)
        }
    }

    private fun isPermanent(e: Exception): Boolean =
        e is javax.crypto.AEADBadTagException || e is java.security.UnrecoverableKeyException ||
            e is IllegalArgumentException || e.javaClass.name == "android.security.keystore.KeyPermanentlyInvalidatedException"

    /** 16 characters of `A-Za-z0-9-_` (the server takes 1 to 32). */
    private fun newKeyId(): String {
        val bytes = ByteArray(12).also(random::nextBytes)
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    }

    private companion object {
        const val PREFIX = "key."
    }
}

/** A push as FCM delivered it: sealed by the relay (#13), or plain (a server without relay, older apps' path). */
sealed interface IncomingPush {
    /** The fields `PushPayload.parse` reads (`type`, `conversation_id`, …), and the server it names, when known. */
    val fields: Map<String, String>?

    /** Why a sealed push gave no fields (logged; only a known key's failure shows « Nouveau message sur Bije »). */
    enum class Failure { UNKNOWN_KEY, KEY_UNREADABLE, BAD_BASE64, NOT_OPENED, NOT_JSON }

    /**
     * [accountId]: the account whose key `key_id` names (null: unknown, nothing is shown). [fields] null: the box
     * did not open, [failure] says why. [kind]: `message` or `silent`.
     */
    data class Sealed(
        val keyId: String, val accountId: String?, val kind: String, override val fields: Map<String, String>?, val failure: Failure? = null,
    ) : IncomingPush

    data class Plain(override val fields: Map<String, String>) : IncomingPush

    companion object {
        const val FALLBACK_TITLE = "Bije"
        const val FALLBACK_BODY = "Nouveau message sur Bije"

        /** [accountOf]: the account a key id names; [keysOf]: its pair, null when it cannot be read now. */
        fun decode(data: Map<String, String>, accountOf: (keyId: String) -> String?, keysOf: (accountId: String) -> PushKeyPair?): IncomingPush {
            val keyId = data["key_id"]
            val sealed = data["p"]
            if (keyId.isNullOrBlank() || sealed.isNullOrBlank()) return Plain(data)
            val kind = data["kind"] ?: "message"
            val accountId = accountOf(keyId) ?: return Sealed(keyId, null, kind, null, Failure.UNKNOWN_KEY)
            fun failed(failure: Failure) = Sealed(keyId, accountId, kind, null, failure)
            val keys = keysOf(accountId) ?: return failed(Failure.KEY_UNREADABLE)
            val bytes = try {
                Base64.getDecoder().decode(sealed.trim())
            } catch (_: IllegalArgumentException) {
                return failed(Failure.BAD_BASE64)
            }
            val plain = PushSeal.open(bytes, keys) ?: return failed(Failure.NOT_OPENED)
            val fields = fieldsOf(plain) ?: return failed(Failure.NOT_JSON)
            return Sealed(keyId, accountId, kind, fields)
        }

        /** The same, with the app's key store. */
        fun decode(data: Map<String, String>, keys: PushKeyStore): IncomingPush =
            decode(data, keys::accountOfKeyId, keys::pairOf)

        /**
         * The sealed JSON (`{"server","kind","title",…}`) as the flat strings of a plain push: `kind` becomes `type`.
         * null when it is no JSON object.
         */
        fun fieldsOf(plaintext: ByteArray): Map<String, String>? = runCatching {
            val o = com.riento.bije.kit.model.BijeJson.parseToJsonElement(String(plaintext, Charsets.UTF_8)).jsonObject
            o.fieldsMap()
        }.getOrNull()

        private fun JsonObject.fieldsMap(): Map<String, String> = buildMap {
            for ((key, value) in this@fieldsMap) {
                if (value is JsonNull || value !is JsonPrimitive) continue
                put(if (key == "kind") "type" else key, value.content)
            }
        }
    }
}

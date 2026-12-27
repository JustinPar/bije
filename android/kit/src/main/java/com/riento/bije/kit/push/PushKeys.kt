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

    /** The account's pair, made now if it has none (or its secret can no longer be read). */
    @Synchronized
    fun keyFor(accountId: String): Entry {
        read(accountId)?.let { return it }
        val pair = PushSeal.generateKeyPair(random)
        val keyId = newKeyId()
        val sealed = Base64.getEncoder().encodeToString(cipher.encrypt(pair.secretKey))
        prefs.edit().putString(PREFIX + accountId, "$keyId:$sealed").commit()
        return Entry(accountId, keyId, pair)
    }

    /** The pair a push names, or null (a key forgotten since, or another install's). */
    @Synchronized
    fun byKeyId(keyId: String): Entry? = prefs.all.keys.filter { it.startsWith(PREFIX) }.firstNotNullOfOrNull { key ->
        val accountId = key.removePrefix(PREFIX)
        val stored = prefs.getString(key, null) ?: return@firstNotNullOfOrNull null
        if (stored.substringBefore(':') != keyId) null else read(accountId)
    }

    /** Logout of an account: its key goes; a later sign-in makes a new one. */
    @Synchronized
    fun remove(accountId: String) {
        prefs.edit().remove(PREFIX + accountId).commit()
    }

    private fun read(accountId: String): Entry? {
        val stored = prefs.getString(PREFIX + accountId, null) ?: return null
        val keyId = stored.substringBefore(':')
        return try {
            val secret = cipher.decrypt(Base64.getDecoder().decode(stored.substringAfter(':')))
            Entry(accountId, keyId, PushKeyPair(secret, PushSeal.publicKey(secret)))
        } catch (_: Exception) {
            null
        }
    }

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

    /** [fields] null: the box did not open (unknown key, altered): « Nouveau message sur Bije ». [kind]: `message` or `silent`. */
    data class Sealed(val keyId: String, val accountId: String?, val kind: String, override val fields: Map<String, String>?) : IncomingPush

    data class Plain(override val fields: Map<String, String>) : IncomingPush

    companion object {
        const val FALLBACK_TITLE = "Bije"
        const val FALLBACK_BODY = "Nouveau message sur Bije"

        fun decode(data: Map<String, String>, lookup: (keyId: String) -> PushKeyStore.Entry?): IncomingPush {
            val keyId = data["key_id"]
            val sealed = data["p"]
            if (keyId.isNullOrBlank() || sealed.isNullOrBlank()) return Plain(data)
            val kind = data["kind"] ?: "message"
            val entry = lookup(keyId)
            val fields = entry?.let { e ->
                runCatching { Base64.getDecoder().decode(sealed) }.getOrNull()?.let { PushSeal.open(it, e.keys) }?.let(::fieldsOf)
            }
            return Sealed(keyId, entry?.accountId, kind, fields)
        }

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

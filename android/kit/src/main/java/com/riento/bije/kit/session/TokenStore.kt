package com.riento.bije.kit.session

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.security.UnrecoverableKeyException
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Where the session token lives. The app uses the Android Keystore; tests use memory. */
interface TokenStore {
    fun token(): String?
    fun save(token: String)
    fun clear()

    /**
     * Whether a token is stored at all, readable or not: false only when it is truly absent. A passing Keystore error
     * makes [token] null but keeps this true (multi-server: an account is forgotten only on false, rule 2).
     */
    fun hasStoredToken(): Boolean = token() != null
}

open class InMemoryTokenStore(private var value: String? = null) : TokenStore {
    @Synchronized override fun token(): String? = value
    @Synchronized override fun save(token: String) { value = token }
    @Synchronized override fun clear() { value = null }
}

/** Seals the token; the app's one keeps its key in the Android Keystore. */
interface TokenCipher {
    fun encrypt(plain: ByteArray): ByteArray
    fun decrypt(sealed: ByteArray): ByteArray
}

/** AES-GCM with a key that never leaves the Android Keystore. Output: 12-byte IV then ciphertext. */
class KeystoreCipher(private val alias: String = "bije.session.key") : TokenCipher {
    private fun key(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return generator.generateKey()
    }

    override fun encrypt(plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        return cipher.iv + cipher.doFinal(plain)
    }

    override fun decrypt(sealed: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, sealed, 0, 12))
        return cipher.doFinal(sealed, 12, sealed.size - 12)
    }
}

/**
 * The token sealed by [cipher], stored in private preferences, and kept in memory once read
 * (every request and every image needs it). A token that can no longer be decrypted (key gone
 * after a restore on another device, for example) reads as no session and is dropped; a passing
 * Keystore error reads as no session this time but keeps the stored token for the next try.
 */
class KeystoreTokenStore(
    private val prefs: SharedPreferences,
    private val cipher: TokenCipher = KeystoreCipher(),
    /** One per account (multi-server): `AccountFiles.tokenKey`; the single account of older versions kept `token.v2`. */
    private val key: String = KEY,
) : TokenStore {
    constructor(context: Context) : this(context.getSharedPreferences("bije.session", Context.MODE_PRIVATE))

    private var cached: String? = null

    @Synchronized
    override fun token(): String? {
        cached?.let { return it }
        val stored = prefs.getString(key, null) ?: return null
        return try {
            String(cipher.decrypt(Base64.decode(stored, Base64.NO_WRAP)), Charsets.UTF_8).also { cached = it }
        } catch (e: Exception) {
            if (e is AEADBadTagException || e is UnrecoverableKeyException || e is KeyPermanentlyInvalidatedException ||
                e is IllegalArgumentException
            ) {
                clear()
            }
            null
        }
    }

    @Synchronized
    override fun hasStoredToken(): Boolean = cached != null || prefs.contains(key)

    @Synchronized
    override fun save(token: String) {
        val sealed = cipher.encrypt(token.toByteArray(Charsets.UTF_8))
        prefs.edit().putString(key, Base64.encodeToString(sealed, Base64.NO_WRAP)).commit()
        cached = token
    }

    @Synchronized
    override fun clear() {
        cached = null
        prefs.edit().remove(key).commit()
    }

    private companion object {
        const val KEY = "token.v2"
    }
}

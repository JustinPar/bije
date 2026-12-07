package com.riento.bije.kit.session

import android.content.Context
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import java.security.KeyStoreException
import javax.crypto.AEADBadTagException

@RunWith(RobolectricTestRunner::class)
class TokenStoreTest {
    private val prefs = RuntimeEnvironment.getApplication().getSharedPreferences("bije.test.${System.nanoTime()}", Context.MODE_PRIVATE)

    /** Reversible "encryption" that can be told to fail like the Keystore does. */
    private class FakeCipher : TokenCipher {
        var failure: Exception? = null
        var decrypts = 0
        override fun encrypt(plain: ByteArray) = plain.reversedArray()
        override fun decrypt(sealed: ByteArray): ByteArray {
            decrypts++
            failure?.let { throw it }
            return sealed.reversedArray()
        }
    }

    @Test
    fun roundTripAndClear() {
        val store = KeystoreTokenStore(prefs, FakeCipher())
        store.save("tok")
        assertEquals("tok", KeystoreTokenStore(prefs, FakeCipher()).token())
        store.clear()
        assertNull(KeystoreTokenStore(prefs, FakeCipher()).token())
    }

    @Test
    fun theTokenIsDecryptedOnceThenKeptInMemory() {
        KeystoreTokenStore(prefs, FakeCipher()).save("tok")
        val cipher = FakeCipher()
        val store = KeystoreTokenStore(prefs, cipher)
        repeat(5) { assertEquals("tok", store.token()) }
        assertEquals(1, cipher.decrypts)
    }

    @Test
    fun aPassingKeystoreErrorKeepsTheStoredToken() {
        KeystoreTokenStore(prefs, FakeCipher()).save("tok")
        val failing = FakeCipher().apply { failure = KeyStoreException("busy") }
        assertNull(KeystoreTokenStore(prefs, failing).token())
        assertEquals("the token survives for the next try", "tok", KeystoreTokenStore(prefs, FakeCipher()).token())
    }

    @Test
    fun aTokenThatCanNoLongerBeDecryptedIsDropped() {
        KeystoreTokenStore(prefs, FakeCipher()).save("tok")
        val broken = FakeCipher().apply { failure = AEADBadTagException("tampered or another key") }
        assertNull(KeystoreTokenStore(prefs, broken).token())
        assertNull(KeystoreTokenStore(prefs, FakeCipher()).token())
    }
}

package com.riento.bije.kit.push

import org.bouncycastle.crypto.digests.Blake2bDigest
import org.bouncycastle.crypto.engines.XSalsa20Engine
import org.bouncycastle.crypto.macs.Poly1305
import org.bouncycastle.crypto.params.KeyParameter
import org.bouncycastle.crypto.params.ParametersWithIV
import org.bouncycastle.math.ec.rfc7748.X25519
import java.security.MessageDigest
import java.security.SecureRandom

/** An X25519 key pair of one account on this device (#13): 32 bytes each. */
class PushKeyPair(val secretKey: ByteArray, val publicKey: ByteArray) {
    init {
        require(secretKey.size == 32 && publicKey.size == 32) { "X25519 keys are 32 bytes" }
    }
}

/**
 * libsodium's sealed box (`crypto_box_seal_open`), in plain JVM code over Bouncy Castle's primitives, so the unit
 * tests open the shared vectors (`contract/cases/push_seal.json`). Format: ephemeral public key (32) ‖ Poly1305 tag
 * (16) ‖ ciphertext; nonce = BLAKE2b-192(ephemeral public key ‖ recipient public key); key = HSalsa20(X25519 shared
 * secret, 0); then XSalsa20-Poly1305 (`crypto_secretbox`).
 */
object PushSeal {
    private const val KEY = 32
    private const val TAG = 16
    private const val NONCE = 24

    fun generateKeyPair(random: SecureRandom = SecureRandom()): PushKeyPair {
        val secret = ByteArray(KEY)
        X25519.generatePrivateKey(random, secret)
        val public = ByteArray(KEY)
        X25519.generatePublicKey(secret, 0, public, 0)
        return PushKeyPair(secret, public)
    }

    fun publicKey(secretKey: ByteArray): ByteArray = ByteArray(KEY).also { X25519.generatePublicKey(secretKey, 0, it, 0) }

    /** The plaintext, or null when the box was not sealed for [keys] or was altered. */
    fun open(sealed: ByteArray, keys: PushKeyPair): ByteArray? {
        if (sealed.size < KEY + TAG) return null
        val ephemeral = sealed.copyOfRange(0, KEY)
        val shared = ByteArray(KEY)
        // false for a low-order point (all-zero shared secret), which libsodium refuses too.
        if (!X25519.calculateAgreement(keys.secretKey, 0, ephemeral, 0, shared, 0)) return null
        if (shared.all { it == 0.toByte() }) return null
        val boxKey = hsalsa20(shared, ByteArray(16))
        val nonce = Blake2bDigest(NONCE * 8).run {
            update(ephemeral, 0, KEY)
            update(keys.publicKey, 0, KEY)
            ByteArray(NONCE).also { doFinal(it, 0) }
        }
        val tag = sealed.copyOfRange(KEY, KEY + TAG)
        val cipher = sealed.copyOfRange(KEY + TAG, sealed.size)
        val stream = XSalsa20Engine().apply { init(false, ParametersWithIV(KeyParameter(boxKey), nonce)) }
        val polyKey = ByteArray(32).also { stream.processBytes(ByteArray(32), 0, 32, it, 0) }
        val mac = Poly1305().apply { init(KeyParameter(polyKey)) }
        mac.update(cipher, 0, cipher.size)
        val expected = ByteArray(TAG).also { mac.doFinal(it, 0) }
        if (!MessageDigest.isEqual(expected, tag)) return null
        return ByteArray(cipher.size).also { stream.processBytes(cipher, 0, cipher.size, it, 0) }
    }

    /** HSalsa20 (the core of XSalsa20's key derivation): 32-byte key, 16-byte input, 32-byte output. */
    internal fun hsalsa20(key: ByteArray, input: ByteArray): ByteArray {
        fun le(b: ByteArray, i: Int) = (b[i].toInt() and 0xff) or ((b[i + 1].toInt() and 0xff) shl 8) or
            ((b[i + 2].toInt() and 0xff) shl 16) or ((b[i + 3].toInt() and 0xff) shl 24)
        val x = IntArray(16)
        x[0] = 0x61707865; x[5] = 0x3320646e; x[10] = 0x79622d32; x[15] = 0x6b206574
        for (i in 0 until 4) {
            x[1 + i] = le(key, 4 * i)
            x[11 + i] = le(key, 16 + 4 * i)
            x[6 + i] = le(input, 4 * i)
        }
        fun r(a: Int, b: Int, c: Int, n: Int) { x[a] = x[a] xor Integer.rotateLeft(x[b] + x[c], n) }
        repeat(10) {
            r(4, 0, 12, 7); r(8, 4, 0, 9); r(12, 8, 4, 13); r(0, 12, 8, 18)
            r(9, 5, 1, 7); r(13, 9, 5, 9); r(1, 13, 9, 13); r(5, 1, 13, 18)
            r(14, 10, 6, 7); r(2, 14, 10, 9); r(6, 2, 14, 13); r(10, 6, 2, 18)
            r(3, 15, 11, 7); r(7, 3, 15, 9); r(11, 7, 3, 13); r(15, 11, 7, 18)
            r(1, 0, 3, 7); r(2, 1, 0, 9); r(3, 2, 1, 13); r(0, 3, 2, 18)
            r(6, 5, 4, 7); r(7, 6, 5, 9); r(4, 7, 6, 13); r(5, 4, 7, 18)
            r(11, 10, 9, 7); r(8, 11, 10, 9); r(9, 8, 11, 13); r(10, 9, 8, 18)
            r(12, 15, 14, 7); r(13, 12, 15, 9); r(14, 13, 12, 13); r(15, 14, 13, 18)
        }
        val out = ByteArray(32)
        intArrayOf(0, 5, 10, 15, 6, 7, 8, 9).forEachIndexed { i, w ->
            for (j in 0 until 4) out[4 * i + j] = (x[w] ushr (8 * j)).toByte()
        }
        return out
    }
}

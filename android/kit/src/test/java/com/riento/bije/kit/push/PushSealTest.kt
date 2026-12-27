package com.riento.bije.kit.push

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.Base64

/** The shared vectors (`contract/cases/push_seal.json`): every box opens, every `must_not_open` is refused. */
class PushSealTest {
    private val cases = Json.parseToJsonElement(
        File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/push_seal.json").readText(),
    ).jsonObject

    private fun b64(s: String) = Base64.getDecoder().decode(s)

    private val keys: Map<String, PushKeyPair> = cases.getValue("keys").jsonArray.associate {
        val o = it.jsonObject
        o.str("name") to PushKeyPair(b64(o.str("secret_key")), b64(o.str("public_key")))
    }

    private fun JsonObject.str(key: String) = getValue(key).jsonPrimitive.content

    @Test
    fun publicKeysFollowFromTheSecretOnes() {
        keys.values.forEach { assertArrayEquals(it.publicKey, PushSeal.publicKey(it.secretKey)) }
    }

    @Test
    fun opensEveryBox() {
        val boxes = cases.getValue("boxes").jsonArray
        assertTrue(boxes.size >= 2)
        boxes.forEach { box ->
            val o = box.jsonObject
            val opened = PushSeal.open(b64(o.str("sealed")), keys.getValue(o.str("key")))
            assertNotNull("${o.str("producer")} for ${o.str("key")}", opened)
            assertEquals(o.str("plaintext"), String(opened!!, Charsets.UTF_8))
        }
    }

    @Test
    fun refusesWhatMustNotOpen() {
        val refused = cases.getValue("must_not_open").jsonArray
        assertTrue(refused.isNotEmpty())
        refused.forEach { box ->
            val o = box.jsonObject
            val sealed = runCatching { b64(o.str("sealed")) }.getOrNull() ?: return@forEach
            assertNull(o.str("why"), PushSeal.open(sealed, keys.getValue(o.str("key"))))
        }
    }

    @Test
    fun aFreshPairOpensNothingSealedForAnother() {
        val pair = PushSeal.generateKeyPair()
        assertArrayEquals(pair.publicKey, PushSeal.publicKey(pair.secretKey))
        val box = cases.getValue("boxes").jsonArray.first().jsonObject
        assertNull(PushSeal.open(b64(box.str("sealed")), pair))
    }

    @Test
    fun aLowOrderEphemeralKeyIsRefused() {
        // 32 zero bytes: the shared secret is all zeros whatever the secret key (libsodium refuses it too).
        val sealed = ByteArray(32) + ByteArray(16) + "{}".toByteArray()
        keys.values.forEach { assertNull(PushSeal.open(sealed, it)) }
        assertNull(PushSeal.open(ByteArray(40), keys.values.first()))
    }

    @Test
    fun anAlteredTagOrCiphertextIsRefused() {
        val o = cases.getValue("boxes").jsonArray.first().jsonObject
        val sealed = b64(o.str("sealed"))
        val key = keys.getValue(o.str("key"))
        assertNotNull(PushSeal.open(sealed, key))
        val tag = sealed.copyOf().also { it[32] = (it[32].toInt() xor 1).toByte() }
        assertNull(PushSeal.open(tag, key))
        val body = sealed.copyOf().also { it[it.size - 1] = (it[it.size - 1].toInt() xor 1).toByte() }
        assertNull(PushSeal.open(body, key))
    }

    @Test
    fun hsalsa20MatchesLibsodium() {
        // crypto_core_hsalsa20 test vector (libsodium test/default/core3.c is xsalsa; this one is NaCl's core1.c).
        val shared = hex("4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742")
        val expected = hex("1b27556473e985d462cd51197a9a46c76009549eac6474f206c4ee0844f68389")
        assertArrayEquals(expected, PushSeal.hsalsa20(shared, ByteArray(16)))
    }

    private fun hex(s: String) = ByteArray(s.length / 2) { s.substring(2 * it, 2 * it + 2).toInt(16).toByte() }
}

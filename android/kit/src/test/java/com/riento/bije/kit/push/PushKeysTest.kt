package com.riento.bije.kit.push

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import com.riento.bije.kit.session.TokenCipher
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.io.File
import java.util.Base64

@RunWith(RobolectricTestRunner::class)
class PushKeysTest {
    /** Stands in for the Keystore: reversible, and never the plain secret. */
    private val cipher = object : TokenCipher {
        override fun encrypt(plain: ByteArray) = plain.map { (it.toInt() xor 0x5a).toByte() }.toByteArray()
        override fun decrypt(sealed: ByteArray) = encrypt(sealed)
    }
    private val prefs = ApplicationProvider.getApplicationContext<Context>().getSharedPreferences("push-test", Context.MODE_PRIVATE)

    @Test
    fun eachAccountKeepsItsOwnPair() {
        val keys = PushKeyStore(prefs, cipher)
        val a = keys.keyFor("a")
        val b = keys.keyFor("b")
        assertNotEquals(a.keyId, b.keyId)
        assertTrue(Regex("[A-Za-z0-9_-]{1,32}").matches(a.keyId))
        assertEquals(32, Base64.getDecoder().decode(a.publicKey.publicKey).size)
        // Kept: a second store reads the same pair.
        val again = PushKeyStore(prefs, cipher)
        assertArrayEquals(a.keys.secretKey, again.keyFor("a").keys.secretKey)
        assertEquals("b", again.byKeyId(b.keyId)?.accountId)
        assertNull(again.byKeyId("unknown"))
        // The secret is not stored as is.
        val raw = prefs.all.values.joinToString()
        assertTrue(Base64.getEncoder().encodeToString(a.keys.secretKey) !in raw)
        again.remove("a")
        assertNull(again.byKeyId(a.keyId))
    }

    private val vectors = Json.parseToJsonElement(
        File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/push_seal.json").readText(),
    ).jsonObject

    private fun aliceEntry(): PushKeyStore.Entry {
        val alice = vectors.getValue("keys").jsonArray.first { it.jsonObject["name"]!!.jsonPrimitive.content == "alice-iphone" }.jsonObject
        val secret = Base64.getDecoder().decode(alice["secret_key"]!!.jsonPrimitive.content)
        return PushKeyStore.Entry("acc", "k1", PushKeyPair(secret, PushSeal.publicKey(secret)))
    }

    @Test
    fun aRelayedPushOpensIntoThePlainFields() {
        val box = vectors.getValue("boxes").jsonArray.first().jsonObject
        val push = IncomingPush.decode(
            mapOf("key_id" to "k1", "p" to box["sealed"]!!.jsonPrimitive.content, "kind" to "message"),
        ) { if (it == "k1") aliceEntry() else null } as IncomingPush.Sealed
        assertEquals("acc", push.accountId)
        val fields = push.fields!!
        assertEquals("message", fields["type"])
        assertEquals("https://bije.example.org", fields["server"])
        assertEquals("42", fields["seq"])
        assertEquals("Léa dans Famille", fields["title"])
        assertEquals("3", fields["badge"])
        val payload = com.riento.bije.kit.presentation.PushPayload.parse(fields) as com.riento.bije.kit.presentation.PushPayload.Message
        assertEquals(42L, payload.seq)
        assertEquals("0b4c9f0e-6a4e-4d1e-9c55-2f5d1f7d8a01", payload.conversationId)
    }

    @Test
    fun aBoxThatDoesNotOpenHasNoFields() {
        val bad = vectors.getValue("must_not_open").jsonArray.first { it.jsonObject["key"]!!.jsonPrimitive.content == "alice-iphone" }.jsonObject["sealed"]!!.jsonPrimitive.content
        val push = IncomingPush.decode(mapOf("key_id" to "k1", "p" to bad, "kind" to "message")) { aliceEntry() } as IncomingPush.Sealed
        assertNull(push.fields)
        val unknown = IncomingPush.decode(mapOf("key_id" to "zz", "p" to bad, "kind" to "silent")) { null } as IncomingPush.Sealed
        assertNull(unknown.accountId)
        assertEquals("silent", unknown.kind)
        val plain = IncomingPush.decode(mapOf("type" to "read", "server" to "https://a.example")) { null }
        assertEquals("read", (plain as IncomingPush.Plain).fields["type"])
    }
}

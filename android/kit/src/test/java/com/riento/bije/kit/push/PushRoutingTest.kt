package com.riento.bije.kit.push

import com.riento.bije.kit.accounts.Account
import com.riento.bije.kit.accounts.AccountFiles
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which account a push is for, and whether it is shown (rules 3 and 4), as `AppServices.handlePush` applies it. */
class PushRoutingTest {
    private val famille = Account("a", "https://famille.example", "u1", 1)
    private val asso = Account("b", "https://asso.example", "u2", 2)
    private val accounts = listOf(famille, asso)
    private val none: (Account, String) -> Boolean = { _, _ -> false }

    private fun sealed(accountId: String?, fields: Map<String, String>?, kind: String = "message") =
        IncomingPush.Sealed("k", accountId, kind, fields, if (fields == null) IncomingPush.Failure.NOT_OPENED else null)

    @Test
    fun anUnknownKeyShowsNothing() {
        assertTrue(PushRouting.route(sealed(null, null), accounts, none) is PushRoute.Drop)
        // A key whose account was removed since.
        assertTrue(PushRouting.route(sealed("gone", mapOf("server" to "https://famille.example")), accounts, none) is PushRoute.Drop)
    }

    @Test
    fun aSealedContentNamingAnotherServerShowsNothing() {
        val other = sealed("a", mapOf("type" to "message", "server" to "https://asso.example"))
        assertTrue(PushRouting.route(other, accounts, none) is PushRoute.Drop)
        val missing = sealed("a", mapOf("type" to "message"))
        assertTrue(PushRouting.route(missing, accounts, none) is PushRoute.Drop)
        // The same server written another way is the same.
        val same = PushRouting.route(sealed("a", mapOf("type" to "message", "server" to "HTTPS://Famille.example:443/")), accounts, none)
        assertEquals(famille, (same as PushRoute.Deliver).account)
        assertTrue(same.show)
    }

    @Test
    fun aKnownKeyWhoseBoxDoesNotOpenFallsBack() {
        assertEquals(PushRoute.Fallback(famille, show = true), PushRouting.route(sealed("a", null), accounts, none))
        assertEquals(PushRoute.Fallback(famille, show = false), PushRouting.route(sealed("a", null, kind = "silent"), accounts, none))
        val off = listOf(famille.copy(notifications = false), asso)
        assertEquals(false, (PushRouting.route(sealed("a", null), off, none) as PushRoute.Fallback).show)
    }

    @Test
    fun aServerWhoseNotificationsAreOffShowsNothing() {
        val off = listOf(famille, asso.copy(notifications = false))
        val sealedRoute = PushRouting.route(sealed("b", mapOf("server" to "https://asso.example")), off, none) as PushRoute.Deliver
        assertEquals(false, sealedRoute.show)
        val plainRoute = PushRouting.route(IncomingPush.Plain(mapOf("server" to "https://asso.example/")), off, none) as PushRoute.Deliver
        assertEquals("b", plainRoute.account?.id)
        assertEquals(false, plainRoute.show)
    }

    @Test
    fun aPlainPushWithoutServerAndTwoAccountsGoesByItsConversation() {
        val push = IncomingPush.Plain(mapOf("type" to "message", "conversation_id" to "c-b"))
        // Not known yet (before the sync): no account, shown anyway.
        val before = PushRouting.route(push, accounts, none) as PushRoute.Deliver
        assertNull(before.account)
        assertTrue(before.show)
        val after = PushRouting.route(push, accounts) { account, conversation -> account.id == "b" && conversation == "c-b" } as PushRoute.Deliver
        assertEquals("b", after.account?.id)
        // One account: that one.
        assertEquals("a", (PushRouting.route(push, listOf(famille), none) as PushRoute.Deliver).account?.id)
    }

    @Test
    fun orphanFilesAreOnlyThoseOfGoneAddedAccounts() {
        val known = setOf("1", "0123abcd")
        assertEquals(
            listOf("bije-deadbeef.sqlite"),
            AccountFiles.orphanDatabases(listOf("bije.sqlite", "bije-0123abcd.sqlite", "bije-deadbeef.sqlite", "bije-deadbeef.sqlite-wal", "autre.db"), known),
        )
        assertEquals(listOf("token.deadbeef"), AccountFiles.orphanTokenKeys(listOf("token.v2", "token.0123abcd", "token.deadbeef"), known))
        assertEquals(listOf("deadbeef"), AccountFiles.orphanIds(listOf("1", "0123abcd", "deadbeef", "join"), known))
    }
}

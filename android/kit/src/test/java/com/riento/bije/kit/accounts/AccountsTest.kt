package com.riento.bije.kit.accounts

import com.riento.bije.kit.store.ConversationListItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.time.Instant

class AccountsTest {
    private val a = Account("a", "https://famille.example", "u1", 1)
    private val b = Account("b", "http://asso.example:8080", "u2", 2)

    @Test
    fun pushAndLinkFindTheirAccountByServer() {
        val accounts = listOf(a, b)
        assertEquals("a", Accounts.forServer(accounts, "https://Famille.example/")?.id)
        assertEquals("a", Accounts.forServer(accounts, "https://famille.example:443")?.id)
        assertEquals("b", Accounts.forServer(accounts, "http://asso.example:8080")?.id)
        assertNull(Accounts.forServer(accounts, "https://asso.example"))
        assertNull(Accounts.forServer(accounts, null))
    }

    /** Rule 4: a plain push by its `server`, else by its conversation, else the only account. */
    @Test
    fun aPlainPushFindsItsAccountByServerThenConversation() {
        val accounts = listOf(a, b)
        val knows: (Account, String) -> Boolean = { account, conversation -> account.id == "b" && conversation == "c-b" }
        assertEquals("b", Accounts.forPlainPush(accounts, "http://asso.example:8080/", null, knows)?.id)
        assertEquals("b", Accounts.forPlainPush(accounts, null, "c-b", knows)?.id)
        assertEquals("b", Accounts.forPlainPush(accounts, "https://autre.example", "c-b", knows)?.id)
        assertNull(Accounts.forPlainPush(accounts, null, "c-x", knows))
        assertNull(Accounts.forPlainPush(accounts, null, null, knows))
        assertEquals("a", Accounts.forPlainPush(listOf(a), null, "c-x", knows)?.id)
    }

    /** Rule 6 (`contract/cases/server_color.json`, `canonical`). */
    @Test
    fun canonicalAddress() {
        assertEquals("https://bije.example.fr", Accounts.canonical("https://Bije.Example.FR/chemin/"))
        assertEquals("http://localhost", Accounts.canonical("http://LocalHost:80"))
        assertEquals("https://h.example:8443", Accounts.canonical("https://h.example:8443"))
        assertNull(Accounts.canonical("bije.example.fr"))
    }

    @Test
    fun pickerPutsTheLastUsedFirst() {
        val c = Account("c", "https://c.example", "u3", 3, lastUsedAt = 50)
        val used = b.copy(lastUsedAt = 100)
        assertEquals(listOf("b", "a", "c"), Accounts.pickerOrder(listOf(a, used, c)).map { it.id })
        assertEquals(listOf("a", "b"), Accounts.pickerOrder(listOf(b, a)).map { it.id })
    }

    @Test
    fun implicitTargetIsTheFilterOrTheOnlyAccount() {
        assertEquals("b", Accounts.implicitTarget(listOf(a, b), "b")?.id)
        assertNull(Accounts.implicitTarget(listOf(a, b), null))
        assertEquals("a", Accounts.implicitTarget(listOf(a), null)?.id)
    }

    @Test
    fun notificationTitleIsPrefixedWithTwoAccounts() {
        assertEquals("Léa", Accounts.notificationTitle("Léa", "Asso", 1))
        assertEquals("Asso · Léa", Accounts.notificationTitle("Léa", "Asso", 2))
    }

    @Test
    fun hostOfTheAddress() {
        assertEquals("famille.example", a.host)
        assertEquals("asso.example:8080", b.host)
        assertEquals("famille.example", a.serverName)
        // An older server (no `/server/info`): its host without the port, its first label as the short name (rule 7).
        assertEquals("asso.example", b.serverName)
        assertEquals("asso", ServerBadges.shortName(b))
        assertEquals("famille.example", Account("x", "https://famille.example:443/", "u", 0).host)
        assertEquals("abcdefghijkl", ServerBadges.shortName(Account("y", "https://abcdefghijklmnop.example", "u", 0)))
    }

    private fun item(id: String, at: Long, unread: Long = 0, muted: Boolean = false, marked: Boolean = false) =
        ConversationListItem(id, false, id, null, unread, muted, null, Instant.ofEpochSecond(at), markedUnread = marked)

    @Test
    fun unifiedListMergesByActivity() {
        val merged = UnifiedList.merge(
            mapOf("b" to listOf(item("b1", 30), item("b2", 10)), "a" to listOf(item("a1", 20), item("a2", 10))),
            order = listOf("a", "b"),
        )
        assertEquals(listOf("b1", "a1", "a2", "b2"), merged.map { it.item.id })
        assertEquals(listOf("a1", "a2"), UnifiedList.filter(merged, "a").map { it.item.id })
        assertEquals(4, UnifiedList.filter(merged, null).size)
    }

    @Test
    fun filtersCountUnreadConversations() {
        val merged = UnifiedList.merge(
            mapOf(
                "a" to listOf(item("a1", 1, unread = 3), item("a2", 2, marked = true), item("a3", 3, unread = 9, muted = true)),
                "b" to listOf(item("b1", 4), item("b2", 5, unread = 1)),
            ),
            listOf("a", "b"),
        )
        val badges = ServerBadges.resolve(listOf(a, b))
        val filters = UnifiedList.filters(merged, listOf(a, b), badges)
        assertEquals(listOf(null, "a", "b"), filters.map { it.accountId })
        assertEquals(listOf(3, 2, 1), filters.map { it.unread })
        assertEquals(listOf("Tous", "famille", "asso"), filters.map { it.label })
        assertTrue(UnifiedList.filters(merged, listOf(a), badges).isEmpty())
        assertEquals(4L, UnifiedList.badgeCount(merged))
    }

    @Test
    fun aFilterOnAGoneAccountFallsBackToAll() {
        assertEquals("a", UnifiedList.validFilter("a", listOf(a, b)))
        assertNull(UnifiedList.validFilter("z", listOf(a, b)))
        assertNull(UnifiedList.validFilter("a", listOf(a)))
    }

    @Test
    fun registryPersistsRefusesDuplicatesAndKeepsTheLimit() {
        val storage = InMemoryAccountStorage()
        val registry = AccountRegistry(storage)
        registry.add(a)
        try {
            registry.add(a.copy(id = "x", serverUrl = "https://FAMILLE.example/"))
            fail()
        } catch (e: DuplicateAccountException) {
            assertEquals("a", e.account.id)
        }
        // One account per server (rule 1), even for another user.
        try {
            registry.add(a.copy(id = "z", userId = "other", serverUrl = "https://famille.example:443"))
            fail()
        } catch (e: DuplicateAccountException) {
            assertEquals("a", e.account.id)
        }
        registry.add(Account("y", "https://autre.example", "other", 2))
        registry.setFilter("y")
        val again = AccountRegistry(storage)
        assertEquals(listOf("a", "y"), again.accounts.value.map { it.id })
        assertEquals("y", again.filter.value)
        again.remove("y")
        assertNull(again.filter.value)
        repeat(7) { again.add(Account("n$it", "https://s$it.example", "u", 10L + it)) }
        try {
            again.add(Account("n9", "https://s9.example", "u", 99))
            fail()
        } catch (_: AccountLimitException) {
        }
        assertEquals(8, again.accounts.value.size)
        val id = again.newId()
        assertEquals(8, id.length)
        assertTrue(again.account(id) == null)
    }

    @Test
    fun migrationMakesTheSingleAccountNumberOneOnce() {
        val registry = AccountRegistry(InMemoryAccountStorage())
        val migrated = AccountMigration.run(registry, { "https://famille.example" }, { "u1" }, { true }, now = 5)
        assertEquals(AccountFiles.LEGACY_ID, migrated?.id)
        assertEquals("bije.sqlite", AccountFiles.databaseName(migrated!!.id))
        assertEquals("token.v2", AccountFiles.tokenKey(migrated.id))
        assertEquals("https://famille.example", registry.lastServerUrl)
        assertNull(AccountMigration.run(registry, { "https://famille.example" }, { "u1" }, { true }, now = 6))
        assertEquals(1, registry.accounts.value.size)
    }

    @Test
    fun migrationWithoutSessionOnlyKeepsTheAddress() {
        val registry = AccountRegistry(InMemoryAccountStorage())
        assertNull(AccountMigration.run(registry, { "https://famille.example" }, { "u1" }, { false }, now = 5))
        assertTrue(registry.accounts.value.isEmpty())
        assertEquals("https://famille.example", registry.lastServerUrl)
        assertTrue(registry.migrated)
        assertEquals("bije-abc.sqlite", AccountFiles.databaseName("abc"))
    }

    @Test
    fun migrationIsIdempotentAndWaitsForAReadableOldAccount() {
        val registry = AccountRegistry(InMemoryAccountStorage())
        // The old database cannot be read now: nothing is marked, tried again at the next launch.
        assertNull(AccountMigration.run(registry, { throw IllegalStateException("disk") }, { "u1" }, { true }, now = 5))
        assertTrue(!registry.migrated)
        assertNull(AccountMigration.run(registry, { "https://famille.example" }, { "u1" }, { throw IllegalStateException("prefs") }, now = 5))
        assertTrue(!registry.migrated)
        assertEquals(AccountFiles.LEGACY_ID, AccountMigration.run(registry, { "https://famille.example" }, { "u1" }, { true }, now = 6)?.id)
        assertTrue(registry.migrated)
        // Stopped after adding but before marking: the next launch adds nothing again.
        registry.migrated = false
        assertNull(AccountMigration.run(registry, { "https://famille.example" }, { "u1" }, { true }, now = 7))
        assertEquals(1, registry.accounts.value.size)
        assertTrue(registry.migrated)
    }

    @Test
    fun anUnreadableListIsNeverWrittenOver() {
        val storage = InMemoryAccountStorage()
        storage.write("accounts.v1", "{pas du json")
        val registry = AccountRegistry(storage)
        assertTrue(!registry.isReadable)
        assertTrue(registry.accounts.value.isEmpty())
        assertNull(AccountMigration.run(registry, { "https://famille.example" }, { "u1" }, { true }, now = 5))
        assertTrue(!registry.migrated)
        registry.add(a)
        assertEquals("{pas du json", storage.read("accounts.v1"))
    }
}

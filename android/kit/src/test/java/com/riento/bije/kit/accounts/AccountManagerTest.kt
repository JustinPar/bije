package com.riento.bije.kit.accounts

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.MeDto
import com.riento.bije.kit.model.ServerInfoDto
import com.riento.bije.kit.model.SessionResponse
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.session.InMemoryTokenStore
import com.riento.bije.kit.session.SessionDependencies
import com.riento.bije.kit.session.TokenStore
import com.riento.bije.kit.store.MetaKey
import com.riento.bije.kit.store.Store
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class AccountManagerTest {
    /** One fake server per address. */
    private val servers = mutableMapOf<String, FakeApiClient>()
    private val stores = mutableMapOf<String, Store>()
    private val tokens = mutableMapOf<String, InMemoryTokenStore>()
    private val forgotten = mutableListOf<String>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val storage = InMemoryAccountStorage()
    private var clock = 100L

    private fun api(url: String) = servers.getOrPut(url) { FakeApiClient() }

    private val environment = object : AccountEnvironment {
        override fun store(accountId: String) = stores.getOrPut(accountId) { Store.inMemory() }
        override fun tokens(accountId: String): TokenStore = tokens.getOrPut(accountId) { InMemoryTokenStore() }
        override fun dependencies(accountId: String) = SessionDependencies(
            makeApi = { url, _, _ -> api(url) },
            makeSocket = { _, _ -> FakeSocketClient() },
        )
        override fun forget(accountId: String) {
            forgotten += accountId
            stores.remove(accountId)
            tokens.remove(accountId)
        }
    }

    private fun manager(registry: AccountRegistry = AccountRegistry(storage)) = AccountManager(registry, environment, scope) { clock++ }

    private val managers = mutableListOf<AccountManager>()

    @After
    fun tearDown() {
        managers.forEach { m -> m.lives.value.values.forEach { it.stop() } }
        scope.cancel()
    }

    private fun session(token: String, user: String, name: String = "Moi") =
        Result.success(SessionResponse(token, Make.user(user, name), "dev-$token"))

    @Test
    fun twoAccountsRunTogetherAndALogoutEndsOnlyOne() = runBlocking<Unit> {
        api("https://famille.example").sessionResult = session("a".repeat(64), "u1", "Léa")
        api("https://asso.example").sessionResult = session("b".repeat(64), "u2", "Léa B.")
        api("https://famille.example").meResult = Result.success(MeDto("u1", "Léa"))
        val m = manager().also { managers += it }
        val first = m.register(null, "https://famille.example/invite/9f86d081884c7d65", "Léa", "12345678", null)
        val second = m.login("asso.example", "Léa B.", "12345678", null)
        assertEquals(listOf(first.id, second.id), m.lives.value.keys.toList())
        assertEquals("https://asso.example", m.registry.lastServerUrl)
        assertEquals("Léa", m.registry.account(first.id)?.myName)
        assertEquals("https://famille.example", m.live(first.id)?.serverUrl)

        m.logout(second.id)
        assertEquals(listOf(first.id), m.lives.value.keys.toList())
        assertEquals(listOf(first.id), m.accounts.value.map { it.id })
        assertTrue(second.id in forgotten)
    }

    @Test
    fun anInviteOfAKnownServerIsRefusedBeforeAnyRequest() = runBlocking<Unit> {
        api("https://famille.example").sessionResult = session("a".repeat(64), "u1")
        val m = manager().also { managers += it }
        val first = m.register(null, "https://famille.example/invite/9f86d081884c7d65", "Léa", "12345678", null)
        fun registers() = api("https://famille.example").calls.count { it == "register" }
        val calls = registers()
        try {
            m.register(null, "https://famille.example/invite/0123456789abcdef", "Léa", "12345678", null)
            fail()
        } catch (e: AlreadyAddedException) {
            assertEquals(first.id, e.account.id)
        }
        assertEquals(calls, registers())
    }

    /** One account per server (rule 1): a second sign-in there, even as another user, is refused before any request. */
    @Test
    fun aSecondSignInOnAKnownServerIsRefusedBeforeAnyRequest() = runBlocking<Unit> {
        api("https://famille.example").sessionResult = session("a".repeat(64), "u1")
        val m = manager().also { managers += it }
        val first = m.login("https://famille.example", "Léa", "12345678", null)
        fun logins() = api("https://famille.example").calls.count { it == "login" }
        val calls = logins()
        try {
            m.login("FAMILLE.example:443", "Paul", "12345678", null)
            fail()
        } catch (e: AlreadyAddedException) {
            assertEquals(first.id, e.account.id)
        }
        assertEquals(calls, logins())
        assertEquals(1, m.accounts.value.size)
        assertTrue(forgotten.isEmpty())
    }

    @Test
    fun aFailedSignInLeavesNothingBehind() = runBlocking<Unit> {
        api("https://famille.example").sessionResult = Result.failure(ApiError.Http(401, "invalid_credentials", "no"))
        val m = manager().also { managers += it }
        try {
            m.login("https://famille.example", "Léa", "mauvais", null)
            fail()
        } catch (_: ApiError) {
        }
        assertTrue(m.accounts.value.isEmpty())
        assertEquals(1, forgotten.size)
    }

    @Test
    fun restoreResumesEveryStoredAccountWithoutNetwork() = runBlocking<Unit> {
        val registry = AccountRegistry(storage)
        registry.add(Account(AccountFiles.LEGACY_ID, "https://famille.example", "u1", 1))
        registry.add(Account("b", "https://asso.example", "u2", 2))
        registry.add(Account("gone", "https://old.example", "u3", 3))
        for ((id, server, user) in listOf(Triple("1", "https://famille.example", "u1"), Triple("b", "https://asso.example", "u2"))) {
            environment.store(id).apply { setMeta(MetaKey.SERVER_URL, server); setMeta(MetaKey.ME_USER_ID, user) }
            environment.tokens(id).save("t-$id")
        }
        val m = manager(registry).also { managers += it }
        m.restore()
        assertEquals(listOf("1", "b"), m.lives.value.keys.toList())
        // No token left: the account cannot come back. Its files go with the next launch's sweep, never here (rule 2).
        assertEquals(listOf("1", "b"), m.accounts.value.map { it.id })
        assertTrue(forgotten.isEmpty())
    }

    /** A token that cannot be read now (a passing Keystore error) keeps the account, inactive, for the next launch. */
    @Test
    fun restoreAfterAPassingErrorKeepsTheAccount() = runBlocking<Unit> {
        val registry = AccountRegistry(storage)
        registry.add(Account("b", "https://asso.example", "u2", 2))
        environment.store("b").apply { setMeta(MetaKey.SERVER_URL, "https://asso.example"); setMeta(MetaKey.ME_USER_ID, "u2") }
        var readable = false
        tokens["b"] = object : InMemoryTokenStore("t-b") {
            override fun token() = if (readable) super.token() else null
            override fun hasStoredToken() = true
        }
        val m = manager(registry).also { managers += it }
        m.restore()
        assertTrue(m.lives.value.isEmpty())
        assertEquals(listOf("b"), m.accounts.value.map { it.id })
        assertTrue(forgotten.isEmpty())
        // The next launch reads it.
        readable = true
        m.restore()
        assertEquals(listOf("b"), m.lives.value.keys.toList())
    }

    /** A database that does not open keeps its account; one that lost its user is repaired from the list. */
    @Test
    fun restoreNeverDropsAnAccountForItsDatabase() = runBlocking<Unit> {
        val registry = AccountRegistry(storage)
        registry.add(Account("b", "https://asso.example", "u2", 2))
        registry.add(Account("c", "https://club.example", "u3", 3))
        environment.tokens("b").save("t-b")
        environment.tokens("c").save("t-c")
        val broken = object : AccountEnvironment by environment {
            override fun store(accountId: String): Store = if (accountId == "c") throw IllegalStateException("disk") else environment.store(accountId)
        }
        val m = AccountManager(registry, broken, scope) { clock++ }.also { managers += it }
        m.restore()
        // b had no meta (an interrupted write): put back from the list.
        assertEquals(listOf("b"), m.lives.value.keys.toList())
        assertEquals("u2", m.live("b")?.me)
        assertEquals(listOf("b", "c"), m.accounts.value.map { it.id })
        assertTrue(forgotten.isEmpty())
    }

    /** « Notifications de ce serveur » (rule 10): off deletes the push token on that server only; on posts it again. */
    @Test
    fun turningAServersNotificationsOffDeletesItsPushToken() = runBlocking<Unit> {
        api("https://famille.example").sessionResult = session("a".repeat(64), "u1")
        val m = manager().also { managers += it }
        val account = m.login("https://famille.example", "Léa", "12345678", null)
        m.setNotifications(account.id, false)
        assertTrue(api("https://famille.example").calls.contains("deletePushToken"))
        assertEquals(false, m.registry.account(account.id)!!.notifications)
        m.setNotifications(account.id, true)
        assertEquals(true, m.registry.account(account.id)!!.notifications)
    }

    @Test
    fun refreshReadsServerInfoAndAdminRight() = runBlocking<Unit> {
        val server = api("https://famille.example")
        server.sessionResult = session("a".repeat(64), "u1")
        server.serverInfoResult = Result.success(ServerInfoDto("Famille Martin", "Famille", "#db2777"))
        server.meResult = Result.success(MeDto("u1", "Léa", serverAdmin = true))
        val m = manager().also { managers += it }
        val account = m.login("https://famille.example", "Léa", "12345678", null)
        m.refresh(account.id)
        val after = m.registry.account(account.id)!!
        assertEquals("Famille Martin", after.serverName)
        assertTrue(after.serverAdmin)
        server.serverInfoResult = Result.failure(ApiError.Http(404, "not_found", ""))
        m.refresh(account.id)
        assertNull(m.registry.account(account.id)!!.server)
    }

    @Test
    fun markUsedPutsTheAccountFirstInThePicker() = runBlocking<Unit> {
        api("https://famille.example").sessionResult = session("a".repeat(64), "u1")
        api("https://asso.example").sessionResult = session("b".repeat(64), "u2")
        val m = manager().also { managers += it }
        m.login("https://famille.example", "Léa", "12345678", null)
        val second = m.login("https://asso.example", "Léa", "12345678", null)
        m.markUsed(second.id)
        assertEquals(second.id, Accounts.pickerOrder(m.accounts.value).first().id)
    }

    @Test
    fun theAdministratorChangesTheServerForEveryMember() = runBlocking<Unit> {
        val server = api("https://famille.example")
        server.sessionResult = session("a".repeat(64), "u1")
        server.uploadHandler = { _, _ -> com.riento.bije.kit.model.UploadResponse("logo-1", 512, 512, 1000) }
        server.serverInfoResult = Result.success(ServerInfoDto("Famille", "Fam", "#0f9f6e", "https://famille.example/server/icon?v=1"))
        val m = manager().also { managers += it }
        val account = m.login("https://famille.example", "Léa", "12345678", null)
        m.updateServerInfo(account.id, "Famille", "Fam", null)
        assertEquals("null", server.serverInfoBodies.last()["color"].toString())
        assertEquals("\"Fam\"", server.serverInfoBodies.last()["short_name"].toString())
        m.setServerLogo(account.id, byteArrayOf(1, 2, 3))
        assertTrue(server.calls.contains("setServerIcon:logo-1"))
        assertEquals("https://famille.example/server/icon?v=1", m.registry.account(account.id)!!.server?.iconUrl)
        m.setLocalAppearance(account.id) { it.copy(shortName = "Nous") }
        assertEquals("Nous", ServerBadges.shortName(m.registry.account(account.id)!!))
        m.setNotifications(account.id, false)
        assertEquals(false, m.registry.account(account.id)!!.notifications)
    }
}

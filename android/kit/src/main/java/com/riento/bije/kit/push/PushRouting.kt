package com.riento.bije.kit.push

import com.riento.bije.kit.accounts.Account
import com.riento.bije.kit.accounts.Accounts

/** What to do with a push (multi-server, rules 3 and 4). */
sealed interface PushRoute {
    /** Nothing is shown: an unknown key, or a sealed content that names another server. [reason] is logged. */
    data class Drop(val reason: String) : PushRoute

    /**
     * A known key whose box did not open: « Nouveau message sur Bije » when [show] (a message, this server's
     * notifications on); its account is synced either way.
     */
    data class Fallback(val account: Account, val show: Boolean) : PushRoute

    /**
     * The push's [fields], for [account] (null: none found, rule 4: shown anyway, a tap opens the app). [show]: this
     * server's notifications are on.
     */
    data class Deliver(val account: Account?, val fields: Map<String, String>, val show: Boolean) : PushRoute
}

object PushRouting {
    /**
     * A sealed push's account comes from its `key_id` alone, and its content must name that account's server; a plain
     * one is found by `server`, else by `conversation_id` ([knows]: the account's store has that conversation), else
     * the only account.
     */
    fun route(incoming: IncomingPush, accounts: List<Account>, knows: (Account, String) -> Boolean): PushRoute = when (incoming) {
        is IncomingPush.Sealed -> {
            val account = incoming.accountId?.let { id -> accounts.firstOrNull { it.id == id } }
            val fields = incoming.fields
            when {
                incoming.accountId == null -> PushRoute.Drop("unknown key ${incoming.keyId}")
                account == null -> PushRoute.Drop("key of no account (${incoming.accountId})")
                fields == null -> PushRoute.Fallback(account, show = incoming.kind == "message" && account.notifications)
                Accounts.canonical(fields["server"].orEmpty()).let { it == null || it != Accounts.canonical(account.serverUrl) } ->
                    PushRoute.Drop("sealed for ${account.id} but names ${fields["server"]}")
                else -> PushRoute.Deliver(account, fields, account.notifications)
            }
        }
        is IncomingPush.Plain -> {
            val fields = incoming.fields
            val account = Accounts.forPlainPush(accounts, fields["server"], fields["conversation_id"], knows)
            PushRoute.Deliver(account, fields, account?.notifications ?: true)
        }
    }
}

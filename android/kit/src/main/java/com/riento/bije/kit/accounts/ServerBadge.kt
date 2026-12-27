package com.riento.bije.kit.accounts

/**
 * A server's badge (« La pastille d'un serveur »): my image, else the server's logo, else the first letter of its
 * short name on its colour (mine, else the server's, else a stable one drawn from its address in the palette). Two of
 * my servers never share a colour: the one added later takes the next free colour while I chose none myself.
 */
data class ServerBadge(
    val accountId: String,
    /** The full name (« Asso du quartier »). */
    val name: String,
    /** The filters' and notifications' name (« Asso »). */
    val shortName: String,
    val letter: String,
    /** `#rrggbb`, one of [ServerPalette.COLORS] unless I typed my own. */
    val color: String,
    /** My own image on this device; drawn first. */
    val imagePath: String? = null,
    /** The server's logo, drawn when I have no image. */
    val logoUrl: String? = null,
)

/** The 8 colours of the badges, readable in light and dark: the same on the server and in the apps. */
object ServerPalette {
    val COLORS = listOf("#2450ff", "#0f9f6e", "#e8710a", "#7c3aed", "#db2777", "#0891b2", "#ca8a04", "#475569")

    /** The colour drawn from the address: FNV-1a (32 bits) of the canonical address, modulo 8. Stable everywhere. */
    fun derived(serverUrl: String): String {
        var hash = 0x811c9dc5.toInt()
        for (byte in serverUrl.trim().trimEnd('/').lowercase().toByteArray(Charsets.UTF_8)) {
            hash = hash xor (byte.toInt() and 0xff)
            hash *= 0x01000193
        }
        return COLORS[Integer.remainderUnsigned(hash, COLORS.size)]
    }

    /** A colour of the palette, in its lowercase form; null for anything else. */
    fun normalized(color: String?): String? = color?.trim()?.lowercase()?.takeIf { it in COLORS }
}

object ServerBadges {
    /** The short name: mine, else the server's, else the first word of its host (12 characters at most). */
    fun shortName(account: Account): String =
        account.local.shortName?.takeIf { it.isNotBlank() }
            ?: account.server?.shortName?.takeIf { it.isNotBlank() }
            ?: account.host.substringBefore('.').substringBefore(':').take(12).ifBlank { account.host }

    fun letter(shortName: String): String {
        val first = shortName.trim().codePoints().findFirst()
        return if (first.isPresent) String(Character.toChars(first.asInt)).uppercase() else "?"
    }

    /** The colour before the anti-duplicate rule: mine, else the server's, else the one drawn from the address. */
    fun baseColor(account: Account): String =
        account.local.color?.trim()?.lowercase()?.takeIf { it.isNotEmpty() }
            ?: ServerPalette.normalized(account.server?.color)
            ?: ServerPalette.derived(account.serverUrl)

    /**
     * Every account's badge, by id. Accounts are taken in their order of addition: an account whose colour is
     * already taken by an earlier one (same colour, so also same letter and colour) gets the next free colour of the
     * palette after its own, unless I chose its colour myself. With the 8 colours taken, it keeps its own.
     */
    fun resolve(accounts: List<Account>): Map<String, ServerBadge> {
        val taken = mutableSetOf<String>()
        val result = LinkedHashMap<String, ServerBadge>()
        for (account in accounts.sortedWith(compareBy({ it.addedAt }, { it.id }))) {
            val base = baseColor(account)
            val color = if (account.local.color != null || base !in taken) base else nextFree(base, taken) ?: base
            taken += color
            val short = shortName(account)
            result[account.id] = ServerBadge(
                accountId = account.id, name = account.serverName, shortName = short, letter = letter(short), color = color,
                imagePath = account.local.imagePath, logoUrl = account.server?.iconUrl,
            )
        }
        return result
    }

    private fun nextFree(color: String, taken: Set<String>): String? {
        val start = ServerPalette.COLORS.indexOf(color).coerceAtLeast(0)
        return (1..ServerPalette.COLORS.size).map { ServerPalette.COLORS[(start + it) % ServerPalette.COLORS.size] }.firstOrNull { it !in taken }
    }
}

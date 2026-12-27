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
    /** `#rrggbb`, one of [ServerPalette.COLORS]. */
    val color: String,
    /** My own image on this device; drawn first. */
    val imagePath: String? = null,
    /** The server's logo, drawn when I have no image. */
    val logoUrl: String? = null,
)

/** The 8 colours of the badges, readable in light and dark: the same on the server and in the apps. */
object ServerPalette {
    val COLORS = listOf("#2450ff", "#0f9f6e", "#e8710a", "#7c3aed", "#db2777", "#0891b2", "#ca8a04", "#475569")

    /** What screen readers say for each colour (rule 9), in the palette's order. */
    val NAMES = listOf("Bleu", "Vert", "Orange", "Violet", "Rose", "Turquoise", "Moutarde", "Ardoise")

    /** « Bleu »… for a palette colour; null for anything else. */
    fun name(color: String?): String? = normalized(color)?.let { NAMES[COLORS.indexOf(it)] }

    /**
     * The colour drawn from the address: FNV-1a (32 bits) of the canonical address ([Accounts.canonical]), modulo 8.
     * Stable everywhere (`contract/cases/server_color.json`). Text that is no address is hashed as it is.
     */
    fun derived(serverUrl: String): String = COLORS[Integer.remainderUnsigned(fnv1a(Accounts.canonical(serverUrl) ?: serverUrl), COLORS.size)]

    internal fun fnv1a(text: String): Int {
        var hash = 0x811c9dc5.toInt()
        for (byte in text.toByteArray(Charsets.UTF_8)) {
            hash = hash xor (byte.toInt() and 0xff)
            hash *= 0x01000193
        }
        return hash
    }

    /** A colour of the palette, in its lowercase form; null for anything else. */
    fun normalized(color: String?): String? = color?.trim()?.lowercase()?.takeIf { it in COLORS }
}

object ServerBadges {
    /** The short name: mine, else the server's, else the first label of its host (12 characters at most, rule 7). */
    fun shortName(account: Account): String =
        account.local.shortName?.takeIf { it.isNotBlank() }
            ?: account.server?.shortName?.takeIf { it.isNotBlank() }
            ?: Accounts.hostName(account.serverUrl).substringBefore('.').take(12).ifBlank { account.host }

    fun letter(shortName: String): String {
        val first = shortName.trim().codePoints().findFirst()
        return if (first.isPresent) String(Character.toChars(first.asInt)).uppercase() else "?"
    }

    /** The colour before the anti-duplicate rule: mine (a palette colour), else the server's, else the one drawn from the address. */
    fun baseColor(account: Account): String =
        ServerPalette.normalized(account.local.color)
            ?: ServerPalette.normalized(account.server?.color)
            ?: ServerPalette.derived(account.serverUrl)

    /**
     * Every account's badge, by id (rule 8, `contract/cases/server_badges.json`). The colours I chose are reserved
     * first; then, in the order of addition, each account takes its server's colour (else the derived one), or, when
     * it is already taken, the next free one in the palette's order, going round. With the 8 taken, it keeps its own.
     */
    fun resolve(accounts: List<Account>): Map<String, ServerBadge> {
        val ordered = accounts.sortedWith(compareBy({ it.addedAt }, { it.id }))
        val taken = ordered.mapNotNull { ServerPalette.normalized(it.local.color) }.toMutableSet()
        val result = LinkedHashMap<String, ServerBadge>()
        for (account in ordered) {
            val mine = ServerPalette.normalized(account.local.color)
            val color = mine ?: run {
                val base = baseColor(account)
                (if (base !in taken) base else nextFree(base, taken) ?: base).also { taken += it }
            }
            val short = shortName(account)
            result[account.id] = ServerBadge(
                accountId = account.id, name = account.serverName, shortName = short, letter = letter(short), color = color,
                imagePath = account.local.imagePath, logoUrl = account.server?.iconUrl,
            )
        }
        // In the accounts' own order.
        return accounts.associate { it.id to result.getValue(it.id) }.let(::LinkedHashMap)
    }

    private fun nextFree(color: String, taken: Set<String>): String? {
        val start = ServerPalette.COLORS.indexOf(color).coerceAtLeast(0)
        return (1..ServerPalette.COLORS.size).map { ServerPalette.COLORS[(start + it) % ServerPalette.COLORS.size] }.firstOrNull { it !in taken }
    }
}

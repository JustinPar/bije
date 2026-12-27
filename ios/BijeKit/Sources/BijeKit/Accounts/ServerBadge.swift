import Foundation

/// The 8 colours a server may take, the same on the server and every app, readable in light and dark.
public enum ServerPalette {
    public static let colors = ["#2450ff", "#0f9f6e", "#e8710a", "#7c3aed", "#db2777", "#0891b2", "#ca8a04", "#475569"]
    /// What screen readers say of each colour, in the same order (multi-server rule 9).
    public static let names = ["Bleu", "Vert", "Orange", "Violet", "Rose", "Turquoise", "Moutarde", "Ardoise"]
    /// « Mon serveur » without a colour: the derived one applies.
    public static let noneName = "Aucune"

    /// A palette colour's name, nil for anything else.
    public static func name(of color: String?) -> String? {
        guard let color = normalized(color), let index = colors.firstIndex(of: color) else { return nil }
        return names[index]
    }

    /// FNV-1a 32 bits of the UTF-8 bytes of the canonical address (`ServerKey.canonical`), modulo 8
    /// (`contract/cases/server_color.json`, the same on the web and Android).
    public static func fnv1a(_ text: String) -> UInt32 {
        var hash: UInt32 = 0x811c_9dc5
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x0100_0193
        }
        return hash
    }

    public static func derivedIndex(canonical: String) -> Int {
        Int(fnv1a(canonical) % UInt32(colors.count))
    }

    /// The colour of a server that has none, from its canonical address.
    public static func derivedColor(canonical: String) -> String {
        colors[derivedIndex(canonical: canonical)]
    }

    /// A palette colour in its canonical (lowercase) spelling, nil for anything else.
    public static func normalized(_ color: String?) -> String? {
        guard let color = color?.lowercased(), colors.contains(color) else { return nil }
        return color
    }
}

/// A server's little round mark, on conversations, filters, Bijoux, accounts and notifications.
public struct ServerBadge: Equatable, Sendable {
    public enum Picture: Equatable, Sendable {
        /// A photo I chose on this device (`AccountsStore.imageURL(for:)`).
        case custom
        /// The server's logo (`GET /server/icon`, public).
        case logo(URL)
        /// The letter on the colour.
        case letter
    }

    public var accountId: String
    public var picture: Picture
    /// The short name's first letter, uppercased.
    public var letter: String
    /// `#rrggbb`, one of the palette.
    public var color: String
    public var shortName: String
    public var serverName: String
}

public enum ServerBadges {
    /// Every account's badge. Order: my image, else the server's logo, else the letter on the colour (mine, else the
    /// server's, else the colour derived from the address). No duplicates: an account whose colour (not chosen by
    /// me) is already taken by an account added before it takes the next free colour of the palette.
    public static func resolve(_ accounts: [Account]) -> [String: ServerBadge] {
        var used: Set<String> = []
        var badges: [String: ServerBadge] = [:]
        let byAge = accounts.enumerated().sorted { lhs, rhs in
            lhs.element.addedAt != rhs.element.addedAt ? lhs.element.addedAt < rhs.element.addedAt : lhs.offset < rhs.offset
        }.map(\.element)
        // Colours I chose are mine whatever their age: nobody else takes them.
        for account in byAge { if let mine = ServerPalette.normalized(account.custom.color) { used.insert(mine) } }
        for account in byAge {
            let color: String
            if let mine = ServerPalette.normalized(account.custom.color) {
                color = mine
            } else {
                let base = ServerPalette.normalized(account.server?.color)
                    ?? ServerPalette.derivedColor(canonical: ServerKey.canonical(account.serverURL))
                color = used.contains(base) ? nextFree(after: base, used: used) ?? base : base
                used.insert(color)
            }
            let picture: ServerBadge.Picture
            if account.custom.hasImage {
                picture = .custom
            } else if let icon = account.server?.iconUrl, let url = URL(string: icon) {
                picture = .logo(url)
            } else {
                picture = .letter
            }
            let shortName = account.shortName
            badges[account.id] = ServerBadge(accountId: account.id, picture: picture,
                                             letter: shortName.first.map { String($0).uppercased() } ?? "?",
                                             color: color, shortName: shortName, serverName: account.serverName)
        }
        return badges
    }

    /// The first palette colour after `base` (wrapping around) that nobody uses; nil when all 8 are taken.
    static func nextFree(after base: String, used: Set<String>) -> String? {
        let colors = ServerPalette.colors
        let start = colors.firstIndex(of: base) ?? 0
        for step in 1..<colors.count {
            let candidate = colors[(start + step) % colors.count]
            if !used.contains(candidate) { return candidate }
        }
        return nil
    }
}

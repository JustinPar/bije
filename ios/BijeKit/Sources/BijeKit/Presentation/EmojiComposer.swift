import Foundation

/// One row of the « : » list: the emoji (as in `emoji.json`) and the code it shows, `:code:`.
public struct EmojiSuggestion: Equatable, Hashable, Sendable {
    public let emoji: String
    public let code: String

    public init(emoji: String, code: String) {
        self.emoji = emoji
        self.code = code
    }
}

/// The « :nom » emoji list of the composer (#160), like Slack. The caret is assumed at the end of the
/// text, as for `MentionComposer`. Rules: docs/superpowers/specs/2026-10-15-composer-autocomplete-design.md
/// (« Émojis »), shared cases in `contract/cases/emoji.json`.
public enum EmojiComposer {
    public static let maxSuggestions = 8
    static let maxQueryLength = 30

    /// What follows a `:` at the end of the text, nil when no emoji is being typed: the `:` starts the
    /// text or follows a blank, then 1 to 30 characters, a letter or digit first, then letters, digits,
    /// `_`, `+` or `-`.
    public static func query(in text: String) -> String? {
        var start = text.endIndex
        while start > text.startIndex, isQueryChar(text[text.index(before: start)]) {
            start = text.index(before: start)
        }
        guard start < text.endIndex, start > text.startIndex else { return nil }
        let colon = text.index(before: start)
        guard text[colon] == ":" else { return nil }
        if colon > text.startIndex, !text[text.index(before: colon)].isWhitespace { return nil }
        let query = text[start...]
        guard let first = query.first, first.isLetter || first.isNumber,
              query.count <= maxQueryLength else { return nil }
        return String(query)
    }

    private static func isQueryChar(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "+" || character == "-"
    }

    /// The emojis matching `query`, best first, at most `maxSuggestions`. `usage`: how many times each
    /// emoji was chosen in this menu (keys with or without U+FE0F).
    public static func suggestions(for query: String, usage: [String: Int] = [:]) -> [EmojiSuggestion] {
        let wanted = fold(query)
        guard !wanted.isEmpty else { return [] }
        let counts = Dictionary(usage.map { (key($0.key), $0.value) }, uniquingKeysWith: +)
        let quick = Set(QuickReactions.builtIn.map(key))
        struct Hit { let index: Int; let score: Int; let code: String; let uses: Int; let quick: Bool; let nameLength: Int }
        var hits: [Hit] = []
        for (index, entry) in catalog.enumerated() {
            guard let (score, code) = entry.match(wanted) else { continue }
            hits.append(Hit(index: index, score: score, code: code, uses: counts[entry.key] ?? 0,
                            quick: quick.contains(entry.key), nameLength: entry.name.count))
        }
        hits.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            if lhs.uses != rhs.uses { return lhs.uses > rhs.uses }
            if lhs.quick != rhs.quick { return lhs.quick }
            if lhs.score == 3, lhs.nameLength != rhs.nameLength { return lhs.nameLength < rhs.nameLength }
            return lhs.index < rhs.index
        }
        return hits.prefix(maxSuggestions).map { EmojiSuggestion(emoji: catalog[$0.index].emoji, code: $0.code) }
    }

    /// Replaces the `:query` being typed with the emoji and a space.
    public static func complete(_ text: String, with emoji: String) -> String {
        guard let query = query(in: text) else { return text }
        return String(text.dropLast(query.count + 1)) + emoji + " "
    }

    /// How emojis compare (usage counts, quick reactions): their scalars without U+FE0F. Kept as a
    /// String of scalars so that Character comparison never gets a say.
    public static func key(_ emoji: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: emoji.unicodeScalars.filter { $0.value != 0xFE0F })
        return String(scalars)
    }

    /// Lower case, no accents (decomposed, marks removed), `œ` → `oe`, `æ` → `ae`.
    public static func fold(_ text: String) -> String {
        let lowered = text.lowercased().replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "æ", with: "ae")
        var scalars = String.UnicodeScalarView()
        for scalar in lowered.decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: continue
            default: scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    // MARK: Data

    struct Entry {
        let emoji: String
        let key: String
        /// The Slack codes as written in the file, and folded.
        let rawCodes: [String]
        let codes: [String]
        let codeWords: [[String]]
        let name: String
        let keywords: [String]
        let words: [String]

        init(_ raw: Raw) {
            emoji = raw.e
            key = EmojiComposer.key(raw.e)
            rawCodes = raw.n
            codes = raw.n.map(EmojiComposer.fold)
            codeWords = codes.map { $0.split(whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init) }
            let folded = raw.k.map(EmojiComposer.fold)
            name = folded.first ?? ""
            keywords = folded
            words = folded.flatMap { $0.split(whereSeparator: { " -'’".contains($0) }).map(String.init) }
        }

        /// The best score (0 to 5) and the code to show, nil when nothing matches.
        func match(_ query: String) -> (Int, String)? {
            var best: (Int, String)?
            for (index, code) in codes.enumerated() {
                let score = code == query ? 0 : code.hasPrefix(query) ? 1
                    : codeWords[index].contains { $0.hasPrefix(query) } ? 2 : nil
                if let score, score < (best?.0 ?? .max) { best = (score, rawCodes[index]) }
            }
            if let best { return best }
            let first = rawCodes.first ?? ""
            if name.hasPrefix(query) { return (3, first) }
            if keywords.contains(query) { return (4, first) }
            if words.contains(where: { $0.hasPrefix(query) }) { return (5, first) }
            return nil
        }
    }

    struct Raw: Decodable {
        let e: String
        let n: [String]
        let k: [String]
    }

    /// `emoji.json`, read once, the first time the list is needed.
    static let catalog: [Entry] = {
        guard let url = Bundle.module.url(forResource: "emoji", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([Raw].self, from: data) else { return [] }
        return raw.map(Entry.init)
    }()
}

/// How many times I chose each emoji in the « : » list, on this device (`UserDefaults`), keyed by the
/// emoji without U+FE0F. Never sent to the server.
public struct EmojiUsage: Sendable {
    public static let defaultsKey = "emojiMenuUsage"
    private let defaultsName: String?

    /// `suiteName` nil: the standard defaults; tests pass their own suite.
    public init(suiteName: String? = nil) {
        defaultsName = suiteName
    }

    private var defaults: UserDefaults { defaultsName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    public var counts: [String: Int] {
        defaults.dictionary(forKey: Self.defaultsKey) as? [String: Int] ?? [:]
    }

    public func record(_ emoji: String) {
        var counts = counts
        counts[EmojiComposer.key(emoji), default: 0] += 1
        defaults.set(counts, forKey: Self.defaultsKey)
    }
}

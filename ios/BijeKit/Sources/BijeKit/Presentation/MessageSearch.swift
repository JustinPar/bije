import Foundation

/// Message search (#31, spec docs/superpowers/specs/2026-11-05-message-search-design.md). The server finds the messages
/// (`GET /search/messages`); the app folds texts the same way to show what it found: the line of a result (its excerpt,
/// the words found in bold), the paging of the results, and the move from one result to the next in a conversation.
/// Shared cases: `contract/cases/message_search.json`. Foundation only.
public enum MessageSearch {
    /// Below this many characters, once trimmed, nothing is asked.
    public static let minLength = 2
    /// The server's limit, counted as it counts (Unicode scalars, like `GifQuery`).
    public static let maxLength = 100
    /// Words of a query beyond these are ignored (server rule).
    public static let maxTerms = 10
    /// Results asked per page.
    public static let pageSize = 30
    /// The pause in the typing before a search goes.
    public static let debounce: Duration = .milliseconds(300)
    /// A jump to a message the app does not have loads the history before it, this many at a time…
    public static let historyPageSize = 100
    /// … at most this many times (3 000 messages).
    public static let historyMaxPages = 30
    /// A first word found past this character cuts the start of the excerpt…
    static let cutAfter = 30
    /// … that many characters before it, at a word.
    static let cutContext = 20

    // MARK: Texts

    public static let sectionTitle = "Messages"
    public static let searching = "Recherche dans les messages…"
    /// The list's section with nothing found.
    public static let noMessage = "Aucun message"
    /// The conversation's results with nothing found.
    public static let noMessageInConversation = "Aucun message trouvé"
    public static let failed = "Impossible de chercher dans les messages."
    public static let rateLimited = "Trop de recherches, réessaie dans un instant."
    /// In a conversation, a server older than the search (the list's section is hidden instead).
    public static let unavailable = "La recherche n'est pas disponible sur ce serveur."
    public static let retry = "Réessayer"
    /// An author the app does not know, as Android and the web name them.
    public static let someone = "Quelqu'un"
    /// The magnifier of a conversation (accessibility) and the field it opens.
    public static let fieldPrompt = "Rechercher dans la conversation"
    public static let close = "Fermer"
    /// ↑: the next result of the list, older.
    public static let older = "Plus ancien"
    /// ↓: the previous one, more recent.
    public static let newer = "Plus récent"
    /// Back to the list of results.
    public static let resultsButton = "Résultats"
    /// While the history is loaded up to a message.
    public static let loadingMessage = "Chargement du message…"
    public static let tooOld = "Ce message est trop ancien pour être affiché."
    /// My own messages.
    public static let me = "Toi"

    // MARK: Query

    /// The text sent as `q`: trimmed, at most `maxLength` scalars; nil below `minLength` (nothing is asked).
    public static func query(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.unicodeScalars.count >= minLength else { return nil }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: trimmed.unicodeScalars.prefix(maxLength))
        return String(scalars)
    }

    /// The words of a query: split on whitespace, repeats dropped (before folding), the first `maxTerms` kept.
    public static func terms(_ query: String) -> [String] {
        var terms: [String] = []
        for word in query.split(whereSeparator: \.isWhitespace) {
            if terms.count == maxTerms { break }
            let word = String(word)
            if !terms.contains(word) { terms.append(word) }
        }
        return terms
    }

    // MARK: Folding

    /// Case, accents, typographic apostrophes and « œ æ ß » ignored, each character folded on its own (`bije_fold` on
    /// the server): lowercase, decomposed (NFD), marks U+0300 to U+036F removed, ’ ‘ ʼ made ', then œ → oe, æ → ae,
    /// ß → ss.
    public static func fold(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: foldedScalars(text))
        return String(scalars)
    }

    /// Every folded term is in the folded text (an empty folded term is in any text).
    public static func matches(_ text: String, query: String) -> Bool {
        let folded = foldedScalars(text)
        return terms(query).allSatisfy { includes(folded, foldedScalars($0)) }
    }

    /// The words found in `text`, in order: scanning the folded text from the left, at each position the longest word
    /// found there, then on after it (no overlap). Each covers whole characters of `text`: « œ » for « oe », « sœ » for
    /// « so », a decomposed accent with its letter.
    public static func highlights(in text: String, query: String) -> [Range<String.Index>] {
        let words = foldedTerms(query)
        guard !words.isEmpty else { return [] }
        // The start of each character, then the end.
        let bounds = Array(text.indices) + [text.endIndex]
        var folded: [Unicode.Scalar] = []
        // For each folded scalar, the offset of the character it comes from.
        var origin: [Int] = []
        for (offset, character) in text.enumerated() {
            let scalars = fold(character)
            folded += scalars
            origin += Array(repeating: offset, count: scalars.count)
        }
        var ranges: [Range<String.Index>] = []
        var position = 0
        while position < folded.count {
            let found = words.filter { hasPrefix(folded, $0, at: position) }
            guard let longest = found.max(by: { $0.count < $1.count }) else {
                position += 1
                continue
            }
            let end = origin[position + longest.count - 1] + 1
            ranges.append(bounds[origin[position]]..<bounds[end])
            position += longest.count
            // The rest of a character already covered (the « e » of « œ » after « so »).
            while position < folded.count, origin[position] < end { position += 1 }
        }
        return ranges
    }

    static func fold(_ character: Character) -> [Unicode.Scalar] {
        let scalars = character.unicodeScalars
        // Most characters: one ASCII scalar, only its case to fold.
        if scalars.count == 1, let scalar = scalars.first, scalar.isASCII {
            let value = UInt8(scalar.value)
            return [Unicode.Scalar((65...90).contains(value) ? value + 32 : value)]
        }
        var folded: [Unicode.Scalar] = []
        for scalar in String(character).lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.value {
            case 0x300...0x36F: continue
            case 0x2018, 0x2019, 0x2BC: folded.append("'")
            case 0x153: folded += ["o", "e"]
            case 0xE6: folded += ["a", "e"]
            case 0xDF: folded += ["s", "s"]
            default: folded.append(scalar)
            }
        }
        return folded
    }

    static func foldedScalars(_ text: String) -> [Unicode.Scalar] {
        text.flatMap { fold($0) }
    }

    /// The query's words, folded, without the ones that fold to nothing.
    private static func foldedTerms(_ query: String) -> [[Unicode.Scalar]] {
        terms(query).map(foldedScalars).filter { !$0.isEmpty }
    }

    private static func includes(_ text: [Unicode.Scalar], _ word: [Unicode.Scalar]) -> Bool {
        guard !word.isEmpty else { return true }
        guard word.count <= text.count else { return false }
        return (0...(text.count - word.count)).contains { hasPrefix(text, word, at: $0) }
    }

    private static func hasPrefix(_ text: [Unicode.Scalar], _ word: [Unicode.Scalar], at start: Int) -> Bool {
        guard start + word.count <= text.count else { return false }
        for (offset, scalar) in word.enumerated() where text[start + offset] != scalar { return false }
        return true
    }

    // MARK: A result's line

    /// The text a result shows, and the words found in it.
    public struct Excerpt: Equatable, Sendable {
        public var text: String
        /// In `text`, in order, never overlapping.
        public var highlights: [Range<String.Index>]

        public init(text: String, highlights: [Range<String.Index>]) {
            self.text = text
            self.highlights = highlights
        }

        /// The highlighted parts as written.
        public var highlightedParts: [String] { highlights.map { String(text[$0]) } }
    }

    /// The source is the first of `body`, `transcript`, `fileName` that is not empty and holds a word of the query
    /// (folded), else the first that is not empty. Whitespace runs become one space, the ends trimmed. A first word
    /// found after the 30th character cuts the start: at the word holding the 20th character before it, after « … »
    /// (no cut without a space there). The display cuts the end (two lines).
    public static func excerpt(query: String, body: String, transcript: String? = nil, fileName: String? = nil) -> Excerpt {
        let candidates = [body, transcript ?? "", fileName ?? ""].filter { !$0.isEmpty }
        let words = foldedTerms(query)
        let source = candidates.first { candidate in
            let folded = foldedScalars(candidate)
            return words.contains { includes(folded, $0) }
        } ?? candidates.first ?? ""
        var text = collapsingWhitespace(source)
        if let first = highlights(in: text, query: query).first {
            let start = text.distance(from: text.startIndex, to: first.lowerBound)
            if start > cutAfter {
                let characters = Array(text)
                // After the last space at or before `cutContext` characters before the word.
                if let space = characters[...(start - cutContext)].lastIndex(of: " ") {
                    text = "…" + String(characters[(space + 1)...])
                }
            }
        }
        return Excerpt(text: text, highlights: highlights(in: text, query: query))
    }

    /// A message's excerpt: its text (or caption, or a poll's or Bijou card's text), its transcript, its file's name.
    public static func excerpt(of message: MessageDTO, query: String) -> Excerpt {
        excerpt(query: query, body: message.body, transcript: message.voice?.transcript, fileName: message.file?.name)
    }

    static func collapsingWhitespace(_ text: String) -> String {
        var result = ""
        var space = false
        for character in text {
            if character.isWhitespace {
                space = !result.isEmpty
                continue
            }
            if space { result.append(" ") }
            space = false
            result.append(character)
        }
        return result
    }

    /// Before the excerpt, as in the conversation list's preview: 🎤 a voice message, 📎 a file, 📷 a photo or a GIF,
    /// 🎬 a video, 📊 a poll, 💎 a Bijou card.
    public static func pictogram(kind: String) -> String? {
        switch kind {
        case "voice": "🎤"
        case "file": "📎"
        case "image": "📷"
        case "video": "🎬"
        case "poll": "📊"
        case "bijou": "💎"
        default: nil
        }
    }

    /// Who the line of a result in the conversation list names, like the list's preview: « Toi » for mine, the author
    /// in a group (`name`, as the conversation shows it; « Quelqu'un » when the app does not know them), nobody in a
    /// direct conversation.
    public static func lineAuthor(isMine: Bool, isGroup: Bool, name: String?) -> String? {
        if isMine { return me }
        return isGroup ? (name ?? someone) : nil
    }

    /// What comes before the excerpt: « Léa : », then the pictogram (« Toi : 📎 »), left out when the excerpt already
    /// starts with it (a poll's text, « 📊 Sondage : … », a Bijou card's, « 💎 … »).
    public static func linePrefix(author: String?, kind: String, excerpt: String) -> String {
        var prefix = author.map { "\($0) : " } ?? ""
        if let pictogram = pictogram(kind: kind), !excerpt.hasPrefix(pictogram) { prefix += pictogram + " " }
        return prefix
    }

    /// A result's (or an AI source's) line: what comes before the excerpt, and the excerpt.
    public struct Line: Equatable, Sendable {
        public var prefix: String
        public var excerpt: Excerpt

        public init(prefix: String, excerpt: Excerpt) {
            self.prefix = prefix
            self.excerpt = excerpt
        }
    }

    /// `linePrefix` and the excerpt. A message with no text to show (a photo without caption, a voice message not
    /// transcribed yet; often a message an AI answer cites) shows `preview`, the conversation list's preview of it
    /// (« 📷 Photo », « 🎤 Message vocal (0:42) »), after the author alone: it carries its own pictogram.
    public static func line(of message: MessageDTO, query: String, author: String?, preview: () -> String) -> Line {
        let excerpt = excerpt(of: message, query: query)
        guard excerpt.text.isEmpty else {
            return Line(prefix: linePrefix(author: author, kind: message.kind, excerpt: excerpt.text), excerpt: excerpt)
        }
        return Line(prefix: author.map { "\($0) : " } ?? "", excerpt: Excerpt(text: preview(), highlights: []))
    }

    /// The bar of a conversation's results: « 3 sur 12 », « 3 sur 12+ » while pages remain. `index` from 0.
    public static func position(_ index: Int, of count: Int, more: Bool) -> String {
        "\(index + 1) sur \(count)\(more ? "+" : "")"
    }

    // MARK: A conversation's Bijoux

    /// The author line of a result from the discussion of a Bijou born in the conversation searched (spec
    /// 2026-11-20-conversation-bijoux-design.md): « 💎 Pique-nique · Toi ».
    public static func bijouResultAuthor(discussion: String, author: String) -> String {
        "💎 \(discussion) · \(author)"
    }

    /// A result of the conversation searched (`conversationId`; nil: any result counts).
    static func isOwn(_ message: MessageDTO, _ conversationId: String?) -> Bool {
        conversationId == nil || message.conversationId == conversationId
    }

    /// The results ↑ ↓ and « 3 sur 12 » count, as indexes of `messages`: the conversation's own, never those of its
    /// Bijoux' discussions.
    public static func ownResults(_ messages: [MessageDTO], conversationId: String?) -> [Int] {
        messages.indices.filter { isOwn(messages[$0], conversationId) }
    }

    /// ↑: the next own result after `index` (older), nil when none is loaded.
    public static func older(than index: Int, in messages: [MessageDTO], conversationId: String?) -> Int? {
        messages.indices.first { $0 > index && isOwn(messages[$0], conversationId) }
    }

    /// ↓: the previous own result before `index` (more recent), nil when there is none.
    public static func newer(than index: Int, in messages: [MessageDTO], conversationId: String?) -> Int? {
        messages.indices.last { $0 < index && isOwn(messages[$0], conversationId) }
    }

    /// « 3 sur 12 » among the own results only; nil when `index` is not one of them.
    public static func position(of index: Int, in messages: [MessageDTO], conversationId: String?,
                                more: Bool) -> String? {
        let own = ownResults(messages, conversationId: conversationId)
        guard let rank = own.firstIndex(of: index) else { return nil }
        return position(rank, of: own.count, more: more)
    }

    // MARK: Paging

    /// Why a page did not come.
    public enum Failure: Equatable, Sendable {
        /// Offline, a server error: « Réessayer ».
        case error
        /// 429: more than 60 searches in a minute.
        case rateLimited
        /// 404: a server older than the search.
        case unavailable

        /// In a conversation; the list hides its section on `unavailable`.
        public var text: String {
            switch self {
            case .error: MessageSearch.failed
            case .rateLimited: MessageSearch.rateLimited
            case .unavailable: MessageSearch.unavailable
            }
        }
    }

    public static func failure(for error: Error) -> Failure {
        if let unavailable = error as? FeatureUnavailable, unavailable == .messageSearch { return .unavailable }
        guard let error = error as? APIError else { return .error }
        switch error.status {
        case 404: return .unavailable
        case 429: return .rateLimited
        default: return .error
        }
    }

    public enum Phase: Equatable, Sendable {
        /// Fewer than 2 characters: nothing asked, nothing shown.
        case idle
        /// The first page is on its way.
        case searching
        case empty
        case results
        /// The first page did not come.
        case failed(Failure)
    }

    /// The results as loaded so far: newest first, a page at a time as the list reaches its end.
    public struct Results: Equatable, Sendable {
        public private(set) var messages: [MessageDTO] = []
        /// `before` of the next page, as the last page said (`next_before`); nil for the first page.
        public private(set) var nextBefore: String?
        /// The server said nothing is older (`next_before` null).
        public private(set) var reachedEnd = false
        public private(set) var isLoading = false
        /// The last request failed; only `retry` asks again.
        public private(set) var failure: Failure?

        public init() {}

        /// More results may come: « 12+ ».
        public var hasMore: Bool { !reachedEnd }

        /// A request may start: not under way, not at the end, not failed.
        public var canLoadMore: Bool { !isLoading && !reachedEnd && failure == nil }

        public var phase: Phase {
            guard messages.isEmpty else { return .results }
            if let failure { return .failed(failure) }
            return reachedEnd ? .empty : .searching
        }

        public mutating func startLoading() {
            isLoading = true
            failure = nil
        }

        /// A page that came back, added at the older end without a message already there. The next one starts from
        /// its `nextBefore`; none: it was the last.
        public mutating func append(_ page: SearchPageDTO) {
            let known = Set(messages.map(\.id))
            messages += page.messages.filter { !known.contains($0.id) }
            nextBefore = page.nextBefore
            reachedEnd = page.nextBefore == nil
            isLoading = false
            failure = nil
        }

        public mutating func fail(_ failure: Failure) {
            isLoading = false
            self.failure = failure
        }

        /// « Réessayer »: the failed page may be asked again.
        public mutating func retry() {
            failure = nil
        }
    }
}

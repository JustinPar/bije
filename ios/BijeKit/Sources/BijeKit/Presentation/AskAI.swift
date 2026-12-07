import Foundation

/// « Demander à l'IA » in the search (spec docs/superpowers/specs/2026-11-06-ask-ai-search-design.md): the row at the
/// top of a search's results, then the card that replaces it (the wait, the answer and its sources, or why it did not
/// come). The server answers `POST /search/ask`. Foundation only.
public enum AskAI {
    /// Below this many characters, once trimmed, no row (as for the message search).
    public static let minLength = 2
    /// The server's limit, counted as it counts (Unicode scalars).
    public static let maxLength = 300

    // MARK: Texts

    public static let rowTitle = "Demander à l'IA"
    /// The row's and the card's pictogram (✨).
    public static let systemImage = "sparkles"
    public static let thinking = "L'IA cherche dans tes messages…"
    public static let sourcesTitle = "Sources"
    public static let disclaimer = "Réponse privée, d'après tes messages : l'IA peut se tromper."
    public static let retry = "Réessayer"
    /// The server's answer when its searches found nothing (also what the test data answers).
    public static let nothingFound = "Je n'ai trouvé aucun message sur ce sujet."

    /// The question sent: the search's text trimmed, at most `maxLength` scalars; nil below `minLength`.
    public static func question(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.unicodeScalars.count >= minLength else { return nil }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: trimmed.unicodeScalars.prefix(maxLength))
        return String(scalars)
    }

    /// Under the row: the question in quotes, « « c'était quoi le code du portail ? » ».
    public static func quoted(_ question: String) -> String {
        "« \(question) »"
    }

    /// At the card's foot: « Cherché : anniv · anniversaire Léa »; nil when no search was made.
    public static func searchedLine(_ queries: [String]) -> String? {
        let queries = queries.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !queries.isEmpty else { return nil }
        return "Cherché : " + queries.joined(separator: " · ")
    }

    // MARK: The card

    /// Why an answer did not come.
    public enum Failure: Equatable, Sendable {
        /// 503 `ai_unavailable`.
        case unavailable
        /// 504 `ai_timeout`, or the app's own wait running out.
        case timedOut
        /// 429 `rate_limited`: more than 20 questions in an hour.
        case rateLimited
        /// 404: a server older than « Demander à l'IA »; the row then stays hidden.
        case notSupported
        /// Anything else: offline, a server error.
        case unreachable

        public var text: String {
            switch self {
            case .unavailable: "L'IA est indisponible pour le moment."
            case .timedOut: "L'IA met trop de temps, réessaie plus tard."
            case .rateLimited: "Trop de questions à l'IA, réessaie plus tard."
            case .notSupported: "L'IA n'est pas disponible sur ce serveur."
            case .unreachable: "Impossible de joindre l'IA."
            }
        }

        /// « Réessayer », except after 429 and 404.
        public var canRetry: Bool { self != .rateLimited && self != .notSupported }
    }

    public static func failure(for error: Error) -> Failure {
        if let unavailable = error as? FeatureUnavailable, unavailable == .askAI { return .notSupported }
        guard let error = error as? APIError else { return .unreachable }
        if case .transport(.timedOut) = error { return .timedOut }
        switch (error.status, error.code) {
        case (404?, _): return .notSupported
        case (429?, _), (_, "rate_limited"?): return .rateLimited
        case (503?, _), (_, "ai_unavailable"?): return .unavailable
        case (504?, _), (_, "ai_timeout"?): return .timedOut
        default: return .unreachable
        }
    }

    /// What takes the row's place.
    public enum Card: Equatable, Sendable {
        /// « ✨ Demander à l'IA », the question in quotes below: touching it asks.
        case row
        /// « L'IA cherche dans tes messages… »
        case loading
        case answer(AskAnswerDTO)
        case failed(Failure)
    }
}

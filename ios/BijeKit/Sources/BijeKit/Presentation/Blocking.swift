import Foundation
import Observation

/// Reporting a message, blocking a person and the terms of use (#3, spec
/// docs/superpowers/specs/2026-12-26-report-block-design.md): what the app hides, offers and says. The server keeps
/// the list of the people I blocked in my settings (`SettingsDTO.blockedUserIds`).
public enum Blocking {
    // MARK: Texts

    /// « Signaler » in a message's menu and the button of the report sheet.
    public static let reportTitle = "Signaler"
    public static let reportSheetTitle = "Signaler ce message"
    public static let reportIntro = "Le message est transmis à l'exploitant du serveur, qui l'examine sous 24 h."
    public static let reportedText = "Merci, le message a été signalé."
    public static let reasonPrompt = "Raison (facultatif)"
    /// The server refuses a longer reason (400): it counts code points (`unicodeScalars`), not characters.
    public static let reasonLimit = 500
    /// The grey line in place of a group message of someone I blocked; a tap shows it once.
    public static let hiddenMessageText = "Message d'une personne bloquée"
    /// The server refused a send (or a reaction) with `blocked` though I blocked nobody: never says who blocked whom.
    public static let cannotWriteText = "Tu ne peux pas écrire dans cette conversation."
    /// The button of « Personnes bloquées » and of the bar in place of the composer.
    public static let unblockButton = "Débloquer"
    public static let blockedPeopleTitle = "Personnes bloquées"
    public static let noBlockedPeopleText = "Tu n'as bloqué personne."
    /// The help of « Personnes bloquées », also the text of the confirmation of « Bloquer <nom> ».
    public static let blockedPeopleHelp = """
        Une personne bloquée ne peut plus t'écrire en privé ni t'ajouter à un groupe, et ses messages de groupe sont \
        masqués. Elle n'est pas prévenue.
        """
    /// A person I blocked whose account my store does not know.
    public static let unknownPersonName = "Personne inconnue"
    /// Adding a member refused with 403 `blocked` (that person blocked me): never says it.
    public static let cannotAddText = "Tu ne peux pas ajouter cette personne."
    public static let termsTitle = "Conditions d'utilisation"
    public static let termsCheckbox = "J'accepte les conditions d'utilisation"
    /// The blocking terms sheet: a symbol in the brand's round badge, a title, a subtitle, three rules, the link to
    /// the full terms and the button.
    public static let termsSymbol = "hand.raised.fill"
    public static let termsWelcomeTitle = "Bienvenue sur Bije"
    public static let termsWelcomeSubtitle = "Avant de commencer, trois règles pour que chacun s'y sente bien."
    public static let termsRules: [TermsRule] = [
        TermsRule(symbol: "person.2.fill", title: "Respecte les autres",
                  detail: "Pas de haine, de harcèlement ni de menaces."),
        TermsRule(symbol: "nosign", title: "Rien d'illégal ni de choquant",
                  detail: "Aucun contenu sexuel non consenti, violent ou illégal."),
        TermsRule(symbol: "flag.fill", title: "Signale, bloque",
                  detail: "Un message signalé est examiné sous 24 h, et son auteur peut être exclu."),
    ]
    public static let termsAcceptButton = "J'accepte et je continue"
    public static let termsLink = "Lire les conditions d'utilisation"

    public static func blockTitle(_ name: String) -> String { "Bloquer \(name)" }
    public static func unblockTitle(_ name: String) -> String { "Débloquer \(name)" }
    public static func alsoBlockTitle(_ name: String) -> String { "Bloquer aussi \(name)" }
    public static func blockedByMeText(_ name: String) -> String { "Tu as bloqué \(name)." }
    /// The title of the confirmation of « Bloquer <nom> ».
    public static func blockConfirmationTitle(_ name: String) -> String { "Bloquer \(name) ?" }

    // MARK: Who and what

    /// Whether I can block `user`: a person's account (not an AI, its personas, bije_app), not mine, not deleted.
    public static func canBlock(_ user: UserRecord?, me: String) -> Bool {
        guard let user else { return false }
        return user.isHuman && !user.deleted && user.id != me
    }

    /// « Signaler » in a message's menu: a message of the server by someone else (the AI's and bije_app's too), never
    /// a system line, a deleted message or a send not acknowledged yet.
    public static func canReport(_ row: MessageRow) -> Bool {
        row.acceptsReplies && !row.isMine && row.message.kind != "system"
    }

    /// The reason sent with a report: trimmed, nil when blank, at most `reasonLimit` code points.
    public static func reason(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : cut(trimmed)
    }

    /// `text` cut at `reasonLimit` code points, as the server counts: the field stops there while typing. An emoji
    /// made of several code points may lose its last ones; the server would refuse it whole anyway.
    public static func cut(_ text: String) -> String {
        guard text.unicodeScalars.count > reasonLimit else { return text }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.prefix(reasonLimit))
        return String(scalars)
    }

    // MARK: Messages and reactions

    /// In a group, a message by someone I blocked is drawn as a grey line (`hiddenMessageText`). My own messages,
    /// system lines and direct conversations never are.
    public static func hides(_ row: MessageRow, isGroup: Bool, blocked: Set<String>) -> Bool {
        isGroup && !row.isMine && row.message.kind != "system" && blocked.contains(row.message.authorId)
    }

    /// A message's reactions without those of the people I blocked; an emoji left with nobody goes.
    public static func visibleReactions(_ summaries: [ReactionSummary], blocked: Set<String>) -> [ReactionSummary] {
        guard !blocked.isEmpty else { return summaries }
        return summaries.compactMap { summary in
            let reactors = summary.reactors.filter { !blocked.contains($0.userId) }
            if reactors.isEmpty { return nil }
            return ReactionSummary(emoji: summary.emoji, reactors: reactors, includesMe: summary.includesMe)
        }
    }

    /// A page of rows as the screen draws them: `hiddenAsBlocked` set (`hides`), the blocked people's reactions out.
    public static func masked(_ rows: [MessageRow], isGroup: Bool, blocked: Set<String>) -> [MessageRow] {
        guard !blocked.isEmpty else { return rows }
        return rows.map { row in
            var row = row
            row.hiddenAsBlocked = hides(row, isGroup: isGroup, blocked: blocked)
            row.reactions = visibleReactions(row.reactions, blocked: blocked)
            return row
        }
    }

    // MARK: Lists

    /// The people offered for a new conversation or a group: without those I blocked.
    public static func offered(_ users: [UserRecord], blocked: Set<String>) -> [UserRecord] {
        users.filter { !blocked.contains($0.id) }
    }

    /// The members the « @ » list suggests: without those I blocked.
    public static func mentionable(_ members: [MemberRow], blocked: Set<String>) -> [MemberRow] {
        members.filter { !blocked.contains($0.id) }
    }

    // MARK: The composer

    /// What takes the composer's place in a conversation.
    public enum ComposerState: Equatable, Sendable {
        /// The usual composer.
        case open
        /// I blocked the other person of this direct conversation: « Tu as bloqué <nom>. » and « Débloquer ».
        case blockedByMe(userId: String, name: String)
        /// The server refused a send with `blocked` though I blocked nobody: « Tu ne peux pas écrire dans cette
        /// conversation. » above the composer, until the next try.
        case cannotWrite
    }

    /// `other`: the other person of a direct conversation (nil in a group and in « Toi »). `refused`: a send here
    /// came back 403 `blocked`.
    public static func composerState(isGroup: Bool, other: UserRecord?, blocked: Set<String>,
                                     refused: Bool) -> ComposerState {
        guard !isGroup else { return .open }
        if let other, blocked.contains(other.id) { return .blockedByMe(userId: other.id, name: other.displayName) }
        return refused ? .cannotWrite : .open
    }

    /// The quick reactions (the menu's bar, the double tap, the Mac's palette): not in a direct conversation with
    /// someone I blocked, where the server would refuse them and the bar in place of the composer says why.
    public static func offersReactions(_ state: ComposerState) -> Bool {
        if case .blockedByMe = state { return false }
        return true
    }
}

/// « Signaler » could not be done as asked (#3).
public enum ReportFailure: Error, Equatable, Sendable {
    /// 404 `not_found` from a server that has the route: the message is gone (deleted since).
    case messageGone

    public var text: String {
        switch self {
        case .messageGone: return "Ce message n'existe plus."
        }
    }

    /// Whether a 404 on `POST /messages/{id}/report` says the message is gone rather than the route missing (a
    /// server older than #3). Both are `not_found`: the server says « message not found » for a message it does
    /// not have (`messages::load_message`), its router says « no route » or nothing for an unknown route.
    public static func isMessageGone(_ error: APIError) -> Bool {
        guard case .http(404, _, let message) = error else { return false }
        return message.localizedCaseInsensitiveContains("message")
    }
}

/// What « Signaler » did: the report always went through; `blockError` says why « Bloquer aussi » failed after it.
public struct ReportOutcome: Sendable {
    public var blockError: String?

    public init(blockError: String? = nil) { self.blockError = blockError }

    /// Said after « Merci, le message a été signalé. » when the block failed: the report is not sent again.
    public static func blockFailedText(_ detail: String) -> String { "Le blocage a échoué. \(detail)" }
}

/// One line of « Personnes bloquées ».
public struct BlockedPerson: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var user: UserRecord?

    public init(id: String, name: String, user: UserRecord? = nil) {
        self.id = id
        self.name = name
        self.user = user
    }

    /// The people of `ids` (my settings' order: oldest first), by their name; unknown ones as « Personne inconnue ».
    public static func list(_ ids: [String], users: [String: UserRecord]) -> [BlockedPerson] {
        ids.map { id in BlockedPerson(id: id, name: users[id]?.displayName ?? Blocking.unknownPersonName, user: users[id]) }
    }
}

/// The conversations where the server refused a send or a reaction with 403 `blocked` (#3), for the session: their
/// composer says « Tu ne peux pas écrire dans cette conversation. » until the next try.
@MainActor
@Observable
public final class WriteRefusals {
    public private(set) var conversations: Set<String> = []

    public init() {}

    public func refused(_ conversationId: String) { conversations.insert(conversationId) }
    public func forget(_ conversationId: String) { conversations.remove(conversationId) }
    public func forgetAll() { conversations.removeAll() }
    public func contains(_ conversationId: String) -> Bool { conversations.contains(conversationId) }
}

/// One rule of the blocking terms sheet: an SF Symbol in a tinted badge, a bold title, a grey line.
public struct TermsRule: Hashable, Sendable {
    public let symbol: String
    public let title: String
    public let detail: String

    public init(symbol: String, title: String, detail: String) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
    }
}

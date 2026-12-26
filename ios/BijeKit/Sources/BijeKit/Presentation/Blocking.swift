import Foundation
import Observation

/// Reporting a message, blocking a person and the terms of use (#3, spec
/// docs/superpowers/specs/2026-12-26-report-block-design.md): what the app hides, offers and says. The server keeps
/// the list of the people I blocked in my settings (`SettingsDTO.blockedUserIds`).
public enum Blocking {
    // MARK: Texts

    public static let reportTitle = "Signaler"
    public static let reportedText = "Merci, le message a été signalé."
    public static let reasonPrompt = "Raison (facultatif)"
    /// The server refuses a longer reason (400).
    public static let reasonLimit = 500
    /// The grey line in place of a group message of someone I blocked; a tap shows it once.
    public static let hiddenMessageText = "Message d'une personne bloquée"
    /// The server refused a send (or a reaction) with `blocked` though I blocked nobody: never says who blocked whom.
    public static let cannotWriteText = "Tu ne peux pas écrire dans cette conversation."
    public static let unblockTitle = "Débloquer"
    public static let blockedPeopleTitle = "Personnes bloquées"
    public static let noBlockedPeopleText = "Tu n'as bloqué personne."
    public static let blockedPeopleHelp =
        "Une personne bloquée ne peut plus t'écrire en privé ni t'ajouter à un groupe. Elle n'en sait rien."
    public static let termsTitle = "Conditions d'utilisation"
    public static let termsCheckbox = "J'accepte les conditions d'utilisation"
    public static let termsAcceptButton = "J'accepte"
    public static let termsSummary = """
        Bije n'accepte aucun contenu haineux, harcelant, menaçant, sexuel non consenti, illégal ni aucun spam. \
        Un message signalé est examiné sous 24 heures et retiré s'il enfreint ces règles ; son auteur peut être exclu.
        """
    public static let termsHelp = "Appui long sur un message pour le signaler ou bloquer son auteur."

    public static func blockTitle(_ name: String) -> String { "Bloquer \(name)" }
    public static func unblockTitle(_ name: String) -> String { "Débloquer \(name)" }
    public static func alsoBlockTitle(_ name: String) -> String { "Bloquer aussi \(name)" }
    public static func blockedByMeText(_ name: String) -> String { "Tu as bloqué \(name)." }
    public static func blockConfirmation(_ name: String) -> String {
        "\(name) ne pourra plus t'écrire en privé ni t'ajouter à un groupe. Ses messages de groupe seront masqués."
    }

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

    /// The reason sent with a report: trimmed, nil when blank, at most `reasonLimit` characters.
    public static func reason(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(reasonLimit))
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

    /// The people of `ids` (my settings' order: oldest first), by their name; unknown ones as « Compte inconnu ».
    public static func list(_ ids: [String], users: [String: UserRecord]) -> [BlockedPerson] {
        ids.map { id in BlockedPerson(id: id, name: users[id]?.displayName ?? "Compte inconnu", user: users[id]) }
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

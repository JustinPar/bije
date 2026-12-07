import Foundation
import Observation

/// A « / » command the server refused (400 `bad_request`, #267; 503 or 504 for a translation): its text goes back
/// into the composer of its conversation, with « Commande incomplète : /rappel <délai> <texte> », and so does the
/// message it answered (a `/traduire` in reply needs it).
public struct RejectedCommand: Equatable, Sendable {
    public let clientId: String
    public let conversationId: String
    public let text: String
    public let replyToId: String?
    public let message: String
}

/// The « / » commands (docs/superpowers/specs/2026-10-21-slash-commands-design.md): the list of `GET /commands`,
/// kept in memory for the session, and the last command the server refused.
@MainActor
@Observable
public final class SlashCommandState {
    /// Every command of the server, in display order; empty until read, and for good on an older server (404).
    public internal(set) var commands: [SlashCommand] = []
    public internal(set) var rejected: RejectedCommand?
    /// The list was read, or the server has none (404): no more reads.
    @ObservationIgnored var settled = false

    public init() {}

    /// The list as read, without asking the server: the app's UI-test fixtures.
    public func use(_ commands: [SlashCommand]) {
        self.commands = commands
        settled = true
    }

    /// What the menu offers: server commands, and the shortcuts this app opens.
    public var shown: [SlashCommand] { SlashCommands.shown(commands) }

    /// The first command of a text, by the server's list, or the known commands before it is read (or from an older
    /// server).
    public func parse(_ text: String) -> (name: String, arg: String)? {
        commands.isEmpty ? SlashCommands.parse(text) : SlashCommands.parse(text, commands: commands)
    }

    /// An outbox message refused for good: kept when it is a command of the list refused as incomplete, or a
    /// translation the AI could not make (503, any 504).
    func refused(_ item: OutboxRecord, _ error: APIError) {
        guard item.kind == "text", let body = item.body,
              let message = SlashCommands.refusal(for: body, error: error, commands: commands) else { return }
        rejected = RejectedCommand(clientId: item.clientId, conversationId: item.conversationId, text: body,
                                   replyToId: item.replyToId, message: message)
    }
}

extension LiveSession {
    /// `GET /commands`, once per session: after the first successful sync, and the next ones until it worked. A
    /// server older than the commands (404) has none: the menu never opens.
    func loadCommandsIfNeeded() async {
        guard !slash.settled, !stopped else { return }
        do {
            let commands = try await api.commands()
            guard !stopped else { return }
            slash.commands = commands
            slash.settled = true
        } catch let error as APIError where error.status == 404 {
            slash.settled = true
        } catch {}
    }

    /// The refused command of this conversation, taken once by its screen; nil for another conversation. Its
    /// failed bubble stays unless `putBack(_:)` says the text is back in the field.
    public func takeRejectedCommand(in conversationId: String) -> RejectedCommand? {
        guard let rejected = slash.rejected, rejected.conversationId == conversationId else { return nil }
        slash.rejected = nil
        return rejected
    }

    /// The refused text is back in the composer: its failed bubble goes.
    public func putBack(_ rejected: RejectedCommand) {
        discard(clientId: rejected.clientId)
    }

    // MARK: Reminders (#285)

    /// `/rappel` or `/rappelperso`: the text as typed goes to the server, which reads the moment; no message is
    /// created. Online only, never through the outbox: offline it fails at once (`APIError.transport`).
    public func scheduleReminder(text: String, in conversationId: String, replyTo: String?) async throws -> ReminderDTO {
        guard !connectivity.isOffline else { throw APIError.transport(.notConnectedToInternet) }
        let request = ReminderRequest(clientId: UUID().uuidString.lowercased(), text: text, replyToId: replyTo)
        return try await api.scheduleReminder(conversationId: conversationId, request)
    }

    /// « Mes rappels »: my pending reminders, soonest first. Never kept on the device.
    public func loadReminders() async throws -> [ReminderDTO] {
        try await api.reminders()
    }

    /// Cancels one of my reminders; one already fired or gone (404) is gone all the same.
    public func deleteReminder(id: String) async throws {
        do {
            try await api.deleteReminder(id: id)
        } catch let error as APIError where error.status == 404 {
            return
        }
    }

    /// `/bijou` (#319): the Bijou screen's name and start read from the whole text by the server; nil offline or on
    /// any failure (the screen then opens with the argument as its name).
    public func bijouDraft(for text: String) async -> BijouDraftDTO? {
        guard !connectivity.isOffline else { return nil }
        return try? await api.bijouDraft(text: text)
    }
}

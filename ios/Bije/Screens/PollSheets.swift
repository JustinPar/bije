import BijeKit
import SwiftUI

/// A sheet opened from a poll's card, over the conversation: a card in the list may scroll away.
struct PollSheetRequest: Identifiable {
    enum Kind: String { case votes, add }

    let kind: Kind
    let messageId: String
    var id: String { "\(kind.rawValue).\(messageId)" }
}

/// « Votes »: who chose each answer of a poll that is not anonymous, avatar and name each, like « Qui a lu ». Live: a
/// vote arriving shows at once. Closes itself once the poll is gone.
struct PollVotesSheet: View {
    /// nil: the message is gone (deleted, or left the store).
    let poll: PollDTO?
    let actions: PollActions

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let poll {
                    if poll.voterCount == 0 {
                        Text("Personne n'a encore voté.").foregroundStyle(Theme.Palette.secondaryText)
                    }
                    ForEach(poll.options) { option in section(option) }
                }
            }
            .navigationTitle("Votes")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: poll == nil) { _, gone in if gone { dismiss() } }
    }

    @ViewBuilder private func section(_ option: PollOptionDTO) -> some View {
        if let voters = option.voters, !voters.isEmpty {
            Section {
                ForEach(voters, id: \.self) { id in
                    let name = id == actions.me ? "Toi" : actions.name(id)
                    HStack(spacing: Theme.Spacing.m) {
                        AvatarView(user: actions.user(id), size: 36)
                        Text(name).font(.body)
                    }
                    .frame(minHeight: Theme.Size.minTapTarget)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(name)
                    .accessibilityIdentifier("poll.voter")
                }
            } header: {
                Text(verbatim: "\(option.text) (\(voters.count))").textCase(nil)
            }
        }
    }
}

/// « Ajouter une réponse » to a poll that allows it. A sheet of its own: a field in the bubble would open the keyboard
/// over the conversation and its composer.
struct PollAddOptionSheet: View {
    /// nil: the message is gone.
    let poll: PollDTO?
    /// Throws to keep the sheet open with an error.
    let onAdd: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var sending = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var closed: Bool { poll.map { PollRules.isClosed($0) } ?? true }
    private var ready: Bool { !sending && !closed && poll.map { PollRules.canAdd(text, to: $0) } == true }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Réponse", text: $text, prompt: Text("Nouvelle réponse"))
                        .labelsHidden()
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(add)
                        .accessibilityIdentifier("poll.add.text")
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(Theme.Palette.failure)
                    } else {
                        Text("Tout le monde pourra la choisir.").foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
            }
            .navigationTitle("Ajouter une réponse")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }.disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Ajouter", action: add)
                            .fontWeight(.semibold)
                            .disabled(!ready)
                            .accessibilityIdentifier("poll.add.send")
                    }
                }
            }
            .interactiveDismissDisabled(sending)
            .onChange(of: text) { error = nil }
            .onAppear { focused = true }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
        .onChange(of: poll == nil) { _, gone in if gone { dismiss() } }
    }

    /// Why « Ajouter » stays grey, or why the server refused.
    private var problem: String? {
        if let error { return error }
        if closed { return "Le sondage est terminé." }
        guard let poll, !text.allSatisfy(\.isWhitespace) else { return nil }
        return PollRules.addProblem(text, to: poll)
    }

    private func add() {
        guard ready else { return }
        sending = true
        Task { @MainActor in
            do {
                try await onAdd(text.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
            } catch let failure {
                error = UserFacingError.message(for: failure)
            }
            sending = false
        }
    }
}

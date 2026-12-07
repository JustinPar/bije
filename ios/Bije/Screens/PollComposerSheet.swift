import BijeKit
import SwiftUI

/// « Sondage » of the « + » menu (docs/superpowers/specs/2026-10-17-polls-design.md): question, 2 to 10
/// answers, the creator's choices and an optional closing date.
struct PollComposerSheet: View {
    /// Sends the poll; throws to keep the sheet open with an error.
    let onSend: (NewPollRequest) async throws -> Void

    /// `question`: what followed « /sondage » in the composer (#267).
    init(question: String = "", onSend: @escaping (NewPollRequest) async throws -> Void) {
        _question = State(initialValue: String(question.prefix(PollRules.maxQuestionChars)))
        self.onSend = onSend
    }

    @Environment(\.dismiss) private var dismiss
    @State private var question: String
    @State private var options = ["", ""]
    @State private var multiple = false
    @State private var anonymous = false
    @State private var allowAdd = false
    @State private var presets = PollRules.closePresets()
    /// An index of `presets`, or -1 for a chosen date.
    @State private var closing = 0
    @State private var customDate = Date().addingTimeInterval(86_400)
    @State private var sending = false
    @State private var error: String?

    private var kept: [String]? { PollRules.validate(question: question, options: options) }
    private var ready: Bool {
        kept != nil && !sending && (closing != -1 || PollRules.closeDateIsValid(customDate))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Question") {
                    TextField("Pose ta question", text: $question, axis: .vertical)
                        .onChange(of: question) { _, text in
                            if text.count > PollRules.maxQuestionChars { question = String(text.prefix(PollRules.maxQuestionChars)) }
                        }
                        .accessibilityIdentifier("poll.question")
                }
                Section("Réponses") {
                    ForEach(options.indices, id: \.self) { index in
                        HStack {
                            TextField("Réponse \(index + 1)", text: binding(index))
                            if options.count > 2 {
                                Button {
                                    options.remove(at: index)
                                } label: {
                                    Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Retirer la réponse \(index + 1)")
                            }
                        }
                    }
                    if options.count < PollRules.maxOptions {
                        Button("Ajouter une réponse", systemImage: "plus") { options.append("") }
                    }
                }
                Section {
                    Toggle("Plusieurs réponses possibles", isOn: $multiple)
                    Toggle("Vote anonyme", isOn: $anonymous)
                    Toggle("Les membres peuvent ajouter des réponses", isOn: $allowAdd)
                } footer: {
                    if anonymous { Text("Personne ne verra qui a voté quoi, seulement les totaux.") }
                }
                Section("Clôture") {
                    Picker("Se termine", selection: $closing) {
                        ForEach(presets.indices, id: \.self) { index in Text(presets[index].label).tag(index) }
                        Text("Choisir une date").tag(-1)
                    }
                    if closing == -1 {
                        DatePicker("Date", selection: $customDate,
                                   in: Date().addingTimeInterval(5 * 60)...Date().addingTimeInterval(90 * 86_400))
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Sondage")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Envoyer", action: send)
                        .disabled(!ready)
                        .accessibilityIdentifier("poll.send")
                }
            }
        }
    }

    private func binding(_ index: Int) -> Binding<String> {
        Binding(
            get: { index < options.count ? options[index] : "" },
            set: { text in
                guard index < options.count else { return }
                options[index] = String(text.prefix(PollRules.maxOptionChars))
            })
    }

    private func send() {
        guard let kept, ready else { return }
        // The presets are dated now, not when the sheet opened (« Dans 1 heure » stays an hour ahead).
        let closesAt = closing == -1
            ? customDate : (PollRules.closePresets().first { $0.label == presets[closing].label } ?? presets[closing]).date
        if closing == -1, !PollRules.closeDateIsValid(customDate) {
            error = "Choisis une date entre 5 minutes et 90 jours."
            return
        }
        let poll = NewPollRequest(question: question.trimmingCharacters(in: .whitespacesAndNewlines), options: kept,
                                  multiple: multiple, anonymous: anonymous, allowAdd: allowAdd, closesAt: closesAt)
        sending = true
        error = nil
        Task { @MainActor in
            do {
                try await onSend(poll)
                dismiss()
            } catch let failure {
                error = UserFacingError.message(for: failure)
            }
            sending = false
        }
    }
}

#Preview("Poll composer") {
    PollComposerSheet { _ in }
}

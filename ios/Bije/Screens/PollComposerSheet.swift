import BijeKit
import SwiftUI

/// « Sondage » of the « + » menu (docs/superpowers/specs/2026-10-17-polls-design.md): question, 2 to 10
/// answers, the creator's choices and an optional closing date. Return goes from field to field, and an empty one is
/// always there for the next answer.
struct PollComposerSheet: View {
    /// Sends the poll; throws to keep the sheet open with an error.
    let onSend: (NewPollRequest) async throws -> Void

    /// `question`: what followed « /sondage » in the composer (#267).
    init(question: String = "", onSend: @escaping (NewPollRequest) async throws -> Void) {
        _question = State(initialValue: PollRules.typedQuestion(question, after: "").text)
        self.onSend = onSend
    }

    private enum Field: Hashable {
        case question
        case answer(UUID)
    }

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    @State private var question: String
    @State private var draft = PollDraft()
    @State private var multiple = false
    @State private var anonymous = false
    @State private var allowAdd = false
    @State private var presets = PollRules.closePresets()
    /// An index of `presets`, or -1 for a chosen date.
    @State private var closing = 0
    @State private var customDate = Date().addingTimeInterval(86_400)
    @State private var sending = false
    @State private var error: String?

    private var kept: [String]? { PollRules.validate(question: question, options: draft.options) }
    private var ready: Bool {
        kept != nil && !sending && (closing != -1 || PollRules.closeDateIsValid(customDate))
    }

    var body: some View {
        NavigationStack {
            Form {
                questionSection
                answersSection
                settingsSection
                closingSection
            }
            .navigationTitle("Sondage")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }.disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Envoyer", action: send)
                            .fontWeight(.semibold)
                            .disabled(!ready)
                            // ⌘↩, not Return alone (the Mac's default button): Return goes to the next field.
                            .keyboardShortcut(.return, modifiers: .command)
                            .accessibilityIdentifier("poll.send")
                    }
                }
            }
            .interactiveDismissDisabled(sending)
            .onChange(of: draft) { draft.tidy() }
            .errorAlert($error)
            .onAppear { focus = question.isEmpty ? .question : draft.answers.first.map { .answer($0.id) } }
        }
    }

    // MARK: Sections

    private var questionSection: some View {
        Section("Question") {
            // Label hidden and prompt shown: the Mac would otherwise write the label before a field without a hint.
            TextField("Question", text: $question, prompt: Text("Pose ta question"), axis: .vertical)
                .labelsHidden()
                .font(.headline)
                .focused($focus, equals: .question)
                .submitLabel(.next)
                .onSubmit(focusFirstAnswer)
                .onChange(of: question) { old, text in
                    let typed = PollRules.typedQuestion(text, after: old)
                    if typed.text != text { question = typed.text }
                    if typed.done { focusFirstAnswer() }
                }
                .accessibilityIdentifier("poll.question")
        }
    }

    private var answersSection: some View {
        Section {
            ForEach(draft.answers) { answer in
                answerRow(answer)
                    .deleteDisabled(!draft.canRemove(answer.id))
            }
            .onDelete { offsets in
                let ids = offsets.map { draft.answers[$0].id }
                ids.forEach { draft.remove($0) }
            }
        } header: {
            Text("Réponses")
        } footer: {
            if draft.hasDuplicates {
                Text("Deux réponses sont identiques.").foregroundStyle(Theme.Palette.failure)
            } else if draft.isFull {
                Text("\(PollRules.maxOptions) réponses au maximum.").foregroundStyle(Theme.Palette.secondaryText)
            }
        }
    }

    private func answerRow(_ answer: PollDraft.Answer) -> some View {
        let number = (draft.answers.firstIndex { $0.id == answer.id } ?? 0) + 1
        return HStack(spacing: Theme.Spacing.s) {
            TextField("Réponse \(number)", text: binding(answer.id), prompt: Text("Réponse \(number)"))
                .labelsHidden()
                .focused($focus, equals: .answer(answer.id))
                .submitLabel(draft.next(after: answer.id) == nil ? .done : .next)
                .onSubmit { focus = draft.next(after: answer.id).map { .answer($0) } }
                .accessibilityIdentifier("poll.answer.\(number)")
            #if os(macOS)
            // The iPhone swipes the row; a form has no such gesture on the Mac.
            if draft.canRemove(answer.id) {
                Button {
                    draft.remove(answer.id)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                .buttonStyle(.borderless)
                .help("Retirer la réponse")
                .accessibilityLabel("Retirer la réponse \(number)")
            }
            #endif
        }
    }

    private var settingsSection: some View {
        Section {
            Toggle("Plusieurs réponses possibles", isOn: $multiple)
            Toggle("Vote anonyme", isOn: $anonymous)
            Toggle("Les membres peuvent ajouter des réponses", isOn: $allowAdd)
        } footer: {
            if anonymous {
                Text("Personne ne verra qui a voté quoi, seulement les totaux.").foregroundStyle(Theme.Palette.secondaryText)
            }
        }
    }

    private var closingSection: some View {
        Section {
            Picker("Se termine", selection: $closing) {
                ForEach(presets.indices, id: \.self) { index in Text(presets[index].label).tag(index) }
                Divider()
                Text("Choisir une date").tag(-1)
            }
            if closing == -1 {
                DatePicker("Date", selection: $customDate,
                           in: Date().addingTimeInterval(5 * 60)...Date().addingTimeInterval(90 * 86_400))
            }
        } footer: {
            if closing == -1, !PollRules.closeDateIsValid(customDate) {
                Text("Choisis une date entre 5 minutes et 90 jours.").foregroundStyle(Theme.Palette.failure)
            }
        }
    }

    // MARK: Actions

    /// By id: a row on its way out may still read its text.
    private func binding(_ id: UUID) -> Binding<String> {
        Binding(get: { draft.text(of: id) }, set: { draft.setText($0, of: id) })
    }

    private func focusFirstAnswer() {
        focus = draft.answers.first.map { .answer($0.id) }
    }

    private func send() {
        guard let kept, ready else { return }
        // The presets are dated now, not when the sheet opened (« Dans 1 heure » stays an hour ahead).
        let closesAt = closing == -1
            ? customDate : (PollRules.closePresets().first { $0.label == presets[closing].label } ?? presets[closing]).date
        let poll = NewPollRequest(question: question.trimmingCharacters(in: .whitespacesAndNewlines), options: kept,
                                  multiple: multiple, anonymous: anonymous, allowAdd: allowAdd, closesAt: closesAt)
        sending = true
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

import BijeKit
import SwiftUI

/// Which group text the sheet edits: one at a time, from its pencil in Infos.
enum GroupTextField: String, Identifiable {
    case description, aiInstructions
    var id: String { rawValue }
}

/// Admin editor of a group's description or AI instructions (#95), one field at a time.
/// The iPhone keeps a plain form; the Mac gets its own layout (a grouped form there drew editors
/// in grey boxes inside grey rows, with the counters far from their fields).
struct GroupAboutSheet: View {
    let live: LiveSession
    let conversationId: String
    let field: GroupTextField
    @State private var description: String
    @State private var aiInstructions: String
    /// The values the sheet opened with: only a field that changed is saved.
    private let wasDescription: String?
    private let wasAiInstructions: String?
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var error: String?

    init(live: LiveSession, conversationId: String, field: GroupTextField, description: String?, aiInstructions: String?) {
        self.live = live
        self.conversationId = conversationId
        self.field = field
        _description = State(initialValue: description ?? "")
        _aiInstructions = State(initialValue: aiInstructions ?? "")
        wasDescription = description
        wasAiInstructions = aiInstructions
    }

    private static let descriptionHint = "À quoi sert ce groupe ? Tous les membres la voient, @ia aussi."
    private static let instructionsHint = "@ia la lit avant chaque réponse dans ce groupe. Tous les membres la voient."

    private var tooLong: Bool {
        switch field {
        case .description: GroupAbout.length(description) > GroupAbout.maxDescription
        case .aiInstructions: GroupAbout.length(aiInstructions) > GroupAbout.maxAiInstructions
        }
    }

    private var title: String { field == .description ? "Description" : "Consigne de @ia" }

    var body: some View {
        content
            .alert("Erreur", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
    }

    #if os(macOS)
    @FocusState private var focused: GroupTextField?

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(title).font(.title3.weight(.semibold))
                Text("Seuls les admins du groupe peuvent la modifier.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(.bottom, Theme.Spacing.l)

            switch field {
            case .description:
                editorCard(title: "Description", systemImage: "text.alignleft",
                           hint: Self.descriptionHint,
                           placeholder: "Ex. : Les nouvelles de la famille, les photos des vacances…",
                           text: $description, max: GroupAbout.maxDescription,
                           minHeight: 90, maxHeight: .infinity, field: .description, identifier: "groupAbout.description")
            case .aiInstructions:
                editorCard(title: "Consigne de @ia", systemImage: "sparkles",
                           hint: Self.instructionsHint,
                           placeholder: "Ex. : Réponds en tutoyant, en trois phrases maximum.",
                           text: $aiInstructions, max: GroupAbout.maxAiInstructions,
                           minHeight: 140, maxHeight: .infinity, field: .aiInstructions, identifier: "groupAbout.aiInstructions")
            }

            Spacer(minLength: Theme.Spacing.l)

            HStack(spacing: Theme.Spacing.s) {
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Annuler") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Enregistrer") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(tooLong || saving)
                    .accessibilityIdentifier("groupAbout.save")
            }
            .controlSize(.large)
        }
        .padding(Theme.Spacing.xl)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 300)
        .onAppear { focused = field }
    }

    private func editorCard(title: String, systemImage: String, hint: String, placeholder: String,
                            text: Binding<String>, max: Int, minHeight: CGFloat, maxHeight: CGFloat,
                            field: GroupTextField, identifier: String) -> some View {
        let isFocused = focused == field
        let over = GroupAbout.length(text.wrappedValue) > max
        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: systemImage).font(.headline)
                Spacer()
                counter(text.wrappedValue, max).font(.callout)
            }
            ZStack(alignment: .topLeading) {
                if text.wrappedValue.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)   // TextEditor's own text inset
                        .allowsHitTesting(false)
                }
                TextEditor(text: text)
                    .scrollContentBackground(.hidden)
                    .focused($focused, equals: field)
                    .accessibilityIdentifier(identifier)
            }
            .font(.system(size: 14))
            .lineSpacing(3)
            .padding(Theme.Spacing.s)
            .frame(minHeight: minHeight, maxHeight: maxHeight)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(over ? Theme.Palette.failure : isFocused ? Theme.Palette.accent : Color(nsColor: .separatorColor),
                                  lineWidth: isFocused || over ? 2 : 1)
            }
            Text(hint).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }
    #else
    private var content: some View {
        NavigationStack {
            Form {
                switch field {
                case .description:
                    Section {
                        TextEditor(text: $description)
                            .frame(minHeight: 120)
                            .accessibilityIdentifier("groupAbout.description")
                    } footer: {
                        VStack(alignment: .leading, spacing: 4) {
                            counter(description, GroupAbout.maxDescription)
                            Text(Self.descriptionHint)
                        }
                    }
                case .aiInstructions:
                    Section {
                        TextEditor(text: $aiInstructions)
                            .frame(minHeight: 200)
                            .accessibilityIdentifier("groupAbout.aiInstructions")
                    } footer: {
                        VStack(alignment: .leading, spacing: 4) {
                            counter(aiInstructions, GroupAbout.maxAiInstructions)
                            Text(Self.instructionsHint)
                        }
                    }
                }
            }
            .navigationTitle(title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                        .disabled(tooLong || saving)
                        .accessibilityIdentifier("groupAbout.save")
                }
            }
        }
    }
    #endif

    private func counter(_ text: String, _ max: Int) -> some View {
        let n = GroupAbout.length(text)
        return Text("\(n)/\(max)")
            .foregroundStyle(n > max ? Theme.Palette.failure : .secondary)
            .monospacedDigit()
    }

    private func save() {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await live.setGroupAbout(conversationId: conversationId, description: description, aiInstructions: aiInstructions,
                                             wasDescription: wasDescription, wasAiInstructions: wasAiInstructions)
                dismiss()
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }
}

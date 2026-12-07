import BijeKit
import SwiftUI

/// « Toi dans « Famille » » (#261): my nickname and title in a group, from my own row of the member list.
/// The server's refusal (a nickname taken) shows in the sheet, which stays open.
struct NicknameSheet: View {
    let live: LiveSession
    let conversationId: String
    let groupTitle: String
    @State private var nickname: String
    @State private var title: String
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(live: LiveSession, conversationId: String, groupTitle: String, nickname: String?, title: String?) {
        self.live = live
        self.conversationId = conversationId
        self.groupTitle = groupTitle
        _nickname = State(initialValue: nickname ?? "")
        _title = State(initialValue: title ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                // In the form, not the bar: a long group name stays whole (the bar's buttons squeezed it).
                Text(NicknameForm.sheetTitle(groupTitle: groupTitle))
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(Color.clear)
                    // Aligned with the section titles below.
                    .listRowInsets(EdgeInsets(top: 0, leading: Theme.Spacing.l, bottom: 0, trailing: Theme.Spacing.l))
                    .accessibilityAddTraits(.isHeader)
                Section("Surnom") {
                    TextField("Surnom", text: $nickname, prompt: Text("Ex. : Le Baron"))
                        .focused($focused)
                        .accessibilityIdentifier("nickname.nickname")
                }
                Section {
                    TextField("Titre", text: $title, prompt: Text("Ex. : Maman d'Albert"))
                        .accessibilityIdentifier("nickname.title")
                } header: {
                    Text("Titre")
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(Theme.Palette.failure)
                            .accessibilityIdentifier("nickname.error")
                    } else {
                        Text("Seulement dans ce groupe. Ton vrai nom reste affiché à côté.")
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer", action: save)
                        .disabled(saving)
                        .accessibilityIdentifier("nickname.save")
                }
            }
            .onChange(of: nickname) { _, value in
                let limited = NicknameForm.limited(value, to: NicknameForm.nicknameMaxLength)
                if limited != value { nickname = limited }
                error = nil
            }
            .onChange(of: title) { _, value in
                let limited = NicknameForm.limited(value, to: NicknameForm.titleMaxLength)
                if limited != value { title = limited }
                error = nil
            }
            .onAppear { focused = true }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
        .macSheet(width: 420, height: 320)
    }

    private func save() {
        if let problem = NicknameForm.localError(nickname: nickname) {
            error = problem
            return
        }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                try await live.setNickname(conversationId: conversationId, nickname: nickname, title: title)
                dismiss()
            } catch let failure {
                error = NicknameForm.errorMessage(for: failure)
            }
        }
    }
}

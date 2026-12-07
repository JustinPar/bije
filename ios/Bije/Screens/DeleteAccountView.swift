import BijeKit
import SwiftUI

/// « Supprimer mon compte » (#86): what goes, the password, then the deletion. On success the
/// session ends and the app is back on the onboarding screen.
struct DeleteAccountView: View {
    @Environment(SessionController.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var busy = false
    @State private var confirm = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Ton compte sera supprimé définitivement : ton nom, ta photo et tes appareils. Tu quittes tous tes groupes.")
                    Text("Les messages déjà envoyés restent visibles des autres, sous « Compte supprimé ».")
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                Section {
                    SecureField("Mot de passe", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("deleteAccount.password")
                } footer: {
                    if let error { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Button(role: .destructive) { confirm = true } label: {
                        HStack {
                            Text("Supprimer définitivement")
                            Spacer()
                            if busy { ProgressView() }
                        }
                    }
                    .disabled(password.isEmpty || busy)
                    .accessibilityIdentifier("deleteAccount.submit")
                }
            }
            .navigationTitle("Supprimer mon compte")
            .inlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
            .confirmationDialog("Supprimer ton compte ?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Supprimer définitivement", role: .destructive) { delete() }
            } message: {
                Text("Cette action est irréversible.")
            }
        }
    }

    private func delete() {
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                try await session.deleteAccount(password: password)
            } catch let failure {
                error = UserFacingError.deleteAccountMessage(for: failure)
            }
        }
    }
}

#Preview("Delete account") {
    DeleteAccountView().environment(PreviewData.controller())
}

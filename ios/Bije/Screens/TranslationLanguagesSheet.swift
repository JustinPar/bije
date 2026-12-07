import BijeKit
import SwiftUI

/// « Traduire en… » (spec 2026-11-04-translate-command-design.md, « Traduction privée »): the server's languages, in
/// its order; a touch translates the message into it, for me alone, and closes the sheet.
struct TranslationLanguagesSheet: View {
    /// The list (from memory after the first read).
    let load: @MainActor () async throws -> [TranslationLanguage]
    let onPick: (TranslationLanguage) -> Void

    @State private var languages: [TranslationLanguage] = []
    @State private var failure: String?
    @State private var loading = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if loading && languages.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else if let failure, languages.isEmpty {
                    Text(failure)
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .accessibilityIdentifier("translationLanguages.error")
                } else {
                    ForEach(languages) { language in
                        Button {
                            dismiss()
                            onPick(language)
                        } label: {
                            Text(verbatim: PrivateTranslations.languageTitle(language))
                                .foregroundStyle(Color.primary)
                                .frame(maxWidth: .infinity, minHeight: Theme.Size.minTapTarget, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("translationLanguages.language")
                    }
                }
            }
            .navigationTitle(PrivateTranslations.languagesTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            do {
                languages = try await load()
            } catch {
                failure = PrivateTranslations.errorMessage(for: error, languages: [])
            }
            loading = false
        }
    }
}

import BijeKit
import SwiftUI

/// The local database did not open (#287): the error and « Réessayer », never a silent in-memory store.
struct StoreErrorView: View {
    let failure: StoreOpeningFailure
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Impossible d'ouvrir les données de Bije.", systemImage: "exclamationmark.triangle")
        } description: {
            VStack(spacing: 12) {
                Text("Rien n'a été effacé. Réessaie, ou redémarre l'appareil si l'erreur revient.")
                // Only the SQLite code: the full error (file path, SQL) stays in the private log.
                if let summary = failure.summary {
                    Text(summary)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        } actions: {
            Button("Réessayer", action: retry)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("storeRetry")
        }
    }
}

#Preview("Store error") {
    StoreErrorView(failure: StoreOpeningFailure(description: "SQLite error 26: file is not a database", sqliteCode: 26), retry: {})
}

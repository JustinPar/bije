import BijeKit
import SwiftUI

/// "Ce que tu as raté": private AI summary of the unread messages. Nothing is posted; closing the
/// sheet releases the conversation's read hold (SummaryGate), so the footnote says only « Visible
/// uniquement par toi. ».
struct SummarySheet: View {
    enum Phase: Equatable {
        case loading
        case finished(SummaryOutcome)
    }

    let conversationId: String
    let unreadCount: Int64
    @Environment(LiveSession.self) private var live
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .loading

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    content
                }
                .padding(Theme.Spacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Ce que tu as raté")
            .inlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            VStack(spacing: Theme.Spacing.m) {
                ProgressView().controlSize(.large)
                Text("Résumé de \(unreadCount) messages non lus…").font(.headline)
                Text("Ça peut prendre jusqu'à une minute.").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.Spacing.xl)
        case .finished(.summary(let summary)):
            Label("\(summary.unreadCount) messages non lus", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.Palette.primary)
            Text(Self.markdown(summary.summary))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text("Visible uniquement par toi.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .finished(.aiOffline):
            EmptyStateView(systemImage: "sparkles", title: "L'IA est hors ligne",
                           message: "La messagerie fonctionne, réessaie le résumé plus tard.")
        case .finished(.timedOut):
            EmptyStateView(systemImage: "hourglass", title: "L'IA a mis trop de temps",
                           message: "Le modèle est peut-être en train de démarrer.")
            retryButton
        case .finished(.nothingToSummarize):
            EmptyStateView(systemImage: "checkmark.circle", title: "Rien à résumer", message: "Tu as tout lu.")
        case .finished(.failed(let message)):
            EmptyStateView(systemImage: "exclamationmark.triangle", title: "Résumé impossible", message: message)
            retryButton
        }
    }

    private var retryButton: some View {
        Button("Réessayer") { Task { await load() } }
            .buttonStyle(.borderedProminent)
            .tint(Theme.Palette.primary)   // filled: white text needs BrandPrimary, not the dark accent
            .frame(maxWidth: .infinity)
    }

    private func load() async {
        phase = .loading
        phase = .finished(await live.summarize(conversationId: conversationId))
    }

    /// Markdown from the model (bold, italics, line breaks); falls back to plain text.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

#Preview("Summary") {
    SummarySheet(conversationId: "famille", unreadCount: 14).environment(PreviewData.session())
}

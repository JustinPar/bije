import BijeKit
import GRDB
import SwiftUI

/// The emojis of the long-press menu, for one level: my general list (Réglages), my own list for a
/// conversation, or the list for everyone in a group (admins, Infos). The list shown is the one the
/// level has, or, while it has none, the one that applies instead: editing it creates the level's
/// own list. « Revenir à … » removes the level's list so the next level applies again.
struct QuickReactionsView: View {
    let scope: QuickReactions.Scope
    @Environment(LiveSession.self) private var live
    @State private var state: QuickReactions.EditState?
    @State private var addingEmoji = false
    /// The list as last edited here, shown until the edit is saved (or refused): the rows never snap
    /// back while the request runs. `isOwn`: the level then has its own list (false after a reset).
    @State private var pending: (emojis: [String], isOwn: Bool)?
    /// A request is running; a newer edit waits in `queued` (only the latest is kept).
    @State private var busy = false
    @State private var queued: QuickReactions.Change?
    @State private var error: String?

    var body: some View {
        List {
            if let state {
                Section {
                    ForEach(shown(state), id: \.self) { emoji in
                        Text(emoji)
                            .font(.title)
                            .frame(minHeight: Theme.Size.minTapTarget, alignment: .leading)
                            .accessibilityLabel(emoji)
                    }
                    .onDelete(perform: deleteAction(for: state))
                    .onMove { source, destination in
                        var list = shown(state)
                        list.move(fromOffsets: source, toOffset: destination)
                        save(list)
                    }
                    if shown(state).count < QuickReactions.maxCount {
                        Button { addingEmoji = true } label: { Label("Ajouter un emoji", systemImage: "plus") }
                            .accessibilityIdentifier("quickReactions.add")
                    }
                } header: {
                    Text(header(for: state))
                } footer: {
                    Text(explanation).foregroundStyle(Theme.Palette.secondaryText)
                }

                Section {
                    Button(resetTitle(for: state), role: .destructive) { save(nil) }
                        .disabled(!(pending?.isOwn ?? state.canReset))
                        .accessibilityIdentifier("quickReactions.reset")
                }
            }
        }
        .navigationTitle(title)
        .inlineNavigationTitle()
        #if os(iOS)
        .toolbar { ToolbarItem(placement: .trailingBar) { EditButton() } }
        #endif
        .sheet(isPresented: $addingEmoji) {
            EmojiPickerSheet(title: "Ajouter un emoji") { emoji in
                guard let state else { return }
                save(QuickReactions.adding(emoji, to: shown(state)))
            }
            .macSheet(width: 360, height: 260)
        }
        .errorAlert($error)
        .task(id: scope) {
            let scope = scope
            let observation = ValueObservation.tracking { db in try Queries.quickReactionEditState(db, scope: scope) }
            do {
                for try await value in observation.values(in: live.store.reader) { state = value }
            } catch {}
        }
    }

    // MARK: Wording

    private var title: String {
        switch scope {
        case .mine: "Mes réactions rapides"
        case .mineIn: "Mes réactions"
        case .group: "Réactions du groupe"
        }
    }

    private func header(for state: QuickReactions.EditState) -> String {
        switch (scope, state.own != nil) {
        case (.mine, true): "Ma liste"
        case (.mine, false): "Emojis par défaut"
        case (.mineIn, true): "Ma liste pour cette conversation"
        case (.mineIn, false): "Aucune liste à moi ici · \(applies(state.shown.source))"
        case (.group, true): "Liste du groupe"
        case (.group, false): "Aucune liste du groupe : chacun voit la sienne"
        }
    }

    private func applies(_ source: QuickReactions.Source) -> String {
        switch source {
        case .mineInConversation: "ma liste pour cette conversation s'applique"
        case .group: "la liste du groupe s'applique"
        case .mine: "ma liste générale s'applique"
        case .builtIn: "les emojis par défaut s'appliquent"
        }
    }

    private var explanation: String {
        switch scope {
        case .mine:
            "S'applique à toutes tes conversations, sauf aux groupes dont un admin a choisi une liste et aux conversations où tu as choisi la tienne. Modifier la liste en crée une."
        case .mineIn:
            "Remplace, pour toi seul, la liste du groupe et ta liste générale dans cette conversation. Modifier la liste en crée une."
        case .group:
            "Tous les membres voient ces emojis, sauf ceux qui ont choisi leur propre liste pour ce groupe. Modifier la liste en crée une."
        }
    }

    private func resetTitle(for state: QuickReactions.EditState) -> String {
        if case .group = scope { return "Retirer la liste du groupe" }
        switch state.fallback.source {
        case .group: return "Revenir à la liste du groupe"
        case .mine: return "Revenir à ma liste générale"
        case .builtIn, .mineInConversation: return "Revenir aux emojis par défaut"
        }
    }

    // MARK: Edits

    private func shown(_ state: QuickReactions.EditState) -> [String] {
        pending?.emojis ?? state.shown.emojis
    }

    /// The last emoji cannot be removed: a list is never empty, resetting is the way out.
    private func deleteAction(for state: QuickReactions.EditState) -> ((IndexSet) -> Void)? {
        guard shown(state).count > 1 else { return nil }
        return { offsets in
            var list = shown(state)
            list.remove(atOffsets: offsets)
            save(list)
        }
    }

    /// `nil` removes the level's list. Shown at once; sent now, or after the running request (one
    /// at a time, in order, the latest edit winning). A refused edit shows the stored list again.
    private func save(_ emojis: [String]?) {
        guard let change = QuickReactions.change(emojis), let state else { return }
        switch change {
        case .set(let list): pending = (list, true)
        case .reset: pending = (state.fallback.emojis, false)
        }
        if busy {
            queued = change
        } else {
            send(change)
        }
    }

    private func send(_ change: QuickReactions.Change) {
        busy = true
        let scope = scope
        Task { @MainActor in
            do {
                try await write(change.emojis, scope: scope)
            } catch let failure {
                error = UserFacingError.message(for: failure)
                queued = nil
            }
            if let next = queued {
                queued = nil
                send(next)
                return
            }
            busy = false
            pending = nil
        }
    }

    private func write(_ emojis: [String]?, scope: QuickReactions.Scope) async throws {
        #if DEBUG
        if UITestHooks.usesFixtures {
            try UITestHooks.setQuickReactionsLocally(store: live.store, emojis, scope: scope)
            return
        }
        #endif
        try await live.setQuickReactions(emojis, scope: scope)
    }
}

#Preview("Quick reactions") {
    NavigationStack { QuickReactionsView(scope: .mine) }.environment(PreviewData.session())
}

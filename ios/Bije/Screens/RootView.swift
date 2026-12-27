import BijeKit
import SwiftUI

/// Onboarding until an account runs, then the tabs (iPhone) or the window's columns (Mac), for every account at once
/// (multi-server spec). The screens that need one account get the first one's session here; a conversation, a Bijou
/// or an account's settings run as their own account (`accountScoped`).
struct RootView: View {
    @Environment(AccountManager.self) private var accounts
    /// Absent in previews.
    @Environment(AppNavigator.self) private var navigator: AppNavigator?

    var body: some View {
        if let first = accounts.lives.first {
            // The offline banner is placed by ConversationListView under its navigation bar.
            Group {
                #if os(macOS)
                MacRootView()
                #else
                MainTabView()
                #endif
            }
                .accountScoped(first.account.id)
                // The terms of use, accepted once per account (#3): each account's own, one after the other.
                .modifier(TermsGates())
                .modifier(JoinRouting(navigator: navigator))
        } else if let pending = accounts.pending {
            OnboardingView().environment(pending)
        } else if accounts.loadBlocked || !accounts.accounts.isEmpty {
            // The account list, or every account's token or database, could not be read (a launch before the first
            // unlock, a passing error): nothing was forgotten nor deleted (multi-server rule 2).
            AccountsUnavailableView {
                if accounts.loadBlocked { accounts.retryLoading() } else { accounts.resumeInactive() }
            }
        }
    }
}

/// Every account's terms gate (#3): the first account whose terms are not accepted gets the sheet, then the next one.
/// One sheet whatever the number of accounts (no view whose type changes with it).
private struct TermsGates: ViewModifier {
    @Environment(AccountManager.self) private var accounts
    /// Accounts whose terms are not accepted yet, as their settings say.
    @State private var unaccepted: Set<String> = []

    private struct Pending: Identifiable, Equatable {
        let id: String
    }

    private var current: Pending? {
        accounts.lives.first { unaccepted.contains($0.account.id) }.map { Pending(id: $0.account.id) }
    }

    func body(content: Content) -> some View {
        content
            .background {
                ForEach(accounts.lives.map { TermsWatch(accountId: $0.account.id, live: $0.live) }) { watch in
                    Color.clear
                        .task(id: ObjectIdentifier(watch.live)) {
                            for await accepted in TermsGate.acceptance(of: watch.live) {
                                if accepted { unaccepted.remove(watch.accountId) } else { unaccepted.insert(watch.accountId) }
                            }
                        }
                }
            }
            .sheet(item: Binding(get: { current }, set: { _ in })) { pending in
                if let live = accounts.live(for: pending.id) {
                    TermsSheet(live: live,
                               serverName: accounts.hasSeveralAccounts ? accounts.account(id: pending.id)?.serverName : nil)
                        .interactiveDismissDisabled()
                        .macSheet(width: 440, height: 440)
                }
            }
    }
}

private struct TermsWatch: Identifiable {
    let accountId: String
    let live: LiveSession
    var id: String { accountId }
}

/// No account can run: the list or the sessions could not be read. Nothing was deleted; « Réessayer ».
private struct AccountsUnavailableView: View {
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Impossible d'ouvrir les données de Bije.", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Rien n'a été effacé. Réessaie, ou redémarre l'appareil si l'erreur revient.")
        } actions: {
            Button("Réessayer", action: retry)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("accountsRetry")
        }
    }
}

/// « Rejoindre » for an invitation link of a server I have no account on, and « Tu as déjà un compte sur … ».
private struct JoinRouting: ViewModifier {
    let navigator: AppNavigator?

    func body(content: Content) -> some View {
        if let navigator {
            @Bindable var bindable = navigator
            content
                .sheet(item: $bindable.pendingJoin) { join in
                    JoinServerView(link: join.link, serverURL: join.serverURL)
                        .macSheet(width: 440, height: 640)
                }
                .alert("Tu as déjà un compte sur \(navigator.alreadyMember ?? "ce serveur")",
                       isPresented: Binding(get: { navigator.alreadyMember != nil },
                                            set: { if !$0 { navigator.alreadyMember = nil } })) {
                    Button("OK") { navigator.alreadyMember = nil }
                }
        } else {
            content
        }
    }
}

#Preview("Root, signed in") {
    RootView().environment(PreviewData.accounts()).environment(AppNavigator())
}

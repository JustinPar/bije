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
                // The terms of use, accepted once per account (#3): each account's own.
                .modifier(TermsGates(lives: accounts.lives.map { $0.live }))
                .modifier(JoinRouting(navigator: navigator))
        } else if let pending = accounts.pending {
            OnboardingView().environment(pending)
        }
    }
}

/// Each account's terms gate (#3), one after the other.
private struct TermsGates: ViewModifier {
    let lives: [LiveSession]

    func body(content: Content) -> some View {
        lives.reduce(AnyView(content)) { view, live in AnyView(view.modifier(TermsGate(live: live))) }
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

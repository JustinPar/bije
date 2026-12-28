#if os(iOS)
import BijeKit
import SwiftUI

/// The iPhone's home: « Discussions », « Bijoux » (badge: invitations without an answer) and « Réglages », each tab
/// with its own navigation stack.
struct MainTabView: View {
    @Environment(AccountManager.self) private var accounts
    @Environment(AppNavigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        TabView(selection: $navigator.section) {
            ConversationListView()
                .tabItem { Label("Discussions", systemImage: "bubble.left.and.bubble.right") }
                .tag(RootSection.conversations)
            BijouxTab()
                .tabItem { Label("Bijoux", systemImage: "calendar") }
                .badge(accounts.lives.reduce(0) { $0 + $1.live.bijouBadge })
                .tag(RootSection.bijoux)
            SettingsView(inSheet: false)
                .tabItem { Label("Réglages", systemImage: "gearshape") }
                .tag(RootSection.settings)
        }
        // A notification tap: its tab first, whose list then opens it.
        .onChange(of: navigator.pendingConversationId, initial: true) { _, id in
            if id != nil { navigator.section = .conversations }
        }
        .onChange(of: navigator.pendingBijouId, initial: true) { _, id in
            if id != nil { navigator.section = .bijoux }
        }
    }
}

/// The Bijoux tab: the list, which pushes a Bijou's page.
private struct BijouxTab: View {
    @Environment(AppNavigator.self) private var navigator
    @Environment(AccountManager.self) private var accounts
    @State private var path: [BijouRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            BijouxListView(onOpen: { path = [$0] })
                .navigationDestination(for: BijouRoute.self) { route in
                    BijouView(bijouId: route.bijouId).id(route).accountScoped(route.accountId)
                }
        }
        // An account gone: its Bijou closes (multi-server rule 13).
        .onChange(of: accounts.accountIds) { _, ids in
            path.removeAll { !ids.contains($0.accountId) }
        }
        .onChange(of: navigator.pendingBijouId, initial: true) { _, id in
            guard let id else { return }
            let accountId = navigator.pendingAccountId ?? accounts.lives.first?.account.id
            navigator.pendingBijouId = nil
            navigator.pendingAccountId = nil
            if let accountId { path = [BijouRoute(accountId: accountId, bijouId: id)] }
        }
    }
}

#Preview("Tabs") {
    MainTabView()
        .environment(PreviewData.accounts())
        .environment(AppNavigator())
}
#endif

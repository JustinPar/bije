#if os(iOS)
import BijeKit
import SwiftUI

/// The iPhone's home: « Discussions », « Bijoux » (badge: invitations without an answer) and « Réglages », each tab
/// with its own navigation stack.
struct MainTabView: View {
    @Environment(LiveSession.self) private var live
    @Environment(AppNavigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        TabView(selection: $navigator.section) {
            ConversationListView()
                .tabItem { Label("Discussions", systemImage: "bubble.left.and.bubble.right") }
                .tag(RootSection.conversations)
            BijouxTab()
                .tabItem { Label("Bijoux", systemImage: "calendar") }
                .badge(live.bijouBadge)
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
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            BijouxListView(onOpen: { path = [$0] })
                .navigationDestination(for: String.self) { BijouView(bijouId: $0).id($0) }
        }
        .onChange(of: navigator.pendingBijouId, initial: true) { _, id in
            guard let id else { return }
            navigator.pendingBijouId = nil
            path = [id]
        }
    }
}

#Preview("Tabs") {
    MainTabView()
        .environment(PreviewData.session())
        .environment(AppNavigator())
}
#endif

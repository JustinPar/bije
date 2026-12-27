#if os(macOS)
import BijeKit
import SwiftUI

/// The Mac's window: the sidebar, with its column of icons on its leading edge (Discussions, Bijoux, and Réglages at
/// the bottom) beside the list of that section, then the selected conversation or Bijou on the right. The rail lives
/// in the sidebar's own surface, under the window's buttons (a rail outside it made a window inside the window on
/// macOS 26). The conversation list is the iPhone's (`ConversationListView`), driving a selection instead of a
/// navigation stack.
struct MacRootView: View {
    @Environment(AccountManager.self) private var accounts
    @Environment(AppNavigator.self) private var navigator
    @State private var selection: ConversationRoute?
    @State private var bijouSelection: BijouRoute?
    @State private var showSettings = false

    var body: some View {
        splitView
        .sheet(isPresented: $showSettings) { SettingsView().macSheet() }
        // The app menu, « Profil et réglages… » (⌘,).
        .onChange(of: navigator.settingsRequest) { showSettings = true }
        // « Réglages » is a sheet here, never a sidebar (`-BijeUITestSection settings`).
        .onChange(of: navigator.section, initial: true) { _, section in
            guard section == .settings else { return }
            navigator.section = .conversations
            showSettings = true
        }
        // A notification tap: its section shows, and its list opens it.
        .onChange(of: navigator.pendingConversationId, initial: true) { _, id in
            guard id != nil else { return }
            showSettings = false
            navigator.section = .conversations
        }
        .onChange(of: navigator.pendingBijouId, initial: true) { _, id in
            guard let id else { return }
            let accountId = navigator.pendingAccountId ?? accounts.lives.first?.account.id
            navigator.pendingBijouId = nil
            navigator.pendingAccountId = nil
            showSettings = false
            navigator.section = .bijoux
            if let accountId { bijouSelection = BijouRoute(accountId: accountId, bijouId: id) }
        }
        // An account gone: its conversation and its Bijou close (multi-server rule 13).
        .onChange(of: accounts.accountIds) { _, ids in
            if let route = selection, !ids.contains(route.accountId) { selection = nil }
            if let route = bijouSelection, !ids.contains(route.accountId) { bijouSelection = nil }
        }
        // The « Conversations » menu from the Bijoux: back to the conversations first. Their list takes ⌘1 to ⌘9
        // and ⌃⇥ once shown; ⌘F is asked again once it is there (its search field must exist).
        .onChange(of: navigator.positionRequest) { _, request in
            if request != nil { navigator.section = .conversations }
        }
        .onChange(of: navigator.stepRequest) { _, request in
            if request != nil { navigator.section = .conversations }
        }
        .onChange(of: navigator.searchRequest) {
            guard navigator.section != .conversations else { return }
            navigator.section = .conversations
            Task {
                try? await Task.sleep(for: .milliseconds(150))
                navigator.searchRequest += 1
            }
        }
    }

    private var splitView: some View {
        NavigationSplitView {
            HStack(spacing: 0) {
                MacSectionRail(section: navigator.section,
                               bijouBadge: accounts.lives.reduce(0) { $0 + $1.live.bijouBadge },
                               select: { navigator.section = $0 }, openSettings: { showSettings = true })
                Group {
                    switch navigator.section {
                    case .bijoux:
                        BijouxListView(onOpen: { bijouSelection = $0 }, selected: bijouSelection)
                    default:
                        ConversationListView(selection: $selection)
                    }
                }
                .frame(maxWidth: .infinity)
                // The list's background stops under the window's buttons instead of bleeding into the title bar.
                .clipped()
            }
            .navigationSplitViewColumnWidth(min: 260 + MacSectionRail.width, ideal: 320 + MacSectionRail.width,
                                            max: 440 + MacSectionRail.width)
        } detail: {
            switch navigator.section {
            case .bijoux:
                if let route = bijouSelection {
                    NavigationStack {
                        BijouView(bijouId: route.bijouId, onClose: { bijouSelection = nil }).id(route)
                    }
                    .accountScoped(route.accountId)
                } else {
                    EmptyStateView(systemImage: "calendar", title: "Choisis un Bijou", message: "Il s'ouvrira ici.")
                }
            default:
                conversationDetail
            }
        }
        .onSearchEscape { hasConversation in
            // Cleared, then back to the message being written; with no conversation open, out of the field.
            navigator.clearSearchRequest += 1
            if hasConversation { navigator.composerFocusRequest += 1 }
            return hasConversation
        } hasConversation: { navigator.section == .conversations && selection != nil }
    }

    @ViewBuilder private var conversationDetail: some View {
        if let route = selection {
            NavigationStack {
                // Its own identity per conversation, like the iPhone's stack (state never leaks), as its account.
                ConversationScreen(route: route)
            }
            .environment(\.closeConversation) { selection = nil }
        } else {
            EmptyStateView(systemImage: "bubble.left.and.bubble.right", title: "Choisis une conversation",
                           message: "Elle s'ouvrira ici.")
        }
    }
}

/// The column of icons on the sidebar's leading edge, like WhatsApp on a computer.
private struct MacSectionRail: View {
    let section: RootSection
    let bijouBadge: Int
    let select: (RootSection) -> Void
    let openSettings: () -> Void

    static let width: CGFloat = 56

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            item(.conversations, systemImage: "bubble.left.and.bubble.right", label: "Discussions", id: "conversations")
            item(.bijoux, systemImage: "calendar", label: "Bijoux", id: "bijoux", badge: bijouBadge)
            Spacer()
            RailButton(systemImage: "gearshape", label: "Réglages", help: "Profil et réglages (⌘,)", selected: false,
                       badge: 0, action: openSettings)
                .accessibilityIdentifier("rail.settings")
        }
        .padding(.vertical, Theme.Spacing.m)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
    }

    private func item(_ target: RootSection, systemImage: String, label: String, id: String,
                      badge: Int = 0) -> some View {
        RailButton(systemImage: systemImage, label: label, help: label, selected: section == target, badge: badge) {
            select(target)
        }
        .accessibilityIdentifier("rail.\(id)")
    }
}

private struct RailButton: View {
    let systemImage: String
    let label: String
    let help: String
    let selected: Bool
    let badge: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.Palette.accent : Theme.Palette.secondaryText)
                .frame(width: 40, height: 36)
                .background(selected ? Theme.Palette.accent.opacity(Theme.Palette.tagTintOpacity) : .clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    // Red like the system's badges (the iPhone's tab, the Dock).
                    if badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)")
                            .font(Theme.Typography.badge)
                            .foregroundStyle(Theme.Palette.onBrand)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Color.red, in: Capsule())
                            .offset(x: 6, y: -5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(label)
        .accessibilityValue(badge > 0 ? "\(badge) sans réponse" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif

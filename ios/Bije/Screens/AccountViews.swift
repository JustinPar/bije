import BijeKit
import SwiftUI

/// A conversation of one account (multi-server): what the iPhone's stack pushes and the Mac's sidebar selects.
struct ConversationRoute: Hashable {
    var accountId: String
    var conversationId: String
}

/// The screens below run as one account: its session, its controller (logout, account deletion), its media server.
/// Never another account's (multi-server rule 13): without that account's session (logged out meanwhile) the screen
/// says « Ce compte n'est plus connecté. » and does nothing.
struct AccountScoped: ViewModifier {
    let accountId: String?
    @Environment(AccountManager.self) private var accounts: AccountManager?

    func body(content: Content) -> some View {
        if let accountId, let accounts {
            if let live = accounts.live(for: accountId), let controller = accounts.controllers[accountId] {
                content
                    .environment(live)
                    .environment(controller)
                    .environment(\.mediaBaseURL, live.serverURL)
                    .environment(\.accountId, accountId)
            } else {
                AccountGoneView()
            }
        } else {
            content
        }
    }
}

/// A screen of an account that is no longer connected.
struct AccountGoneView: View {
    static let text = "Ce compte n'est plus connecté."

    var body: some View {
        ContentUnavailableView(Self.text, systemImage: "person.crop.circle.badge.xmark")
            .accessibilityIdentifier("account.gone")
    }
}

extension View {
    func accountScoped(_ accountId: String?) -> some View {
        modifier(AccountScoped(accountId: accountId))
    }
}

/// « Sur quel serveur ? »: the first step of a new conversation, group or Bijou with the filter on « Tous » (the
/// last used account first, « DERNIER UTILISÉ »). The group and its messages stay on the server chosen.
struct ServerPickerView: View {
    let title: String
    let onPick: (String) -> Void
    var onCancel: (() -> Void)?
    @Environment(AccountManager.self) private var accounts

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let ordered = accounts.list.byLastUse
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, account in
                        Button { onPick(account.id) } label: {
                            HStack(spacing: Theme.Spacing.m) {
                                if let badge = accounts.badges[account.id] { ServerBadgeView(badge: badge, size: 32) }
                                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                    Text(account.serverName).font(Theme.Typography.listTitle).foregroundStyle(Color.primary)
                                    if let name = account.displayName {
                                        Text("Moi : \(name)").font(.caption).foregroundStyle(Theme.Palette.secondaryText)
                                    }
                                }
                                Spacer()
                                if index == 0 && account.lastUsedAt != nil {
                                    Text("DERNIER UTILISÉ")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Theme.Palette.secondaryText)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("serverPicker.\(account.id)")
                    }
                } footer: {
                    Text("Le groupe et ses messages resteront sur ce serveur.")
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
            }
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if let onCancel {
                    ToolbarItem(placement: .cancellationAction) { Button("Annuler", action: onCancel) }
                }
            }
        }
    }
}

/// A sheet that needs an account: the one given (the filter's, or the only one), else « Sur quel serveur ? » first.
struct AccountChoiceSheet<Content: View>: View {
    let initialAccountId: String?
    let title: String
    @ViewBuilder let content: (String) -> Content
    @Environment(AccountManager.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: String?

    var body: some View {
        if let accountId = chosen ?? initialAccountId {
            content(accountId)
                .accountScoped(accountId)
        } else {
            ServerPickerView(title: title, onPick: { accountId in
                // Chosen in « Sur quel serveur ? »: it heads the list next time.
                accounts.markUsed(accountId: accountId)
                chosen = accountId
            }, onCancel: { dismiss() })
        }
    }
}

/// The filters at the top of the list, with two accounts or more: « Tous », then each server (badge, short name, its
/// number of unread conversations).
struct AccountFilterBar: View {
    @Binding var filter: AccountFilter
    let unread: [String: Int]
    @Environment(AccountManager.self) private var accounts

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.s) {
                chip(selected: filter == .all, id: "all", action: { filter = .all }) {
                    Text("Tous").font(.subheadline.weight(.semibold))
                }
                ForEach(accounts.accounts) { account in
                    if let badge = accounts.badges[account.id] {
                        chip(selected: filter == .account(account.id), id: account.id,
                             action: { filter = .account(account.id) }) {
                            HStack(spacing: Theme.Spacing.xs) {
                                ServerBadgeView(badge: badge, size: 18)
                                Text(badge.shortName).font(.subheadline.weight(.semibold)).lineLimit(1)
                                if let count = unread[account.id], count > 0 {
                                    Text("\(count)")
                                        .font(Theme.Typography.badge)
                                        .foregroundStyle(Theme.Palette.onBrand)
                                        .padding(.horizontal, 5)
                                        .frame(minWidth: 18, minHeight: 18)
                                        .background(Theme.Palette.primary, in: Capsule())
                                        .accessibilityLabel("\(count) non lues")
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.vertical, Theme.Spacing.xs)
        }
    }

    private func chip<Label: View>(selected: Bool, id: String, action: @escaping () -> Void,
                                   @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            label()
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.xs + 2)
                .foregroundStyle(selected ? Theme.Palette.onBrand : Color.primary)
                .background(selected ? Theme.Palette.primary : Theme.Palette.placeholder, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("filter.\(id)")
    }
}

import BijeKit
import SwiftUI

/// Who answered what (the detail page's counters): « Je participe », « Peut-être », « Sans réponse », then « Non »,
/// which the counters leave out. An organizer uninvites from here (#271): swipe on the iPhone, right click on the Mac.
struct BijouPeopleSheet: View {
    let bijou: BijouDTO
    let users: [String: UserRecord]
    @Environment(LiveSession.self) private var live
    @Environment(\.dismiss) private var dismiss
    /// Someone who said « Je participe » or « Peut-être », asked about first (they will be told).
    @State private var confirming: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(BijouRules.peopleSections(bijou.responses)) { section in
                    Section {
                        ForEach(section.userIds, id: \.self) { id in
                            HStack(spacing: Theme.Spacing.m) {
                                AvatarView(user: users[id], size: Theme.Size.headerAvatar)
                                Text(users[id]?.displayName ?? "Quelqu'un")
                                if BijouRules.isOrganizer(bijou, me: id) {
                                    Spacer()
                                    Text("Organisateur")
                                        .font(.caption)
                                        .foregroundStyle(Theme.Palette.secondaryText)
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .modifier(UninviteActions(enabled: canUninvite(id)) { uninvite(id, status: section.status) })
                        }
                    } header: {
                        Text("\(section.title) · \(section.userIds.count)")
                    }
                }
            }
            .navigationTitle("Réponses")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
            // An alert, not a dialog: from a half-height sheet the dialog floated over the page as a popover.
            .alert(confirming.map { BijouRules.uninviteQuestion(name: name($0)) } ?? "",
                   isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                   presenting: confirming) { id in
                Button("Annuler", role: .cancel) {}
                Button("Désinviter", role: .destructive) { send(id) }
            } message: { id in
                Text(BijouRules.uninviteWarning(name: name(id)))
            }
            .errorAlert($error)
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        // Opaque: the banner's colours showed through the glass at medium height.
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        #endif
    }

    private func name(_ id: String) -> String { users[id]?.displayName ?? "Quelqu'un" }

    private func canUninvite(_ id: String) -> Bool { BijouRules.canUninvite(bijou, userId: id, me: live.me, now: live.now()) }

    private func uninvite(_ id: String, status: BijouStatus) {
        if BijouRules.uninviteNeedsConfirmation(status) { confirming = id } else { send(id) }
    }

    /// The page's observation redraws the list (private: the row goes; public: it moves to « Non »).
    private func send(_ id: String) {
        let bijouId = bijou.id
        run(reportingTo: $error) { try await live.uninvite(bijouId, userId: id) }
    }
}

/// « Désinviter »: swipe on the iPhone, right click on the Mac; nothing on rows that cannot be uninvited.
private struct UninviteActions: ViewModifier {
    let enabled: Bool
    let action: () -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            #if os(macOS)
            content.contextMenu {
                Button("Désinviter", systemImage: "person.badge.minus", role: .destructive, action: action)
            }
            #else
            content.swipeActions {
                // Red even though the row stays until the answer (the app's tint is blue).
                Button("Désinviter", role: .destructive, action: action).tint(.red)
            }
            #endif
        } else {
            content
        }
    }
}

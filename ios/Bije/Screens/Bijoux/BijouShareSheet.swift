import BijeKit
import GRDB
import SwiftUI

/// « Partager dans… » (spec, « La carte dans une conversation »): my conversations but this Bijou's discussion; the
/// card is posted in the one chosen, which then opens. « Inviter tous les membres de <nom> » is on for an
/// organizer, off for a guest who may invite, absent for a public Bijou (`BijouRules.inviteAllDefault`).
struct BijouShareSheet: View {
    let bijou: BijouDTO
    /// The card just posted (its conversation then opens on it).
    var onShared: (MessageDTO) -> Void = { _ in }

    @Environment(LiveSession.self) private var live
    @Environment(\.dismiss) private var dismiss
    @State private var items: [ConversationListItem] = []
    @State private var selectedId: String?
    @State private var inviteMembers = false
    /// One per chosen conversation: a retry is the same share.
    @State private var clientId = BijouForm.newClientId()
    @State private var sending = false
    @State private var error: String?

    private var inviteDefault: Bool? { BijouRules.inviteAllDefault(bijou, me: live.me, now: live.now()) }
    private var selected: ConversationListItem? { items.first { $0.id == selectedId } }

    var body: some View {
        NavigationStack {
            List(items) { item in
                Button { select(item) } label: {
                    HStack(spacing: Theme.Spacing.m) {
                        AvatarView(kind: item.isGroup ? .group : .person(name: item.title), mediaId: item.avatarMediaId,
                                   emoji: item.avatarEmoji, size: 40)
                        HStack(spacing: Theme.Spacing.xs) {
                            if let glyph = item.kind.systemImage {
                                Image(systemName: glyph)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(Theme.Palette.secondaryText)
                                    .accessibilityHidden(true)
                            }
                            Text(item.title).foregroundStyle(Color.primary).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: item.id == selectedId ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(item.id == selectedId ? AnyShapeStyle(Theme.Palette.primary)
                                                                   : AnyShapeStyle(Theme.Palette.secondaryText.opacity(0.6)))
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: Theme.Size.minTapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(sending)
                .accessibilityAddTraits(item.id == selectedId ? .isSelected : [])
                .accessibilityIdentifier("bijouShare.conversation.\(item.title)")
            }
            .overlay {
                if items.isEmpty {
                    EmptyStateView(systemImage: "bubble.left.and.bubble.right", title: "Aucune conversation",
                                   message: "Crée d'abord une conversation pour y partager ce Bijou.")
                }
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .navigationTitle("Partager dans…")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() }.disabled(sending) }
            }
            .errorAlert($error)
        }
        .task {
            inviteMembers = inviteDefault ?? false
            let me = live.me
            let discussion = bijou.conversationId
            let observation = ValueObservation.tracking { db in
                try Queries.conversationList(db, me: me).filter { $0.id != discussion }
            }
            do {
                for try await value in observation.values(in: live.store.reader) { items = value }
            } catch {}
        }
    }

    private var bottomBar: some View {
        VStack(spacing: Theme.Spacing.m) {
            if let selected, inviteDefault != nil {
                Toggle("Inviter tous les membres de \(selected.title)", isOn: $inviteMembers)
                    .font(.subheadline)
                    .disabled(sending)
                    .accessibilityIdentifier("bijouShare.inviteAll")
            }
            Button(action: share) {
                HStack(spacing: Theme.Spacing.s) {
                    if sending { ProgressView().controlSize(.small).tint(Theme.Palette.onBrand) }
                    Text("Partager")
                }
                .font(.headline)
                .foregroundStyle(Theme.Palette.onBrand)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Theme.Palette.primary.opacity(selected == nil ? 0.4 : 1),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(selected == nil || sending)
            .accessibilityIdentifier("bijouShare.send")
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.m)
        .padding(.bottom, Theme.Spacing.m)
        .background(.bar)
    }

    private func select(_ item: ConversationListItem) {
        guard item.id != selectedId else { return }
        selectedId = item.id
        clientId = BijouForm.newClientId()
    }

    private func share() {
        guard let target = selectedId, !sending else { return }
        sending = true
        let invite = inviteDefault != nil && inviteMembers
        let clientId = clientId
        Task {
            defer { sending = false }
            do {
                let card = try await live.shareBijou(bijou.id, to: target, inviteMembers: invite, clientId: clientId)
                dismiss()
                onShared(card)
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }
}

/// « ＋ Inviter » (the page) and « Inviter au Bijou » (its discussion's Infos): my groups (« Conversations », #248,
/// not this Bijou's discussion), then people to check, those already invited or answering left out, 200 per call
/// (`LiveSession.invite`).
struct BijouInviteSheet: View {
    let bijou: BijouDTO

    @Environment(LiveSession.self) private var live
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var groupCandidates: [BijouInviteGroups.Candidate] = []
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        let excluded = Set(bijou.responses.map(\.userId) + [live.me])
        NavigationStack {
            List {
                BijouGroupPickerSection(candidates: groupCandidates, selected: $selected, excluded: excluded,
                                        skipped: [bijou.conversationId], disabled: sending,
                                        identifierPrefix: "bijouInvite.group")
                Section {
                    MemberPickerList(selected: $selected, excluded: excluded, disabled: sending,
                                     identifierPrefix: "bijouInvite.user")
                } header: {
                    Text("Personnes")
                } footer: {
                    Text("Ils reçoivent une invitation et répondent quand ils veulent.")
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
            }
            .bijouInviteGroups($groupCandidates)
            .navigationTitle("Inviter au Bijou")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() }.disabled(sending) }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(selected.isEmpty ? "Inviter" : "Inviter (\(selected.count))", action: invite)
                            .fontWeight(.semibold)
                            .disabled(selected.isEmpty)
                            .accessibilityIdentifier("bijouInvite.send")
                    }
                }
            }
            .errorAlert($error)
        }
    }

    private func invite() {
        let ids = selected.sorted()
        sending = true
        Task {
            defer { sending = false }
            do {
                try await live.invite(bijou.id, userIds: ids)
                dismiss()
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }
}

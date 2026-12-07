import BijeKit
import SwiftUI

/// « Réactions »: who reacted to a message with what (WhatsApp style). A filter row (« Toutes 5 ·
/// 👍 3 · ❤️ 2 »), then avatar, name and emoji per reaction, mine first: touching one of mine
/// removes it. Closes itself once the message has no reaction left. Opened by a long press on a reaction
/// capsule (a tap reacts like it), by « +N », and on the Mac by « Voir qui a réagi » in the right-click menu.
struct ReactionsSheet: View {
    /// The message's current reactions (live: removing one updates the list).
    let reactions: [ReactionSummary]
    let me: String
    /// Removes my reaction with this emoji.
    let onRemove: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    /// nil: « Toutes ».
    @State private var selected: String?

    private var filters: [ReactionDetails.Filter] { ReactionDetails.filters(reactions) }
    private var entries: [ReactionDetails.Entry] {
        ReactionDetails.entries(reactions, me: me, emoji: selected)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(entries) { entry in row(entry) }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .top, spacing: 0) {
                filterBar.background(.bar)
            }
            .navigationTitle("Réactions")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: reactions.map(\.emoji)) { _, emojis in
            if emojis.isEmpty { dismiss() }
            // The filtered emoji is gone (my only one removed): back to « Toutes ».
            if let selected, !emojis.contains(selected) { self.selected = nil }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(filters) { filter in
                    let isSelected = filter.emoji == selected
                    Button { selected = filter.emoji } label: {
                        Text(filter.label)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Theme.Palette.primary : Color.primary)
                            .padding(.horizontal, Theme.Spacing.m)
                            .frame(minHeight: 34)
                            .background(isSelected ? Theme.Palette.primary.opacity(Theme.Palette.tagTintOpacity)
                                                   : Theme.Palette.bubbleIncoming,
                                        in: Capsule())
                            .frame(minHeight: Theme.Size.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(filter.emoji == nil ? "Toutes, \(filter.count)" : "\(filter.emoji ?? "") \(filter.count)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("reactions.filter")
                }
            }
            .padding(.horizontal, Theme.Spacing.l)
        }
    }

    @ViewBuilder private func row(_ entry: ReactionDetails.Entry) -> some View {
        let user = entry.user
        // The user is resolved from the store (members past and present); unknown only if never synced.
        let name = entry.isMine ? "Toi" : (entry.name ?? "Ancien membre")
        let content = HStack(spacing: Theme.Spacing.m) {
            AvatarView(user: user, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.body)
                if entry.isMine {
                    Text("Touche pour retirer").font(.footnote).foregroundStyle(Theme.Palette.secondaryText)
                }
            }
            Spacer()
            Text(entry.emoji).font(.title2)
        }
        .frame(minHeight: Theme.Size.minTapTarget)
        .contentShape(Rectangle())
        if entry.isMine {
            Button { onRemove(entry.emoji) } label: { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Toi, \(entry.emoji)")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Touche pour retirer ta réaction.")
                .accessibilityIdentifier("reactions.mine")
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(name), \(entry.emoji)")
                .accessibilityIdentifier("reactions.entry")
        }
    }
}

#Preview("Réactions") {
    ReactionsSheet(reactions: [
        ReactionSummary(emoji: "👍", reactors: [Reactor(userId: "me", reactedAt: .now),
                                               Reactor(userId: "lea", reactedAt: .now)], includesMe: true),
        ReactionSummary(emoji: "❤️", reactors: [Reactor(userId: "tom", reactedAt: .now)], includesMe: false),
    ], me: "me") { _ in }
}

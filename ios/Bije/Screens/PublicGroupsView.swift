import BijeKit
import SwiftUI

/// « Groupes publics » (#15): every public group of the server, read online when the screen opens
/// (they are not kept on the device). « Rejoindre » joins and opens the group, « Ouvrir » one I am in.
/// Each group says how alive it is; the ones new since my last visit come first, tagged « Nouveau », and the
/// list loaded records the visit (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md).
struct PublicGroupsView: View {
    @Environment(LiveSession.self) private var live
    /// Opens a conversation, the sheet closed (same path as a creation).
    let onOpen: (String) -> Void

    /// nil while loading.
    @State private var groups: [PublicConversationDTO]?
    /// The groups that were new when the list loaded: still tagged « Nouveau » after a reload, once the visit
    /// is recorded, until the list closes.
    @State private var newIds: Set<String> = []
    @State private var failed = false
    /// The group being joined: its button gives way to a spinner, the others wait.
    @State private var joining: String?
    @State private var error: String?

    var body: some View {
        content
            .navigationTitle("Groupes publics")
            .inlineNavigationTitle()
            .errorAlert($error)
            .task { await load() }
    }

    @ViewBuilder private var content: some View {
        if let groups {
            List(groups) { row($0) }
                .overlay {
                    if groups.isEmpty {
                        EmptyStateView(systemImage: "number", title: "Aucun groupe public",
                                       message: "Crée un groupe et rends-le public : tout le monde pourra le rejoindre.")
                    }
                }
                .refreshable { await load() }
        } else if failed {
            ContentUnavailableView {
                Label("Impossible de charger les groupes publics.", systemImage: "exclamationmark.triangle")
            } actions: {
                Button("Réessayer") { Task { await load() } }
                    .accessibilityIdentifier("public.retry")
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ group: PublicConversationDTO) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            HStack(spacing: Theme.Spacing.m) {
                AvatarView(kind: .group, mediaId: group.avatarMediaId, emoji: group.avatarEmoji, size: 44)
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    HStack(spacing: Theme.Spacing.xs) {
                        Text(group.title).font(Theme.Typography.listTitle).lineLimit(1)
                            .accessibilityLabel("\(group.title), \(ConversationKind.publicGroup.accessibilityLabel)")
                        if group.isNew || newIds.contains(group.id) { NewTag() }
                    }
                    if let description = group.description {
                        Text(verbatim: description)
                            .font(Theme.Typography.listPreview)
                            .foregroundStyle(Theme.Palette.secondaryText)
                            .lineLimit(2)
                    }
                    Text(PublicGroupActivity.details(memberCount: group.memberCount, messagesPerMonth: group.messagesPerMonth,
                                                     lastMessageAt: group.lastMessageAt))
                        .font(Theme.Typography.listTime)
                        .foregroundStyle(Theme.Palette.secondaryText)
                    // Absent from a server older than the activity.
                    if let perMonth = group.messagesPerMonth {
                        HStack(spacing: Theme.Spacing.s) {
                            if group.lastMessageAt != nil {
                                ActivityBars(heights: PublicGroupActivity.activityBars(group.activity ?? []))
                            }
                            Text(PublicGroupActivity.activityText(messagesPerMonth: perMonth, lastMessageAt: group.lastMessageAt))
                                .font(Theme.Typography.listTime)
                                .foregroundStyle(Theme.Palette.secondaryText)
                        }
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Theme.Spacing.s)
            action(group)
        }
        .frame(minHeight: Theme.Size.minTapTarget)
    }

    /// One control per row, styled, so a tap elsewhere in the row does nothing.
    @ViewBuilder private func action(_ group: PublicConversationDTO) -> some View {
        if joining == group.id {
            ProgressView()
        } else if group.isMember {
            Button("Ouvrir") { onOpen(group.id) }
                .buttonStyle(.bordered)
                .disabled(joining != nil)
                .accessibilityIdentifier("public.open.\(group.id)")
        } else {
            Button("Rejoindre") { join(group) }
                .buttonStyle(.borderedProminent)
                .disabled(joining != nil)
                .accessibilityIdentifier("public.join.\(group.id)")
        }
    }

    private func load() async {
        failed = false
        do {
            let loaded = try await fetch()
            groups = loaded.conversations
            newIds.formUnion(loaded.conversations.filter(\.isNew).map(\.id))
            markSeen(listedAt: loaded.listedAt)
        } catch is CancellationError {
            return
        } catch {
            // Offline, or a server older than public groups: the same message, and « Réessayer ».
            if groups == nil { failed = true }
        }
    }

    private func fetch() async throws -> PublicConversationsResponse {
        #if DEBUG
        if UITestHooks.usesFixtures {
            guard UITestHooks.publicGroupsFixtures else { throw URLError(.notConnectedToInternet) }
            return PublicConversationsResponse(conversations: UITestHooks.publicGroupsFixture)
        }
        #endif
        return try await live.publicGroups()
    }

    /// The list has loaded: the visit is recorded as of the list's `listedAt` (a group made public after it
    /// stays new) and the dot on the « Groupes publics » button goes out.
    private func markSeen(listedAt: String?) {
        #if DEBUG
        if UITestHooks.usesFixtures {
            UITestHooks.publicGroupsDot.isShown = false
            return
        }
        #endif
        live.markPublicGroupsSeen(listedAt: listedAt)
    }

    private func join(_ group: PublicConversationDTO) {
        joining = group.id
        Task { @MainActor in
            defer { joining = nil }
            do {
                onOpen(try await live.joinPublicGroup(id: group.id))
            } catch {
                self.error = UserFacingError.joinMessage(for: error)
                // It may have become private or been emptied: show the list as it is now.
                await load()
            }
        }
    }
}

/// A group's messages of each of the last weeks, the oldest first: bars on a common baseline, as high as their
/// share of the busiest week; an empty week is a stub. Decorative: the text next to it says it.
private struct ActivityBars: View {
    let heights: [Double]

    private static let barWidth: CGFloat = 3
    private static let maxHeight: CGFloat = 14
    private static let stubHeight: CGFloat = 1.5

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(heights.indices, id: \.self) { index in
                let height = heights[index]
                Rectangle()
                    .fill(height > 0 ? Theme.Palette.primary : Theme.Palette.secondaryText.opacity(0.4))
                    .frame(width: Self.barWidth, height: height > 0 ? CGFloat(height) * Self.maxHeight : Self.stubHeight)
            }
        }
        .frame(height: Self.maxHeight, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

#Preview("Public groups") {
    NavigationStack { PublicGroupsView { _ in } }.environment(PreviewData.session())
}

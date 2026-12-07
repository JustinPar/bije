import BijeKit
import GRDB
import SwiftUI

/// « Conversations » above the people in the choice of a Bijou's guests (#248): one row per group of mine with
/// someone to check (`BijouInviteGroups`), its photo, name and « N membres »; a tap checks all those people in the
/// same selection as the people below, a second one unchecks them. Nothing at all when no group is offered. The
/// caller reads `candidates` with `.bijouInviteGroups(_:)`; `excluded`, `skipped` and `locked` as in
/// `BijouInviteGroups` (`locked`: « Inviter tous les membres » on, those people stay checked).
struct BijouGroupPickerSection: View {
    let candidates: [BijouInviteGroups.Candidate]
    @Binding var selected: Set<String>
    var excluded: Set<String> = []
    var skipped: Set<String> = []
    var locked: Set<String> = []
    var disabled = false
    /// The rows' identifiers start with it (`<prefix>.<title>`).
    var identifierPrefix = "picker.group"

    @Environment(LiveSession.self) private var live

    var body: some View {
        let groups = BijouInviteGroups.groups(candidates, me: live.me, excluded: excluded, skipped: skipped)
        if !groups.isEmpty {
            Section {
                ForEach(groups) { row($0) }
            } header: {
                Text("Conversations")
            }
        }
    }

    private func row(_ group: BijouInviteGroups.Group) -> some View {
        let isLocked = BijouInviteGroups.isLocked(group, locked: locked)
        let checked = BijouInviteGroups.isChecked(group, selected: selected, locked: locked)
        return Button {
            selected = BijouInviteGroups.toggle(group, selected: selected, locked: locked)
        } label: {
            HStack(spacing: Theme.Spacing.m) {
                AvatarView(kind: .group, mediaId: group.avatarMediaId, emoji: group.avatarEmoji, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title).foregroundStyle(Color.primary).lineLimit(1)
                    Text(group.membersLabel)
                        .font(.footnote)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                Spacer()
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(checked ? AnyShapeStyle(Theme.Palette.primary.opacity(isLocked ? 0.45 : 1))
                                             : AnyShapeStyle(Theme.Palette.secondaryText.opacity(0.6)))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled || isLocked)
        .accessibilityAddTraits(checked ? .isSelected : [])
        .accessibilityIdentifier("\(identifierPrefix).\(group.title)")
    }
}

extension View {
    /// Keeps `candidates` on my groups and their members, for `BijouGroupPickerSection` (`active`: the sheet offers
    /// them). On the sheet itself: a task on the section would not run while it shows nothing.
    func bijouInviteGroups(_ candidates: Binding<[BijouInviteGroups.Candidate]>, active: Bool = true) -> some View {
        modifier(InviteGroupsObserver(candidates: candidates, active: active))
    }
}

private struct InviteGroupsObserver: ViewModifier {
    @Binding var candidates: [BijouInviteGroups.Candidate]
    let active: Bool
    @Environment(LiveSession.self) private var live

    func body(content: Content) -> some View {
        content.task {
            guard active else { return }
            let me = live.me
            let observation = ValueObservation.tracking { db in try Queries.bijouInviteGroups(db, me: me) }
            do {
                for try await value in observation.values(in: live.store.reader) { candidates = value }
            } catch {}
        }
    }
}

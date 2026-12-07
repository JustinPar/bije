import BijeKit
import GRDB
import SwiftUI

/// People to check, one row each with their avatar and a checkmark: the members of a new group, the guests of a
/// Bijou. Rows go inside the caller's `List` or `Form` (a `Section` of them). `leading` people come first (a Bijou's
/// origin conversation), then everyone else by name; `excluded` are left out, `locked` are shown checked and cannot
/// be unchecked (« Inviter tous les membres » on). `humansOnly`: no AI (a Bijou invites people only). `query` keeps
/// the people whose name contains it (« Nouvelle conversation »'s search); checked people it hides stay checked.
struct MemberPickerList: View {
    @Binding var selected: Set<String>
    var leading: [String] = []
    var excluded: Set<String> = []
    var locked: Set<String> = []
    var humansOnly = true
    var disabled = false
    var query = ""
    /// The rows' identifiers start with it (`<prefix>.<display name>`).
    var identifierPrefix = "picker.user"

    @Environment(LiveSession.self) private var live
    @State private var users: [UserRecord] = []

    private var shown: [UserRecord] {
        let query = query.trimmingCharacters(in: .whitespaces)
        let kept = users.filter {
            !excluded.contains($0.id) && (!humansOnly || $0.isHuman)
                && (query.isEmpty || ConversationSearch.matches($0.displayName, query: query))
        }
        let front = leading.compactMap { id in kept.first { $0.id == id } }
        let leadingSet = Set(leading)
        return front + kept.filter { !leadingSet.contains($0.id) }
    }

    var body: some View {
        Group {
            if shown.isEmpty {
                Text(NewConversationView.noMatch(query) ?? "Personne pour l'instant")
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
            ForEach(shown, id: \.id) { user in
                row(user)
            }
        }
        .task { try? await live.refreshDirectory() }
        .task {
            let me = live.me
            let observation = ValueObservation.tracking { db in try Queries.directory(db, me: me) }
            do {
                for try await value in observation.values(in: live.store.reader) { users = value }
            } catch {}
        }
    }

    private func row(_ user: UserRecord) -> some View {
        let isLocked = locked.contains(user.id)
        let checked = isLocked || selected.contains(user.id)
        return Button {
            if selected.contains(user.id) { selected.remove(user.id) } else { selected.insert(user.id) }
        } label: {
            HStack(spacing: Theme.Spacing.m) {
                AvatarView(user: user, size: 36)
                Text(user.displayName).foregroundStyle(Color.primary)
                if user.isBot { BotTag() }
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
        .accessibilityIdentifier("\(identifierPrefix).\(user.displayName)")
    }
}

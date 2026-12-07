import Foundation

/// « Conversations » in the choice of a Bijou's guests (#248), above the people, when creating and with
/// « ＋ Inviter »: one of my groups checks all its people at once, a second tap unchecks them. Only the members of the
/// moment are invited (who joins the group later is not): read from the store (`Queries.bijouInviteGroups`), the
/// server only receives the people checked.
public enum BijouInviteGroups {
    /// One of my groups as the store has it: its line of the conversation list and its members.
    public struct Candidate: Equatable, Sendable {
        public var conversation: ConversationListItem
        public var members: [UserRecord]
    }

    /// A group offered: what its row shows, and the people a tap checks.
    public struct Group: Identifiable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var avatarMediaId: String?
        /// Its emoji in place of a photo, nil otherwise.
        public var avatarEmoji: String? = nil
        /// Its eligible members (`eligible`), never empty.
        public var memberIds: [String]

        /// « 3 membres »: the people a tap checks.
        public var membersLabel: String { "\(memberIds.count) membre\(memberIds.count == 1 ? "" : "s")" }
    }

    /// The members a tap checks: people only (never an AI, `bije_app` nor a deleted account), never me nor someone
    /// `excluded` (those the sheet leaves out: already invited or answering, for « ＋ Inviter »).
    public static func eligible(_ members: [UserRecord], me: String, excluded: Set<String> = []) -> [String] {
        members.filter { $0.isHuman && !$0.deleted && $0.id != me && !excluded.contains($0.id) }.map(\.id)
    }

    /// The groups offered, most recent first like the conversation list: groups only, not the `skipped` ones (the
    /// Bijou's own discussion, the origin conversation, which has its own switch), none without anyone to check.
    public static func groups(_ candidates: [Candidate], me: String, excluded: Set<String> = [],
                              skipped: Set<String> = []) -> [Group] {
        candidates
            .filter { $0.conversation.isGroup && !skipped.contains($0.conversation.id) }
            .sorted { $0.conversation.lastActivity > $1.conversation.lastActivity }
            .map { Group(id: $0.conversation.id, title: $0.conversation.title, avatarMediaId: $0.conversation.avatarMediaId,
                         avatarEmoji: $0.conversation.avatarEmoji,
                         memberIds: eligible($0.members, me: me, excluded: excluded)) }
            .filter { !$0.memberIds.isEmpty }
    }

    /// Its row's checkmark: all its people are checked, or come with « Inviter tous les membres » (`locked`).
    public static func isChecked(_ group: Group, selected: Set<String>, locked: Set<String> = []) -> Bool {
        group.memberIds.allSatisfy { selected.contains($0) || locked.contains($0) }
    }

    /// All its people come with « Inviter tous les membres de <origine> »: checked, and a tap would change nothing.
    public static func isLocked(_ group: Group, locked: Set<String>) -> Bool {
        group.memberIds.allSatisfy(locked.contains)
    }

    /// A tap: checks those of its people not checked yet or, when they all were, unchecks them (the `locked` ones
    /// stay checked whatever happens).
    public static func toggle(_ group: Group, selected: Set<String>, locked: Set<String> = []) -> Set<String> {
        if isChecked(group, selected: selected, locked: locked) { return selected.subtracting(group.memberIds) }
        return selected.union(group.memberIds.filter { !locked.contains($0) })
    }
}

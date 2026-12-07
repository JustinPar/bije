import Foundation

/// Touching an avatar opens its photo full screen; an avatar without one (initials, a group's emoji,
/// group or bot icon) opens nothing.
public enum AvatarViewer {
    /// The photo to show for a person's avatar, nil when the avatar has none (the bot is always
    /// drawn with its icon).
    public static func mediaId(for user: UserRecord?) -> String? {
        guard let user, !user.isBot else { return nil }
        return user.avatarMediaId
    }

    /// The photo of a conversation's avatar: the group's, or in a direct conversation the other
    /// person's (never the bot's).
    public static func conversationMediaId(isGroup: Bool, groupPhoto: String?, other: UserRecord?) -> String? {
        isGroup ? groupPhoto : mediaId(for: other)
    }

    /// The emoji drawn in place of a conversation's photo: a group's own, only while it has no photo (the
    /// server never sends both); a direct conversation shows the other person's avatar, never an emoji.
    public static func conversationEmoji(isGroup: Bool, groupPhoto: String?, groupEmoji: String?) -> String? {
        guard isGroup, groupPhoto == nil else { return nil }
        return groupEmoji
    }
}

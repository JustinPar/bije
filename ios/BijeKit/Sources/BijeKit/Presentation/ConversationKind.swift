import Foundation

/// The sorts of conversations, as on Slack (#15): a direct message, a private group (people
/// enter when an admin adds them), a public group (anyone on the server finds and joins it), and the discussion of a
/// Bijou (#228: people enter by answering, never listed as public).
public enum ConversationKind: Equatable, Sendable {
    case direct
    case privateGroup
    case publicGroup
    case bijou

    /// From the server's `kind`, `visibility` and `bijou_id`: any visibility but `public` is private, a
    /// direct conversation is never public, and a group with a Bijou is that Bijou's discussion.
    public init(kind: String, visibility: String, bijouId: String? = nil) {
        if kind != "group" {
            self = .direct
        } else if bijouId != nil {
            self = .bijou
        } else {
            self = visibility == GroupVisibility.public ? .publicGroup : .privateGroup
        }
    }

    public var isGroup: Bool { self != .direct }

    /// The glyph before the name in the conversation list: a lock for a private group, an agenda for a
    /// Bijou's discussion, none for a public group or a direct message (the avatar is enough).
    public var systemImage: String? {
        switch self {
        case .direct, .publicGroup: nil
        case .privateGroup: "lock.fill"
        case .bijou: "calendar"
        }
    }

    /// What a screen reader says after the name.
    public var accessibilityLabel: String {
        switch self {
        case .direct: "message direct"
        case .privateGroup: "groupe privé"
        case .publicGroup: "groupe public"
        case .bijou: "discussion d'un Bijou"
        }
    }
}

/// The `visibility` of a group (#15) and how the app explains it.
public enum GroupVisibility {
    public static let `private` = "private"
    public static let `public` = "public"

    public static func value(isPublic: Bool) -> String { isPublic ? `public` : `private` }

    /// Under the « Groupe public » switch and in the group's info.
    public static func help(isPublic: Bool) -> String {
        isPublic ? "Tout le monde sur Bije peut le trouver, le rejoindre et lire tout l'historique."
            : "Seules les personnes que tu ajoutes peuvent y entrer."
    }

    /// In the group's info, for everyone but the owner.
    public static let ownerOnly = "Seul le propriétaire du groupe peut changer sa visibilité."

    /// « Créer »: a group needs a name, and someone else unless it is public (others will join it).
    public static func canCreate(title: String, memberCount: Int, isPublic: Bool) -> Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && (memberCount > 0 || isPublic)
    }
}

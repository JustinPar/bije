import Foundation

/// « Réglages » › « Inviter quelqu'un » (spec docs/superpowers/specs/2026-12-27-one-click-server-design.md): a link
/// for one person or several, shared with the system's sheet, and my invitations in progress. Texts the same on every
/// client.
public enum Invites {
    // MARK: Texts

    public static let title = "Inviter quelqu'un"
    public static let help = "Le lien est valable 7 jours. Toute personne qui l'a peut créer un compte sur ce serveur."
    public static let create = "Créer le lien"
    public static let current = "Invitations en cours"
    public static let empty = "Aucune invitation en cours."
    public static let copy = "Copier"
    public static let revoke = "Retirer"
    public static let copied = "Lien copié"

    /// Who the link is for: « Une personne » (1 sign-up) or « Plusieurs personnes » (10). Always 7 days (`days` left
    /// out: the server's default).
    public enum Audience: String, CaseIterable, Identifiable, Sendable {
        case one
        case several

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .one: "Une personne"
            case .several: "Plusieurs personnes"
            }
        }

        public var uses: Int {
            switch self {
            case .one: 1
            case .several: 10
            }
        }

        public var request: CreateInviteRequest { CreateInviteRequest(uses: uses) }
    }

    /// What the share sheet sends: « Rejoins-moi sur Bije : <lien> ».
    public static func shareText(link: String) -> String {
        "Rejoins-moi sur Bije : \(link)"
    }

    /// A line of « Invitations en cours »: « 10 inscriptions restantes · jusqu'au 3 janvier », « 1 inscription
    /// restante · jusqu'au 2 janvier 2027 » (the year when it is not this year's).
    public static func row(_ invite: InviteDTO, now: Date = Date(), calendar: Calendar = .current) -> String {
        let left = invite.usesLeft == 1 ? "1 inscription restante" : "\(invite.usesLeft) inscriptions restantes"
        return "\(left) · jusqu'au \(DateLabels.dayMonth(invite.expiresAt, now: now, calendar: calendar))"
    }

    /// The list once `invite` is created: first (the most recent), never twice.
    public static func adding(_ invite: InviteDTO, to list: [InviteDTO]) -> [InviteDTO] {
        [invite] + list.filter { $0.code != invite.code }
    }

    /// The list once the invitation `code` is withdrawn.
    public static func removing(_ code: String, from list: [InviteDTO]) -> [InviteDTO] {
        list.filter { $0.code != code }
    }

    /// A server older than the invitations has no `/invites`: 404 (or 405 for a method it lacks on a known path).
    public static func isUnsupported(_ error: Error) -> Bool {
        if let failure = error as? InviteFailure { return failure == .unsupported }
        guard let status = (error as? APIError)?.status else { return false }
        return status == 404 || status == 405
    }
}

/// Why « Inviter quelqu'un » failed, in the person's words (`UserFacingError.message`).
public enum InviteFailure: Error, Equatable, Sendable {
    /// 400 on `POST /invites`: the app always asks within the bounds, so it is the limit of 20 active invitations.
    case tooMany
    /// A server older than the invitations.
    case unsupported

    public var text: String {
        switch self {
        case .tooMany: "Tu as déjà 20 invitations en cours. Retires-en une."
        case .unsupported: "Ton serveur ne propose pas encore les invitations."
        }
    }
}

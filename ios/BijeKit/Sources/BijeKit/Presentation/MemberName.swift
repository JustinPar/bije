import Foundation

/// « Name in this conversation » (#261, spec 2026-10-21-nickname-title-design.md): the nickname when there is one,
/// then the real name written `@Rob`; without a nickname, the real name alone. The one place every screen of a
/// conversation reads a member's name from (shared cases: `contract/cases/nicknames.json`, `display`).
public struct MemberName: Equatable, Sendable {
    /// The nickname, else the real name (in the member's colour in a bubble header).
    public let primary: String
    /// `@<real name>`, only next to a nickname.
    public let real: String?
    /// The title, shown only in the bubble header and the member list.
    public let title: String?

    public init(primary: String, real: String?, title: String?) {
        self.primary = primary
        self.real = real
        self.title = title
    }

    /// One line of text: `Le Baron @Rob`, or `Rob`.
    public var text: String { real.map { "\(primary) \($0)" } ?? primary }

    /// Under a member's name in the member list: `@Rob · Mec incroyable`, each part only when it exists.
    public var memberSubtitle: String? {
        let parts = [real, title].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Blank values count as none (an older server or a cleared field).
    public static func of(displayName: String, nickname: String?, title: String?) -> MemberName {
        let nickname = nickname.flatMap(nonBlank)
        return MemberName(primary: nickname ?? displayName, real: nickname.map { _ in "@" + displayName },
                          title: title.flatMap(nonBlank))
    }

    /// Someone who is not (or no longer) a member: the real name alone.
    public static func real(_ displayName: String) -> MemberName {
        MemberName(primary: displayName, real: nil, title: nil)
    }

    private static func nonBlank(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// The names of one conversation's current members: a member's `MemberName`, anyone else's real name.
public struct ConversationNames: Equatable, Sendable {
    private var byId: [String: MemberName]

    public init(members: [MemberRow] = []) {
        byId = Dictionary(members.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// `user` names someone who left (or an unknown id): `fallback` when it is nil too.
    public func name(_ userId: String, user: UserRecord?, fallback: String = "?") -> MemberName {
        byId[userId] ?? .real(user?.displayName ?? fallback)
    }

    public func member(_ userId: String) -> MemberName? { byId[userId] }
}

public extension MemberRow {
    /// This member's name in the conversation.
    var name: MemberName {
        MemberName.of(displayName: displayName, nickname: member.nickname, title: member.title)
    }
}

/// The « Toi dans « Famille » » sheet, from my own row of the member list (groups only).
public enum NicknameForm {
    public static let nicknameMaxLength = 32
    public static let titleMaxLength = 30
    /// Under my own row when I have neither.
    public static let addPrompt = "Ajouter un surnom ou un titre"

    public static func sheetTitle(groupTitle: String) -> String { "Toi dans « \(groupTitle) »" }

    /// Under my own row: my nickname and title, or the invitation to add them.
    public static func ownSubtitle(nickname: String?, title: String?) -> String {
        let parts = [nickname, title].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? addPrompt : parts.joined(separator: " · ")
    }

    /// Length as the server counts it: Unicode scalars (a family emoji is several).
    public static func length(_ text: String) -> Int { text.unicodeScalars.count }

    /// `text` cut to `max` Unicode scalars, never inside a character.
    public static func limited(_ text: String, to max: Int) -> String {
        guard length(text) > max else { return text }
        var result = ""
        for character in text {
            guard length(result) + character.unicodeScalars.count <= max else { break }
            result.append(character)
        }
        return result
    }

    /// Checked before sending, as the server would refuse it; nil when it can be sent.
    public static func localError(nickname: String) -> String? {
        nickname.contains("@") ? "Pas de « @ » dans un surnom." : nil
    }

    /// What the sheet shows for a refused change: the server's reasons in French, else the usual message.
    public static func errorMessage(for error: Error) -> String {
        if case .http(400, _, let message)? = error as? APIError {
            if message.contains("already taken") { return "Ce surnom est déjà pris dans ce groupe." }
            if message.hasPrefix("nickname must be") { return "Le surnom fait au plus \(nicknameMaxLength) caractères." }
            if message.hasPrefix("title must be") { return "Le titre fait au plus \(titleMaxLength) caractères." }
            if message.hasPrefix("nickname contains") { return "Ce surnom contient un caractère interdit (« @ » ou retour à la ligne)." }
            if message.hasPrefix("title contains") { return "Ce titre contient un caractère interdit (retour à la ligne)." }
        }
        return UserFacingError.message(for: error)
    }
}

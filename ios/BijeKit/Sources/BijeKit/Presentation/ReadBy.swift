import Foundation

/// « Qui a lu » (spec 2026-10-14-read-by-design.md): who of a message's audience has read it. The
/// audience is the human members but the author who were there when it was sent (`joinedAt <=
/// createdAt`, the server's push rule): someone who joins later starts past the message without having
/// read it. The receipt under my bubbles (`ReadReceipt`) counts the same people.
public struct ReadBy: Equatable, Sendable {
    /// `lastReadSeq >= seq`. Each list: me first, then by name.
    public var read: [MemberRow]
    public var unread: [MemberRow]

    public init(read: [MemberRow] = [], unread: [MemberRow] = []) {
        self.read = read
        self.unread = unread
    }

    public var audienceCount: Int { read.count + unread.count }

    /// `members`: the conversation's current members, with their users (a member whose user is not
    /// known yet counts as a human). A message without a seq (not acknowledged) has no audience yet.
    public static func of(_ message: MessageRecord, members: [MemberRow], me: String) -> ReadBy {
        guard let seq = message.seq else { return ReadBy() }
        func key(_ row: MemberRow) -> (Int, String, String) { (row.id == me ? 0 : 1, row.displayName.lowercased(), row.id) }
        let audience = members
            .filter { !$0.isBot && !$0.isSystem && $0.id != message.authorId && $0.member.joinedAt <= message.createdAt }
            .sorted { key($0) < key($1) }
        return ReadBy(read: audience.filter { $0.member.lastReadSeq >= seq },
                      unread: audience.filter { $0.member.lastReadSeq < seq })
    }
}

extension ReadReceipt {
    /// The receipt of one of my messages: the readers out of the audience of its « Qui a lu ».
    public init(_ readBy: ReadBy) {
        self.init(readers: readBy.read.count, audience: readBy.audienceCount)
    }
}

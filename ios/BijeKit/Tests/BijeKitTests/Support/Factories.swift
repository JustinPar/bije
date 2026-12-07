import Foundation
@testable import BijeKit

/// Small builders for DTOs. Ids are readable strings; the store does not care about UUID format.
enum Make {
    static let me = "me"
    static let t0 = Date(timeIntervalSince1970: 1_790_000_000)   // 2026-09-21

    static func user(_ id: String, _ name: String? = nil, kind: String = "human") -> UserDTO {
        UserDTO(id: id, displayName: name ?? id.capitalized, avatarMediaId: nil, kind: kind)
    }

    static func conversation(_ id: String, kind: String = "group", title: String? = "Groupe", lastSeq: Int64 = 0,
                             createdAt: Date = t0) -> ConversationDTO {
        ConversationDTO(id: id, kind: kind, title: kind == "group" ? title : nil, avatarMediaId: nil,
                        lastSeq: lastSeq, createdAt: createdAt)
    }

    static func member(_ conversationId: String, _ userId: String, role: String = "member",
                       lastReadSeq: Int64 = 0, mutedUntil: Date? = nil, joinedAt: Date = t0,
                       markedUnread: Bool = false) -> MemberDTO {
        MemberDTO(conversationId: conversationId, userId: userId, role: role, joinedAt: joinedAt,
                  lastReadSeq: lastReadSeq, mutedUntil: mutedUntil, markedUnread: markedUnread)
    }

    static func message(_ id: String, in conversationId: String, seq: Int64, author: String = "tom",
                        body: String = "hello", clientId: String? = nil, replyTo: String? = nil,
                        createdAt: Date? = nil, deletedAt: Date? = nil) -> MessageDTO {
        MessageDTO(id: id, conversationId: conversationId, seq: seq, authorId: author, kind: "text", body: body,
                   mediaId: nil, replyToId: replyTo, clientId: clientId,
                   createdAt: createdAt ?? t0.addingTimeInterval(TimeInterval(seq * 60)),
                   editedAt: nil, deletedAt: deletedAt)
    }

    /// A screen row; `seq: nil` is an unacknowledged send. Id "m<seq>" ("m0" when pending).
    static func row(_ seq: Int64?, mine: Bool = false, kind: String = "text") -> MessageRow {
        var record = MessageRecord(message("m\(seq ?? 0)", in: "g", seq: seq ?? 0, author: mine ? me : "tom"))
        record.seq = seq
        record.kind = kind
        if seq == nil { record.status = .pending }
        return MessageRow(message: record, author: nil, isMine: mine, reply: nil, reactions: [], receipt: nil,
                          pendingImage: nil)
    }

    static func event(_ id: Int64, _ payload: EventPayload, conversation: String?) -> EventDTO {
        EventDTO(id: id, conversationId: conversation, payload: payload, createdAt: t0.addingTimeInterval(TimeInterval(id)))
    }

    /// A snapshot with me, tom, the bot and one group "g" holding `messages`.
    static func snapshot(messages: [MessageDTO] = [], lastSeq: Int64? = nil, myLastRead: Int64 = 0) -> Snapshot {
        Snapshot(
            users: [user(me, "Moi"), user("tom", "Tom"), user(BotUser.id, "ia", kind: "bot")],
            conversations: [conversation("g", lastSeq: lastSeq ?? (messages.map(\.seq).max() ?? 0))],
            members: [member("g", me, role: "admin", lastReadSeq: myLastRead), member("g", "tom")],
            messages: messages,
            reactions: [])
    }
}

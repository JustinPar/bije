import Foundation

extension MessageRow {
    /// Replies point at a server message: only acknowledged rows (a seq, not a `local:` id) that
    /// are neither deleted nor system lines. Pending and failed sends offer no « Répondre ».
    public var acceptsReplies: Bool {
        message.status == .sent && message.seq != nil && message.kind != "system"
            && !message.id.hasPrefix(MessageRecord.localId(clientId: "")) && !message.isDeleted
    }
}

import Foundation
import GRDB

extension Store {
    /// `since=0` answer. Replaces users, conversations and members; upserts the snapshot's
    /// messages (older cached history of conversations still present is kept, since no route
    /// serves it again); replaces the reactions of those messages; drops conversations the user
    /// is no longer in. Stores `cursor`. One transaction.
    /// Throws `StoreError.wiped` (and writes nothing) when `generation` is given and no longer current.
    public func applySnapshot(_ snapshot: Snapshot, cursor: Int64, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            let keep = Set(snapshot.conversations.map(\.id))
            let known = try String.fetchAll(db, sql: "SELECT id FROM conversations")
            for id in known where !keep.contains(id) {
                try Self.deleteConversation(db, id: id)
            }
            try UserRecord.deleteAll(db)
            for user in snapshot.users { try UserRecord(user).save(db) }
            for conversation in snapshot.conversations { try ConversationRecord(conversation).save(db) }
            try MemberRecord.deleteAll(db)
            for member in snapshot.members { try MemberRecord(member).save(db) }
            for message in snapshot.messages { try Self.upsertMessage(db, message) }
            let ids = snapshot.messages.map(\.id)
            if !ids.isEmpty {
                try ReactionRecord.filter(ids.contains(Column("messageId"))).deleteAll(db)
            }
            for reaction in snapshot.reactions { try ReactionRecord(reaction).save(db) }
            try Self.setMeta(db, .cursor, String(cursor))
        }
    }
}

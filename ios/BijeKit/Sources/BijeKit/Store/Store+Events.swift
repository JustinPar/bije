import Foundation
import GRDB

public enum ApplyOutcome: Equatable, Sendable {
    case applied
    /// An event referenced a conversation this device does not know: redo `since=0`.
    case needsFullResync
}

private struct NeedsFullResync: Error {}

extension Store {
    /// Incremental events, in id order, in one transaction together with the new cursor.
    /// Returns `.needsFullResync` (and writes nothing) when an event targets an unknown
    /// conversation that no later `conversation.updated` of the same batch creates.
    /// Throws `StoreError.wiped` (and writes nothing) when `generation` is given and no longer current.
    public func apply(events: [EventDTO], cursor: Int64, me: String, generation: Int? = nil) throws -> ApplyOutcome {
        do {
            try writer.write { db in
                try checkGeneration(generation)
                var createdLater = Set<String>()
                for event in events {
                    if case .conversationUpdated(let bundle) = event.payload {
                        createdLater.insert(bundle.conversation.id)
                    }
                }
                for event in events.sorted(by: { $0.id < $1.id }) {
                    try Self.apply(db, event, me: me, createdLater: createdLater)
                }
                try Self.setMeta(db, .cursor, String(cursor))
            }
            return .applied
        } catch is NeedsFullResync {
            return .needsFullResync
        }
    }

    private static func apply(_ db: Database, _ event: EventDTO, me: String, createdLater: Set<String>) throws {
        switch event.payload {
        case .conversationUpdated(let bundle):
            try ConversationRecord(bundle.conversation).save(db)
            for member in bundle.members ?? [] { try MemberRecord(member).save(db) }
            for message in bundle.messages ?? [] { try upsertMessage(db, message) }
            for reaction in bundle.reactions ?? [] { try ReactionRecord(reaction).save(db) }
            return
        case .userUpdated(let user):
            try UserRecord(user).save(db)
            return
        case .memberRemoved(let removed):
            if removed.userId == me {
                try deleteConversation(db, id: removed.conversationId)
            } else {
                _ = try MemberRecord.deleteOne(db, key: ["conversationId": removed.conversationId,
                                                         "userId": removed.userId])
            }
            return
        case .memberAdded(let added):
            // For "someone added me", member.added precedes the bundle: no row yet, no resync.
            try UserRecord(added.user).save(db)
            try MemberRecord(added.member).save(db)
            return
        case .quickReactionsChanged:
            return                               // SyncEngine refetches GET /quick-reactions after the batch
        case .settingsChanged:
            return                               // ... and GET /settings
        case .aiMemoryChanged, .publicGroupsChanged:
            return                               // nothing stored: the SyncEngine tells the session
        case .pollVoted(let voted):
            // Private to me, without a conversation id: my answers to a poll I hold.
            if var record = try MessageRecord.fetchOne(db, key: voted.messageId), var poll = record.poll {
                poll.myVotes = voted.optionIds
                record.poll = poll
                try record.update(db)
            }
            return
        case .bijouChanged, .bijouSuggestionChanged:
            return                               // nothing stored: the SyncEngine tells the session
        case .unknown:
            return
        default:
            break
        }

        guard let conversationId = event.conversationId else { return }
        guard try ConversationRecord.exists(db, key: conversationId) else {
            if createdLater.contains(conversationId) { return }   // the bundle later in this batch covers it
            throw NeedsFullResync()
        }

        switch event.payload {
        case .messageNew(let message):
            try upsertMessage(db, message)
        case .messageUpdated(let message):
            // An edit of a message older than the cache: nothing to update.
            guard try MessageRecord.exists(db, key: message.id) else { return }
            try upsertMessage(db, message)
        case .reactionSet(let reaction):
            guard try MessageRecord.exists(db, key: reaction.messageId) else { return }
            try ReactionRecord(messageId: reaction.messageId, userId: reaction.userId, emoji: reaction.emoji,
                               createdAt: event.createdAt).save(db)
        case .reactionUnset(let reaction):
            _ = try ReactionRecord.deleteOne(db, key: ["messageId": reaction.messageId, "userId": reaction.userId,
                                                       "emoji": reaction.emoji])
        case .readUpdated(let read):
            try raiseReadSeq(db, conversationId: read.conversationId, userId: read.userId, seq: read.seq)
        case .memberUpdated(let updated):
            try MemberRecord(updated.member).save(db)
        default:
            break
        }
    }
}

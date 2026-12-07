import Foundation
import GRDB

extension Store {
    /// A page of older history (`GET /conversations/{id}/messages`, loaded to jump to a message the app did not have,
    /// #31), stored like the snapshot's messages: upserted, their reactions replaced by the page's. One transaction.
    /// Throws `StoreError.wiped` (and writes nothing) when `generation` is given and no longer current.
    public func applyHistory(_ page: MessagesPageDTO, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            for message in page.messages { try Self.upsertMessage(db, message) }
            let ids = page.messages.map(\.id)
            if !ids.isEmpty {
                try ReactionRecord.filter(ids.contains(Column("messageId"))).deleteAll(db)
            }
            for reaction in page.reactions { try ReactionRecord(reaction).save(db) }
        }
    }
}

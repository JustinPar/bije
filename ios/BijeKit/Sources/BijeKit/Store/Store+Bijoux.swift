import Foundation
import GRDB

/// A Bijou of `GET /bijoux` kept for the list: its JSON, and its start for the order and the split.
struct BijouRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "bijoux"
    var id: String
    var json: String
    var startsAt: Date

    init(_ dto: BijouDTO) throws {
        id = dto.id
        json = String(decoding: try Self.encoder.encode(dto), as: UTF8.self)
        startsAt = dto.startsAt
    }

    func dto() throws -> BijouDTO {
        try Self.decoder.decode(BijouDTO.self, from: Data(json.utf8))
    }

    // The DTO's own (camelCase) keys, dates as the server writes them.
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Timestamp.format(date))
        }
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = Timestamp.parse(text) else {
                throw DecodingError.dataCorruptedError(in: try decoder.singleValueContainer(),
                                                       debugDescription: "bad timestamp \(text)")
            }
            return date
        }
        return decoder
    }
}

extension Queries {
    /// One cached Bijou (the detail page), past or upcoming.
    public static func bijou(_ db: Database, id: String) throws -> BijouDTO? {
        try BijouRecord.fetchOne(db, key: id)?.dto()
    }

    /// The Bijoux I hold. `upcoming`: not over, soonest start first. `past`: over, latest start first.
    public static func bijoux(_ db: Database, when: BijouWhen, now: Date = Date()) throws -> [BijouDTO] {
        let all = try BijouRecord.order(Column("startsAt")).fetchAll(db).map { try $0.dto() }
        switch when {
        case .upcoming: return all.filter { !$0.isOver(now: now) }
        case .past: return all.filter { $0.isOver(now: now) }.reversed()
        }
    }
}

extension Store {
    /// Answers of `GET /bijoux` and every Bijou route: upserted as they are.
    public func save(bijoux: [BijouDTO]) throws {
        try writer.write { db in
            for bijou in bijoux { try BijouRecord(bijou).save(db) }
        }
    }

    public func deleteBijou(id: String) throws {
        try writer.write { db in _ = try BijouRecord.deleteOne(db, key: id) }
    }

    public func bijou(id: String) throws -> BijouDTO? {
        try reader.read { db in try Queries.bijou(db, id: id) }
    }

    public func bijoux(when: BijouWhen, now: Date = Date()) throws -> [BijouDTO] {
        try reader.read { db in try Queries.bijoux(db, when: when, now: now) }
    }

    /// My answer to a Bijou, applied to every card of it in the cache at once, and to the Bijou itself
    /// (cards come from events that carry no `my_status`; the `message.updated` events follow anyway).
    public func applyMyBijouStatus(bijouId: String, status: BijouStatus?, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            let messages = try MessageRecord.filter(Column("kind") == "bijou" && Column("bijou") != nil).fetchAll(db)
            for var message in messages {
                guard var card = message.bijou, card.id == bijouId else { continue }
                card.myStatus = status
                card.hasMyStatus = true
                message.bijou = card
                try message.update(db)
            }
            if var record = try BijouRecord.fetchOne(db, key: bijouId), var dto = try? record.dto() {
                dto.myStatus = status
                record = try BijouRecord(dto)
                try record.update(db)
            }
        }
    }
}

extension Store {
    /// Bijoux the server just answered (`GET /bijoux`, `GET /bijoux/{id}`, every Bijou route), stored with the cards
    /// of those Bijoux refreshed from them: the answer is the reader's, so a reduced card is filled in.
    /// `replacing`: the cached Bijoux of that page not in `bijoux` are removed (a fresh first page replaces the cache).
    public func saveFetched(_ bijoux: [BijouDTO], replacing: BijouWhen? = nil, now: Date = Date(),
                            generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            if let replacing {
                let keep = Set(bijoux.map(\.id))
                for old in try Queries.bijoux(db, when: replacing, now: now) where !keep.contains(old.id) {
                    _ = try BijouRecord.deleteOne(db, key: old.id)
                }
            }
            for bijou in bijoux { try BijouRecord(bijou).save(db) }
            let byId = Dictionary(bijoux.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            try Self.rewriteCards(db) { card in
                guard let bijou = byId[card.id] else { return nil }
                var fresh = card
                fresh.title = bijou.title
                fresh.startsAt = bijou.startsAt
                fresh.endsAt = bijou.endsAt
                fresh.location = bijou.location
                fresh.banner = bijou.banner
                fresh.visibility = bijou.visibility
                fresh.cancelled = bijou.cancelledAt != nil
                fresh.counts = bijou.counts
                fresh.goingPreview = Array(bijou.responses.filter { $0.status == .going }.prefix(3).map(\.userId))
                fresh.visible = true
                fresh.myStatus = bijou.myStatus
                fresh.hasMyStatus = true
                return fresh
            }
        }
    }

    /// The Bijou is gone for me (404): its cached copy goes, and its cards fall back to the reduced one
    /// (« 🔒 Sur invitation »).
    public func removeBijouAndHideCards(id: String, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            _ = try BijouRecord.deleteOne(db, key: id)
            try Self.rewriteCards(db) { card in
                guard card.id == id, card.visible else { return nil }
                var hidden = card
                hidden.visible = false
                hidden.location = nil
                hidden.endsAt = nil
                hidden.counts = nil
                hidden.goingPreview = []
                return hidden
            }
        }
    }

    /// Applies `change` to every stored Bijou card; nil leaves the card as it is.
    private static func rewriteCards(_ db: Database, _ change: (BijouCardDTO) -> BijouCardDTO?) throws {
        let messages = try MessageRecord.filter(Column("kind") == "bijou" && Column("bijou") != nil).fetchAll(db)
        for var message in messages {
            guard let card = message.bijou, let changed = change(card), changed != card else { continue }
            message.bijou = changed
            try message.update(db)
        }
    }
}

import Foundation
import GRDB

/// Bijoux added to the calendar with 📅 on this device (`CalendarLink`, #255). The device's own, never from the server:
/// kept through a `sync_reset`, gone at logout (`wipeAll`), the events staying in the calendar as they are.
struct CalendarLinkRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "calendar_links"
    var bijouId: String
    var eventId: String
    var fingerprint: String

    enum CodingKeys: String, CodingKey {
        case bijouId = "bijou_id", eventId = "event_id", fingerprint
    }

    init(_ link: CalendarLink) {
        bijouId = link.bijouId
        eventId = link.eventId
        fingerprint = link.fingerprint
    }

    var link: CalendarLink { CalendarLink(bijouId: bijouId, eventId: eventId, fingerprint: fingerprint) }
}

extension Queries {
    /// Read inside the Bijou page's observation: « Dans mon agenda ».
    public static func calendarLink(_ db: Database, bijouId: String) throws -> CalendarLink? {
        try CalendarLinkRecord.filter(Column("bijou_id") == bijouId).fetchOne(db)?.link
    }

    public static func calendarLinks(_ db: Database) throws -> [CalendarLink] {
        try CalendarLinkRecord.order(Column("bijou_id")).fetchAll(db).map(\.link)
    }

    /// What the app's reconciler observes: the links and the cached Bijoux they point to (nil: gone from the cache).
    /// Any other Bijou changing leaves it equal.
    public static func linkedBijoux(_ db: Database) throws -> [LinkedBijou] {
        try calendarLinks(db).map { LinkedBijou(link: $0, bijou: try bijou(db, id: $0.bijouId)) }
    }
}

public struct LinkedBijou: Equatable, Sendable {
    public var link: CalendarLink
    public var bijou: BijouDTO?
}

extension Store {
    public func calendarLink(bijouId: String) throws -> CalendarLink? {
        try reader.read { db in try Queries.calendarLink(db, bijouId: bijouId) }
    }

    public func calendarLinks() throws -> [CalendarLink] {
        try reader.read { db in try Queries.calendarLinks(db) }
    }

    public func saveCalendarLink(_ link: CalendarLink) throws {
        try writer.write { db in try CalendarLinkRecord(link).save(db) }
    }

    public func deleteCalendarLink(bijouId: String) throws {
        try writer.write { db in _ = try CalendarLinkRecord.filter(Column("bijou_id") == bijouId).deleteAll(db) }
    }
}

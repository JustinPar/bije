import CryptoKit
import Foundation

/// A Bijou added with 📅 on this device (spec 2026-10-21-bijou-calendar-sync-design.md, #255): the calendar event it
/// wrote (or attached to), and the fingerprint of the tracked fields at that write. Never leaves the device.
public struct CalendarLink: Equatable, Sendable {
    public var bijouId: String
    /// EventKit's `eventIdentifier`.
    public var eventId: String
    public var fingerprint: String

    public init(bijouId: String, eventId: String, fingerprint: String) {
        self.bijouId = bijouId
        self.eventId = eventId
        self.fingerprint = fingerprint
    }
}

/// What a device does with the calendar event it linked to a Bijou (shared cases: `contract/cases/calendar_sync.json`).
public enum CalendarSync {
    public enum Action: String, Sendable {
        case none, update, delete, forget
    }

    /// What the decision reads of the cached Bijou.
    public struct BijouState: Equatable, Sendable {
        public var cancelled: Bool
        public var myStatus: BijouStatus?
        public var fingerprint: String

        public init(cancelled: Bool, myStatus: BijouStatus?, fingerprint: String) {
            self.cancelled = cancelled
            self.myStatus = myStatus
            self.fingerprint = fingerprint
        }

        public init(_ bijou: BijouDTO, server: URL) {
            self.init(cancelled: bijou.cancelledAt != nil, myStatus: bijou.myStatus,
                      fingerprint: CalendarSync.fingerprint(BijouRules.calendarEvent(bijou, server: server)))
        }
    }

    /// The fields 📅 writes, and only those (a banner or settings change never touches the calendar): SHA-256 of
    /// title, start, end (whole seconds), place, notes and link.
    public static func fingerprint(_ e: BijouRules.CalendarEvent) -> String {
        let fields = [e.title, String(Int64(e.start.timeIntervalSince1970.rounded())),
                      String(Int64(e.end.timeIntervalSince1970.rounded())), e.location ?? "\u{0}", e.notes,
                      e.url.absoluteString]
        let digest = SHA256.hash(data: Data(fields.joined(separator: "\u{1F}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Never linked: nothing. The event gone from the calendar (deleted by hand): forget the link, never recreate it.
    /// The Bijou gone, cancelled, or answered « Non »: delete the event. Otherwise rewrite it when the tracked fields
    /// changed (« Peut-être » keeps it).
    public static func decide(link: CalendarLink?, bijou: BijouState?, eventExists: Bool) -> Action {
        guard let link else { return .none }
        guard eventExists else { return .forget }
        guard let bijou, !bijou.cancelled, bijou.myStatus != .declined else { return .delete }
        return bijou.fingerprint == link.fingerprint ? .none : .update
    }
}

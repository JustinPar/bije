import Foundation

/// The device's calendar as the reconciler needs it (EventKit in the app, a fake in the tests).
@MainActor
public protocol EventStoreProtocol: AnyObject {
    /// Full access granted now. Refused, or revoked later in the system's settings: nothing is read or written.
    var hasFullAccess: Bool { get }
    func eventExists(id: String) -> Bool
    /// The events carrying this Bijou's link (their URL, or the link in their notes) around `date`: one the old 📅
    /// made, another device sharing this calendar, or the read-only « Agenda Bije » subscription.
    func findEvents(url: URL, around date: Date) -> [FoundEvent]
    /// Written to the default calendar for new events; returns its identifier.
    func createEvent(_ event: BijouRules.CalendarEvent) throws -> String
    /// Only the tracked fields: its calendar, alerts and the user's own changes to other fields stay.
    func updateEvent(id: String, to event: BijouRules.CalendarEvent) throws
    func deleteEvent(id: String) throws
}

/// An event found by a Bijou's link, and whether its calendar can be written to.
public struct FoundEvent: Equatable, Sendable {
    public var id: String
    /// False in a subscribed calendar (« Agenda Bije »): never attached to, never written.
    public var writable: Bool

    public init(id: String, writable: Bool) {
        self.id = id
        self.writable = writable
    }
}

public enum CalendarSyncError: Error, Equatable, Sendable {
    /// No full access to the calendar.
    case noAccess
}

/// Keeps the events added with 📅 in step with the Bijoux (spec 2026-10-21-bijou-calendar-sync-design.md, #255).
/// The app runs `reconcile()` whenever the cached Bijoux or the calendar change, and at launch.
@MainActor
public final class CalendarReconciler {
    private let store: Store
    private let events: EventStoreProtocol
    private let server: URL
    private let fetchMissing: @MainActor (String) async throws -> BijouDTO?
    private var running = false
    private var again = false

    /// `fetchMissing`: a linked Bijou absent from the cache is asked of the server (the cache drops Bijoux a fresh
    /// list page no longer holds, and everything on a sync reset). Nil means gone for me (404); an error, unknown.
    public init(store: Store, events: EventStoreProtocol, server: URL,
                fetchMissing: @escaping @MainActor (String) async throws -> BijouDTO?) {
        self.store = store
        self.events = events
        self.server = server
        self.fetchMissing = fetchMissing
    }

    private func link(_ bijouId: String) -> URL {
        BijouRules.link(bijouId: bijouId, server: server)
    }

    /// The first event carrying the Bijou's link in a calendar the app can write to (the read-only « Agenda Bije »
    /// subscription carries the same link).
    private func findWritable(url: URL, around date: Date) -> String? {
        events.findEvents(url: url, around: date).first(where: \.writable)?.id
    }

    // MARK: 📅

    /// 📅 with full access: attaches to an event already carrying the Bijou's link (brought up to date), else creates
    /// one. Throws `noAccess`, or what the calendar throws.
    public func add(_ bijou: BijouDTO) throws {
        guard events.hasFullAccess else { throw CalendarSyncError.noAccess }
        let event = BijouRules.calendarEvent(bijou, server: server)
        let id: String
        if let known = try store.calendarLink(bijouId: bijou.id)?.eventId, events.eventExists(id: known) {
            id = known
            try events.updateEvent(id: id, to: event)
        } else if let found = findWritable(url: event.url, around: event.start) {
            id = found
            try events.updateEvent(id: id, to: event)
        } else {
            id = try events.createEvent(event)
        }
        try store.saveCalendarLink(CalendarLink(bijouId: bijou.id, eventId: id,
                                                fingerprint: CalendarSync.fingerprint(event)))
    }

    /// « Retirer de mon agenda ».
    public func remove(bijouId: String) throws {
        guard let link = try store.calendarLink(bijouId: bijouId) else { return }
        if events.hasFullAccess && events.eventExists(id: link.eventId) { try events.deleteEvent(id: link.eventId) }
        try store.deleteCalendarLink(bijouId: bijouId)
    }

    /// The Bijou's page opens: an event of it already in the calendar (another device, the old 📅) is followed from
    /// now on and shows « Dans mon agenda ». Never one the decision would delete at once (declined, cancelled).
    @discardableResult
    public func attachExisting(_ bijou: BijouDTO) -> Bool {
        guard events.hasFullAccess, bijou.cancelledAt == nil, bijou.myStatus != .declined,
              let unlinked = try? store.calendarLink(bijouId: bijou.id) == nil, unlinked,
              findWritable(url: link(bijou.id), around: bijou.startsAt) != nil else { return false }
        return (try? add(bijou)) != nil
    }

    // MARK: Reconciling

    /// Every link against the cache and the calendar. A call during a run makes one more run after it (the latest
    /// values win, one write per change).
    public func reconcile() async {
        guard !running else {
            again = true
            return
        }
        running = true
        defer { running = false }
        repeat {
            again = false
            await reconcileOnce()
        } while again
    }

    private func reconcileOnce() async {
        guard events.hasFullAccess, let links = try? store.calendarLinks() else { return }
        for var link in links {
            guard events.hasFullAccess else { return }
            var bijou: BijouDTO?
            do {
                bijou = try store.bijou(id: link.bijouId)
                if bijou == nil { bijou = try await fetchMissing(link.bijouId) }
            } catch {
                continue   // offline or unreadable: the next run decides
            }
            // The link may have changed while the server answered (removed, added again).
            guard let current = try? store.calendarLink(bijouId: link.bijouId) else { continue }
            link = current
            var exists = events.eventExists(id: link.eventId)
            // Its identifier can change when the calendar syncs: found again by the Bijou's link, it is the same event.
            if !exists, let found = findWritable(url: self.link(link.bijouId), around: bijou?.startsAt ?? Date()) {
                link.eventId = found
                exists = true
                try? store.saveCalendarLink(link)
            }
            let state = bijou.map { CalendarSync.BijouState($0, server: server) }
            switch CalendarSync.decide(link: link, bijou: state, eventExists: exists) {
            case .none:
                break
            case .update:
                guard let bijou, let state else { break }
                do {
                    try events.updateEvent(id: link.eventId, to: BijouRules.calendarEvent(bijou, server: server))
                    link.fingerprint = state.fingerprint
                    try store.saveCalendarLink(link)
                } catch {}   // kept: retried on the next run
            case .delete:
                do {
                    try events.deleteEvent(id: link.eventId)
                } catch {
                    // Revoked meanwhile, or still there: keep the link, retried on the next run.
                    guard events.hasFullAccess, !events.eventExists(id: link.eventId) else { continue }
                }
                try? store.deleteCalendarLink(bijouId: link.bijouId)
            case .forget:
                try? store.deleteCalendarLink(bijouId: link.bijouId)
            }
        }
    }
}

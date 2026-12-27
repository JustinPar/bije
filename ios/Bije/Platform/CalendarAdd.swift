import BijeKit
import EventKit
import Foundation
import GRDB
import SwiftUI
#if os(iOS)
import EventKitUI
import UIKit
#else
import AppKit
#endif

/// The 📅 button (spec 2026-10-21-bijou-calendar-sync-design.md, #255). With full access to the calendar, the app
/// writes the event itself in the default calendar and keeps it in step with the Bijou (`CalendarReconciler`): updated
/// when the Bijou changes, deleted when it is cancelled, answered « Non » or gone. Without it, today's frozen copy:
/// iPhone, the system's « Nouvel événement » sheet (`EKEventEditViewController`, out of process, no permission); Mac,
/// a `.ics` file opened in Calendrier.
@MainActor
final class BijouCalendar {
    static let shared = BijouCalendar()

    static let failure = "Impossible d'ajouter ce Bijou à ton agenda."
    static let accessReason = "Pour mettre l'événement à jour tout seul si le Bijou change"
    static let noAccessNotice = "Sans accès à l'agenda, l'événement ne suivra pas les changements du Bijou."
    static let added = "Ajouté à ton agenda"

    let events = EventKitStore()
    /// One reconciler per account (multi-server): each follows its own Bijoux, in its own database, asking its own
    /// server. A 404 from one server never touches an event of another account's Bijou.
    private var followed: [String: Followed] = [:]
    private var calendarChanges: NSObjectProtocol?
    #if os(iOS)
    private var editDelegate: EditDelegate?
    #endif

    private struct Followed {
        let reconciler: CalendarReconciler
        let observation: Task<Void, Never>
        weak var live: LiveSession?
    }

    /// What 📅 does now.
    enum Access {
        /// Full access: written and followed.
        case full
        /// Never asked (or only write access, full access never asked by the app): explain, then ask.
        case ask
        /// Refused or restricted (or only write access once full access was refused): the frozen copy, with
        /// `noAccessNotice` and a way to the system's settings.
        case refused
    }

    /// The app asked for full access once: with write access only, the system refuses a second prompt at once, so
    /// 📅 goes straight to `refused`.
    private static let fullAccessAskedKey = "calendar.fullAccessAsked"

    var access: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .full
        case .notDetermined: return .ask
        case .writeOnly: return UserDefaults.standard.bool(forKey: Self.fullAccessAskedKey) ? .refused : .ask
        default: return .refused
        }
    }

    // MARK: Session

    /// An account's session started (launch, login, a silent push's launch): its links are reconciled now, then
    /// whenever the cached Bijoux they point to or the calendar change. Without a wake-up the app gets nothing in the
    /// background: the next launch catches up.
    func start(_ live: LiveSession, accountId: String) {
        stop(accountId: accountId)
        let reconciler = CalendarReconciler(store: live.store, events: events, server: live.serverURL) { [weak live] id in
            guard let live, !live.stopped else { throw CancellationError() }
            let bijou = try await live.refreshBijou(id: id)
            // Stopped meanwhile, `refreshBijou` answers nil: not a 404, nothing is decided.
            guard !live.stopped else { throw CancellationError() }
            return bijou
        }
        let observation = ValueObservation.tracking(Queries.linkedBijoux).removeDuplicates()
        let task = Task { [store = live.store] in
            do {
                for try await _ in observation.values(in: store.reader) { await reconciler.reconcile() }
            } catch {}
        }
        followed[accountId] = Followed(reconciler: reconciler, observation: task, live: live)
        guard calendarChanges == nil else { return }
        // An event deleted or moved by hand in Calendrier (also posted when the app comes back after such a change).
        calendarChanges = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: events.store,
                                                                 queue: .main) { _ in
            MainActor.assumeIsolated { BijouCalendar.shared.reconcile() }
        }
    }

    /// An account is gone: its Bijoux are no longer followed (its store drops the links, the events stay in the
    /// calendar).
    func stop(accountId: String) {
        guard let entry = followed.removeValue(forKey: accountId) else { return }
        entry.observation.cancel()
        if followed.isEmpty, let calendarChanges {
            NotificationCenter.default.removeObserver(calendarChanges)
            self.calendarChanges = nil
        }
    }

    func reconcile() {
        for entry in followed.values {
            let reconciler = entry.reconciler
            Task { await reconciler.reconcile() }
        }
    }

    /// The reconciler of a Bijou's account: the page's account, else the account whose session the page runs with.
    /// Nil when that account is not followed: nothing is done with another account's.
    private func reconciler(accountId: String?, live: LiveSession) -> CalendarReconciler? {
        if let accountId { return followed[accountId]?.reconciler }
        return followed.values.first { $0.live === live }?.reconciler
    }

    // MARK: 📅

    /// The page opened: an event of this Bijou already in the calendar (another device, the old 📅) shows
    /// « Dans mon agenda » and is followed from now on.
    func attachExisting(_ bijou: BijouDTO, accountId: String?, live: LiveSession) {
        reconciler(accountId: accountId, live: live)?.attachExisting(bijou)
    }

    /// The system's prompt for full access; false when refused.
    func requestAccess() async -> Bool {
        UserDefaults.standard.set(true, forKey: Self.fullAccessAskedKey)
        return (try? await events.store.requestFullAccessToEvents()) ?? false
    }

    /// « Ouvrir les Réglages »: the app's settings on the iPhone, the calendars' privacy pane on the Mac.
    func openSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        #else
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }

    /// Full access: written (or attached to an event already carrying the Bijou's link) and followed. Returns the
    /// message of a failure. « Dans mon agenda » on 📅 confirms it; VoiceOver hears `added`.
    func add(_ bijou: BijouDTO, accountId: String?, live: LiveSession) -> String? {
        guard let reconciler = reconciler(accountId: accountId, live: live) else { return Self.failure }
        do {
            try reconciler.add(bijou)
            AccessibilityNotification.Announcement(Self.added).post()
            return nil
        } catch {
            return Self.failure
        }
    }

    /// « Retirer de mon agenda ».
    func remove(bijouId: String, accountId: String?, live: LiveSession) -> String? {
        guard let reconciler = reconciler(accountId: accountId, live: live) else {
            return "Impossible de retirer ce Bijou de ton agenda."
        }
        do {
            try reconciler.remove(bijouId: bijouId)
            return nil
        } catch {
            return "Impossible de retirer ce Bijou de ton agenda."
        }
    }

    #if os(iOS)
    /// Without access: the copy that does not follow the Bijou. Returns the message to show when it could not.
    func frozenCopy(_ event: BijouRules.CalendarEvent, uid: String) -> String? {
        guard let top = Self.topController() else { return Self.failure }
        let ekEvent = EKEvent(eventStore: events.store)
        EventKitStore.fill(ekEvent, with: event)
        let controller = EKEventEditViewController()
        controller.eventStore = events.store
        controller.event = ekEvent
        let delegate = EditDelegate()
        editDelegate = delegate
        controller.editViewDelegate = delegate
        top.present(controller, animated: true)
        return nil
    }

    /// The controller on top of the key window, sheets included (the Bijou's page can be under one).
    private static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    /// UIKit calls it on the main thread.
    private final class EditDelegate: NSObject, EKEventEditViewDelegate {
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            MainActor.assumeIsolated {
                controller.dismiss(animated: true)
                BijouCalendar.shared.editDelegate = nil
            }
        }
    }
    #else
    /// Without access: the copy that does not follow the Bijou, a `.ics` file in the temporary folder opened in
    /// Calendrier, which shows its own window to add it (the iPhone's view controller does not exist on the Mac).
    /// Returns the message to show when it could not.
    func frozenCopy(_ event: BijouRules.CalendarEvent, uid: String) -> String? {
        let name = event.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).ics")
        do {
            try Data(BijouRules.ics(event, uid: uid).utf8).write(to: url, options: .atomic)
        } catch {
            return Self.failure
        }
        // False when no app opens calendar files.
        return NSWorkspace.shared.open(url) ? nil : Self.failure
    }
    #endif
}

/// The device's calendar through EventKit, for `CalendarReconciler`.
@MainActor
final class EventKitStore: EventStoreProtocol {
    let store = EKEventStore()

    private enum Failure: Error {
        case noCalendar, notSaved, missing
    }

    var hasFullAccess: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func eventExists(id: String) -> Bool {
        store.event(withIdentifier: id) != nil
    }

    /// A year either side of `date` (the Bijou may have moved since that event was written; a predicate spans at most
    /// four years).
    func findEvents(url: URL, around date: Date) -> [FoundEvent] {
        let year: TimeInterval = 365 * 24 * 3600
        let predicate = store.predicateForEvents(withStart: date.addingTimeInterval(-year),
                                                 end: date.addingTimeInterval(year), calendars: nil)
        let link = url.absoluteString
        return store.events(matching: predicate).compactMap { event in
            guard event.url?.absoluteString == link || event.notes?.contains(link) == true,
                  let id = event.eventIdentifier else { return nil }
            return FoundEvent(id: id, writable: event.calendar?.allowsContentModifications == true)
        }
    }

    func createEvent(_ event: BijouRules.CalendarEvent) throws -> String {
        guard let calendar = store.defaultCalendarForNewEvents else { throw Failure.noCalendar }
        let ekEvent = EKEvent(eventStore: store)
        ekEvent.calendar = calendar
        Self.fill(ekEvent, with: event)
        try store.save(ekEvent, span: .thisEvent, commit: true)
        guard let id = ekEvent.eventIdentifier else { throw Failure.notSaved }
        return id
    }

    func updateEvent(id: String, to event: BijouRules.CalendarEvent) throws {
        guard let ekEvent = store.event(withIdentifier: id) else { throw Failure.missing }
        Self.fill(ekEvent, with: event)
        try store.save(ekEvent, span: .thisEvent, commit: true)
    }

    func deleteEvent(id: String) throws {
        guard let ekEvent = store.event(withIdentifier: id) else { return }
        try store.remove(ekEvent, span: .thisEvent, commit: true)
    }

    /// The tracked fields only.
    static func fill(_ ekEvent: EKEvent, with event: BijouRules.CalendarEvent) {
        ekEvent.title = event.title
        ekEvent.startDate = event.start
        ekEvent.endDate = event.end
        ekEvent.location = event.location
        ekEvent.notes = event.notes
        ekEvent.url = event.url
    }
}

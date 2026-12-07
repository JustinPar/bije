import XCTest
@testable import BijeKit

/// A Bijou added with 📅 follows the Bijou (spec 2026-10-21-bijou-calendar-sync-design.md, #255): the shared decision
/// (`contract/cases/calendar_sync.json`), the fingerprint, the device's links and the reconciler on a fake calendar.
@MainActor
final class CalendarSyncTests: XCTestCase {
    private let server = URL(string: "https://bije.example")!
    private var store: Store!
    private var calendar: FakeEventStore!
    /// What `fetchMissing` answers for a Bijou gone from the cache: a Bijou, nil (404), or an error (offline).
    private var missing: (String) throws -> BijouDTO? = { _ in nil }
    private var fetched: [String] = []

    override func setUpWithError() throws {
        store = try Store.inMemory()
        calendar = FakeEventStore()
    }

    private func reconciler() -> CalendarReconciler {
        CalendarReconciler(store: store, events: calendar, server: server) { [unowned self] id in
            fetched.append(id)
            return try missing(id)
        }
    }

    private func bijou(_ id: String = "rob", title: String = "Les 30 ans de Rob", hours: Double = 48,
                       status: BijouStatus? = .going, cancelled: Bool = false, location: String? = "Chez Rob") -> BijouDTO {
        BijouDTO(id: id, conversationId: "c", ownerId: "lea", organizerIds: ["lea"], title: title, location: location,
                 startsAt: Make.t0.addingTimeInterval(hours * 3600), cancelledAt: cancelled ? Make.t0 : nil,
                 counts: BijouCounts(going: 1, maybe: 0, invited: 0), myStatus: status,
                 createdAt: Make.t0, updatedAt: Make.t0)
    }

    private func event(_ b: BijouDTO) -> BijouRules.CalendarEvent { BijouRules.calendarEvent(b, server: server) }

    /// The Bijou cached, added with 📅 on this device.
    @discardableResult
    private func added(_ b: BijouDTO) throws -> String {
        try store.saveFetched([b])
        try reconciler().add(b)
        return try XCTUnwrap(store.calendarLink(bijouId: b.id)?.eventId)
    }

    // MARK: Shared cases

    private struct Cases: Decodable {
        struct State: Decodable {
            let cancelled: Bool
            let my_status: String?
            let fingerprint: String
        }
        struct Link: Decodable { let fingerprint: String }
        struct Decide: Decodable {
            let name: String
            let link: Link?
            let bijou: State?
            let event_exists: Bool
            let action: String
        }
        let decide: [Decide]
    }

    func testDecideMatchesTheSharedCases() throws {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/calendar_sync.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url)).decide
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let link = item.link.map { CalendarLink(bijouId: "b", eventId: "e", fingerprint: $0.fingerprint) }
            let state = try item.bijou.map { state in
                CalendarSync.BijouState(cancelled: state.cancelled,
                                        myStatus: try state.my_status.map { try XCTUnwrap(BijouStatus(rawValue: $0)) },
                                        fingerprint: state.fingerprint)
            }
            XCTAssertEqual(CalendarSync.decide(link: link, bijou: state, eventExists: item.event_exists).rawValue,
                           item.action, item.name)
        }
    }

    // MARK: Fingerprint

    func testFingerprintFollowsOnlyTheTrackedFields() {
        let base = bijou()
        let print = CalendarSync.fingerprint(event(base))
        XCTAssertEqual(CalendarSync.fingerprint(event(base)), print)
        var banner = base
        banner.banner = BannerDTO(id: "m", width: 10, height: 10)
        banner.guestsCanInvite = true
        banner.counts = BijouCounts(going: 9, maybe: 9, invited: 9)
        XCTAssertEqual(CalendarSync.fingerprint(event(banner)), print)
        for changed in [bijou(title: "Rob a 30 ans"), bijou(hours: 49), bijou(location: nil)] {
            XCTAssertNotEqual(CalendarSync.fingerprint(event(changed)), print)
        }
        var described = base
        described.description = "Apporte un gâteau"
        XCTAssertNotEqual(CalendarSync.fingerprint(event(described)), print)
        var ended = base
        ended.endsAt = base.startsAt.addingTimeInterval(3 * 3600)
        XCTAssertNotEqual(CalendarSync.fingerprint(event(ended)), print)
    }

    // MARK: Links

    func testLinksSurviveASyncResetButNotALogout() throws {
        try store.saveCalendarLink(CalendarLink(bijouId: "rob", eventId: "e1", fingerprint: "f"))
        try store.purgeMirror()
        XCTAssertEqual(try store.calendarLinks().map(\.eventId), ["e1"])
        try store.wipeAll()
        XCTAssertEqual(try store.calendarLinks(), [])
    }

    func testLinkedBijouxFollowOnlyTheLinkedOnes() throws {
        try store.saveFetched([bijou(), bijou("beer", title: "Bière")])
        try store.saveCalendarLink(CalendarLink(bijouId: "rob", eventId: "e1", fingerprint: "f"))
        try store.saveCalendarLink(CalendarLink(bijouId: "gone", eventId: "e2", fingerprint: "f"))
        let linked = try store.reader.read(Queries.linkedBijoux)
        XCTAssertEqual(linked.map(\.link.bijouId), ["gone", "rob"])
        XCTAssertEqual(linked.map(\.bijou?.title), [nil, "Les 30 ans de Rob"])
    }

    // MARK: Adding

    func testAddCreatesTheEventAndLinksIt() throws {
        let b = bijou()
        let id = try added(b)
        XCTAssertEqual(calendar.events[id], event(b))
        XCTAssertEqual(try store.calendarLink(bijouId: "rob")?.fingerprint, CalendarSync.fingerprint(event(b)))
    }

    /// Review Focus 5: the Mac adds a Bijou the iPhone already put in the shared calendar (or a frozen copy of the
    /// old 📅): it attaches to that event, brought up to date, instead of writing a second one.
    func testAddAttachesToAnEventCarryingTheBijouLink() throws {
        let old = bijou(title: "Ancien nom")
        calendar.events["iphone"] = event(old)
        let b = bijou()
        let id = try added(b)
        XCTAssertEqual(id, "iphone")
        XCTAssertEqual(calendar.events.count, 1)
        XCTAssertEqual(calendar.events["iphone"], event(b))
        XCTAssertEqual(calendar.created, 0)
    }

    func testOpeningThePageAttachesToAnExistingEventWithoutCreatingOne() throws {
        let b = bijou()
        try store.saveFetched([b])
        let sync = reconciler()
        XCTAssertFalse(sync.attachExisting(b))
        XCTAssertNil(try store.calendarLink(bijouId: "rob"))
        XCTAssertEqual(calendar.created, 0)

        calendar.events["iphone"] = event(b)
        XCTAssertTrue(sync.attachExisting(b))
        XCTAssertEqual(try store.calendarLink(bijouId: "rob")?.eventId, "iphone")
    }

    /// A declined or cancelled Bijou is never attached on opening the page (that would delete a copy at once).
    func testOpeningThePageNeverAttachesWhatWouldBeDeleted() throws {
        for b in [bijou(status: .declined), bijou(cancelled: true)] {
            calendar.events["copy"] = event(b)
            XCTAssertFalse(reconciler().attachExisting(b))
            XCTAssertNil(try store.calendarLink(bijouId: b.id))
        }
    }

    func testRemoveDeletesTheEventAndTheLink() throws {
        let id = try added(bijou())
        try reconciler().remove(bijouId: "rob")
        XCTAssertNil(calendar.events[id])
        XCTAssertNil(try store.calendarLink(bijouId: "rob"))
    }

    // MARK: Reconciling

    func testUnchangedBijouWritesNothing() async throws {
        try added(bijou())
        await reconciler().reconcile()
        XCTAssertEqual(calendar.updated, 0)
    }

    /// Review Focus 3: several changes while the app was closed make one update, with the latest values.
    func testSeveralChangesMakeOneUpdateWithTheLatestValues() async throws {
        let id = try added(bijou())
        try store.saveFetched([bijou(title: "Rob a 30 ans", hours: 50)])
        try store.saveFetched([bijou(title: "Rob a 30 ans !", hours: 51, location: "Au parc")])
        await reconciler().reconcile()
        XCTAssertEqual(calendar.updated, 1)
        XCTAssertEqual(calendar.events[id]?.title, "💎 Rob a 30 ans !")
        XCTAssertEqual(calendar.events[id]?.location, "Au parc")
        XCTAssertEqual(try store.calendarLink(bijouId: "rob")?.fingerprint,
                       CalendarSync.fingerprint(event(bijou(title: "Rob a 30 ans !", hours: 51, location: "Au parc"))))
        await reconciler().reconcile()
        XCTAssertEqual(calendar.updated, 1)
    }

    func testMaybeKeepsTheEvent() async throws {
        let id = try added(bijou())
        try store.saveFetched([bijou(status: .maybe)])
        await reconciler().reconcile()
        XCTAssertNotNil(calendar.events[id])
    }

    func testCancelledOrDeclinedDeletesTheEvent() async throws {
        for changed in [bijou(cancelled: true), bijou(status: .declined)] {
            let id = try added(bijou())
            try store.saveFetched([changed])
            await reconciler().reconcile()
            XCTAssertNil(calendar.events[id])
            XCTAssertNil(try store.calendarLink(bijouId: "rob"))
        }
    }

    /// Review Focus 2: deleted by hand in the calendar app, the link is forgotten and nothing is recreated.
    func testEventDeletedByHandIsForgottenNeverRecreated() async throws {
        let id = try added(bijou())
        calendar.events[id] = nil
        try store.saveFetched([bijou(title: "Rob a 30 ans")])
        await reconciler().reconcile()
        XCTAssertNil(try store.calendarLink(bijouId: "rob"))
        XCTAssertEqual(calendar.created, 1)
        XCTAssertTrue(calendar.events.isEmpty)
    }

    /// The event's identifier can change when the calendar syncs: found again by the Bijou's link, it is relinked.
    func testEventFoundAgainByItsLinkIsRelinked() async throws {
        let id = try added(bijou())
        calendar.events["new-id"] = calendar.events.removeValue(forKey: id)
        try store.saveFetched([bijou(title: "Rob a 30 ans")])
        await reconciler().reconcile()
        XCTAssertEqual(try store.calendarLink(bijouId: "rob")?.eventId, "new-id")
        XCTAssertEqual(calendar.events["new-id"]?.title, "💎 Rob a 30 ans")
    }

    /// Review Focus 1: access refused or revoked later: nothing is read or written, the links stay.
    func testWithoutAccessNothingIsWrittenAndLinksStay() async throws {
        let id = try added(bijou())
        calendar.access = false
        calendar.events[id] = nil
        try store.saveFetched([bijou(cancelled: true)])
        await reconciler().reconcile()
        XCTAssertEqual(calendar.updated + calendar.deleted, 0)
        XCTAssertNotNil(try store.calendarLink(bijouId: "rob"))
        XCTAssertThrowsError(try reconciler().add(bijou()))
    }

    /// Review Focus 4: a Bijou gone from the cache is asked of the server; a 404 deletes the event.
    func testBijouGoneFromTheServerDeletesTheEvent() async throws {
        let id = try added(bijou())
        try store.deleteBijou(id: "rob")
        missing = { _ in nil }
        await reconciler().reconcile()
        XCTAssertEqual(fetched, ["rob"])
        XCTAssertNil(calendar.events[id])
        XCTAssertNil(try store.calendarLink(bijouId: "rob"))
    }

    /// Only out of a page the list replaced (or a sync reset): the server still has it, the event stays.
    func testBijouOnlyGoneFromTheCacheKeepsTheEvent() async throws {
        let id = try added(bijou())
        try store.deleteBijou(id: "rob")
        missing = { _ in self.bijou(title: "Rob a 30 ans") }
        await reconciler().reconcile()
        XCTAssertEqual(calendar.events[id]?.title, "💎 Rob a 30 ans")
        XCTAssertNotNil(try store.calendarLink(bijouId: "rob"))
    }

    func testOfflineKeepsEverything() async throws {
        let id = try added(bijou())
        try store.deleteBijou(id: "rob")
        missing = { _ in throw URLError(.notConnectedToInternet) }
        await reconciler().reconcile()
        XCTAssertNotNil(calendar.events[id])
        XCTAssertNotNil(try store.calendarLink(bijouId: "rob"))
    }

    func testAFailedUpdateKeepsTheLinkForTheNextRun() async throws {
        let id = try added(bijou())
        try store.saveFetched([bijou(title: "Rob a 30 ans")])
        calendar.failWrites = true
        await reconciler().reconcile()
        XCTAssertNotEqual(try store.calendarLink(bijouId: "rob")?.fingerprint,
                          CalendarSync.fingerprint(event(bijou(title: "Rob a 30 ans"))))
        calendar.failWrites = false
        await reconciler().reconcile()
        XCTAssertEqual(calendar.events[id]?.title, "💎 Rob a 30 ans")
    }

    /// The read-only « Agenda Bije » subscription carries the same link: never attached to, 📅 writes its own event.
    func testAReadOnlySubscriptionEventIsNeverAttachedTo() async throws {
        let b = bijou()
        calendar.events["agenda-bije"] = event(b)
        calendar.readOnly = ["agenda-bije"]
        try store.saveFetched([b])
        XCTAssertFalse(reconciler().attachExisting(b))
        let id = try added(b)
        XCTAssertNotEqual(id, "agenda-bije")
        XCTAssertEqual(calendar.created, 1)

        // Its identifier changed on a sync: never relinked to the subscription's copy.
        calendar.events[id] = nil
        await reconciler().reconcile()
        XCTAssertNil(try store.calendarLink(bijouId: "rob"))
    }

    func testAFailedDeleteKeepsTheLinkForTheNextRun() async throws {
        let id = try added(bijou())
        try store.saveFetched([bijou(cancelled: true)])
        calendar.failWrites = true
        await reconciler().reconcile()
        XCTAssertNotNil(try store.calendarLink(bijouId: "rob"))
        calendar.failWrites = false
        await reconciler().reconcile()
        XCTAssertNil(calendar.events[id])
        XCTAssertNil(try store.calendarLink(bijouId: "rob"))
    }
}

/// A calendar in memory: events by identifier, found again by the Bijou's link (their URL).
@MainActor
private final class FakeEventStore: EventStoreProtocol {
    var access = true
    var failWrites = false
    var events: [String: BijouRules.CalendarEvent] = [:]
    private(set) var created = 0
    private(set) var updated = 0
    private(set) var deleted = 0
    private var next = 0

    var hasFullAccess: Bool { access }

    func eventExists(id: String) -> Bool { events[id] != nil }

    /// Events of the read-only « Agenda Bije » subscription.
    var readOnly: Set<String> = []

    func findEvents(url: URL, around date: Date) -> [FoundEvent] {
        events.filter { $0.value.url == url }.keys.sorted()
            .map { FoundEvent(id: $0, writable: !readOnly.contains($0)) }
    }

    func createEvent(_ event: BijouRules.CalendarEvent) throws -> String {
        if failWrites { throw URLError(.cannotCreateFile) }
        next += 1
        created += 1
        events["e\(next)"] = event
        return "e\(next)"
    }

    func updateEvent(id: String, to event: BijouRules.CalendarEvent) throws {
        if failWrites || readOnly.contains(id) { throw URLError(.cannotWriteToFile) }
        updated += 1
        events[id] = event
    }

    func deleteEvent(id: String) throws {
        if failWrites || readOnly.contains(id) { throw URLError(.cannotRemoveFile) }
        deleted += 1
        events[id] = nil
    }
}

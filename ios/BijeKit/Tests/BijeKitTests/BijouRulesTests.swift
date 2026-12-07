import XCTest
@testable import BijeKit

/// Bijoux rules and labels (`contract/cases/bijoux.json`, read by every client) and the pure helpers around them.
final class BijouRulesTests: XCTestCase {
    private struct Cases: Decodable {
        struct Validation: Decodable {
            let now: String, title: String, startsAt: String?, endsAt: String?, location: String?, description: String?
            let originalStartsAt: String?, errors: [String]?
        }
        struct Past: Decodable { let now: String, startsAt: String, endsAt: String?, past: Bool }
        struct Row: Decodable { let nowLocal: String, startsLocal: String, going: Int, label: String }
        struct Badge: Decodable { let startsLocal: String, badge: String }
        struct Detail: Decodable { let nowLocal: String, startsLocal: String, endsLocal: String?, label: String }
        struct Section: Decodable { let nowLocal: String, startsLocal: String, section: String }
        struct Going: Decodable { let count: Int, label: String }
        struct Names: Decodable { let names: [String], total: Int, verb: String, label: String }
        struct Tag: Decodable { let myStatus: String?, cancelled: Bool, past: Bool, tag: String? }
        struct Counts: Decodable { let going: Int, maybe: Int, invited: Int, label: String }
        struct Organizers: Decodable { let names: [String], visibility: String, label: String }
        struct Button: Decodable { let myStatus: String?, label: String }
        struct Header: Decodable { let header: String, author: String, mine: Bool, label: String }
        struct Preview: Decodable { let title: String, label: String }
        let validation: [Validation], validationEdit: [Validation], validationMessages: [String: String]
        let past: [Past], rowLabel: [Row], dateBadge: [Badge], detailLabel: [Detail], section: [Section]
        let going: [Going], names: [Names], tag: [Tag], countsLine: [Counts], organizersLine: [Organizers]
        let responseButton: [Button], cardHeader: [Header], preview: [Preview]
    }

    private let paris = TimeZone(identifier: "Europe/Paris")!
    private lazy var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = paris
        c.locale = Locale(identifier: "fr_FR")
        return c
    }()

    private func cases() throws -> Cases {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/bijoux.json")
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Cases.self, from: Data(contentsOf: url))
    }

    /// `TITLE_n`, `LOCATION_n`, `DESCRIPTION_n` stand for n times « a ».
    private func expand(_ text: String?) -> String {
        guard let text else { return "" }
        for prefix in ["TITLE_", "LOCATION_", "DESCRIPTION_"] where text.hasPrefix(prefix) {
            if let n = Int(text.dropFirst(prefix.count)) { return String(repeating: "a", count: n) }
        }
        return text
    }

    private func utc(_ text: String) -> Date { Timestamp.parse(text)! }

    /// A naive local time (« 2026-10-24T21:00 ») in Paris.
    private func local(_ text: String) -> Date {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = paris
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f.date(from: text)!
    }

    private func status(_ raw: String?) -> BijouStatus? { raw.flatMap(BijouStatus.init(rawValue:)) }

    func testValidationCases() throws {
        let cases = try cases()
        XCTAssertFalse(cases.validation.isEmpty)
        for c in cases.validation {
            let got = BijouRules.validate(
                title: expand(c.title), startsAt: c.startsAt.map(utc), endsAt: c.endsAt.map(utc),
                location: expand(c.location), description: expand(c.description), originalStartsAt: nil,
                now: utc(c.now))
            XCTAssertEqual(got.map(\.rawValue), c.errors, "\(c.title) \(c.startsAt ?? "")")
        }
        for c in cases.validationEdit {
            let got = BijouRules.validate(
                title: c.title, startsAt: c.startsAt.map(utc), endsAt: nil, location: "", description: "",
                originalStartsAt: c.originalStartsAt.map(utc), now: utc(c.now))
            XCTAssertEqual(got.map(\.rawValue), c.errors, "edit \(c.title) \(c.startsAt ?? "")")
        }
        for (code, text) in cases.validationMessages {
            XCTAssertEqual(BijouRules.FormError(rawValue: code)?.message, text, code)
        }
        XCTAssertEqual(cases.validationMessages.count, BijouRules.FormError.allCases.count)
    }

    func testStartMissing() {
        let now = utc("2026-10-20T10:00:00Z")
        XCTAssertEqual(
            BijouRules.validate(title: "A", startsAt: nil, endsAt: nil, location: "", description: "",
                                originalStartsAt: nil, now: now), [.startMissing])
    }

    func testPastCases() throws {
        for c in try cases().past {
            XCTAssertEqual(BijouRules.isPast(start: utc(c.startsAt), end: c.endsAt.map(utc), now: utc(c.now)), c.past, c.now)
        }
    }

    func testRowLabelCases() throws {
        for c in try cases().rowLabel {
            XCTAssertEqual(BijouRules.rowLabel(local(c.startsLocal), going: c.going, now: local(c.nowLocal), calendar: calendar),
                           c.label)
        }
    }

    func testDateBadgeCases() throws {
        for c in try cases().dateBadge {
            let pill = BijouRules.pill(local(c.startsLocal), calendar: calendar)
            XCTAssertEqual("\(pill.weekday) \(pill.day)", c.badge)
        }
    }

    func testDetailLabelCases() throws {
        for c in try cases().detailLabel {
            XCTAssertEqual(
                BijouRules.dateLine(start: local(c.startsLocal), end: c.endsLocal.map(local), now: local(c.nowLocal),
                                    calendar: calendar), c.label)
        }
    }

    func testSectionCases() throws {
        for c in try cases().section {
            XCTAssertEqual(BijouRules.section(local(c.startsLocal), now: local(c.nowLocal), calendar: calendar), c.section,
                           c.startsLocal)
        }
    }

    func testGoingNamesAndTagCases() throws {
        let cases = try cases()
        for c in cases.going { XCTAssertEqual(BijouRules.goingLabel(c.count), c.label) }
        for c in cases.names {
            let verb: BijouRules.NamesVerb = c.verb == "keen" ? .isKeen : .participate
            XCTAssertEqual(BijouRules.names(c.names, total: c.total, verb: verb), c.label)
        }
        for c in cases.tag {
            XCTAssertEqual(BijouRules.tag(myStatus: status(c.myStatus), cancelled: c.cancelled, past: c.past), c.tag,
                           "\(c.myStatus ?? "nil") \(c.cancelled) \(c.past)")
        }
    }

    func testCardTextCases() throws {
        let cases = try cases()
        for c in cases.countsLine {
            XCTAssertEqual(BijouRules.countsLine(BijouCounts(going: c.going, maybe: c.maybe, invited: c.invited)), c.label)
        }
        for c in cases.organizersLine {
            let visibility: BijouVisibility = c.visibility == "public" ? .public_ : .private_
            XCTAssertEqual(BijouRules.organizersLine(names: c.names, visibility: visibility), c.label)
        }
        for c in cases.responseButton { XCTAssertEqual(BijouRules.responseButton(status(c.myStatus)), c.label) }
        for c in cases.cardHeader {
            XCTAssertEqual(BijouRules.cardHeader(header: c.header, authorName: c.author, mine: c.mine), c.label)
        }
        for c in cases.preview { XCTAssertEqual(BijouRules.preview(title: c.title), c.label) }
    }

    // MARK: Rights

    private let me = "me"
    private func bijou(_ visibility: BijouVisibility = .private_, guestsCanInvite: Bool = false,
                       my: BijouStatus? = nil, owner: String = "owner", organizers: [String] = ["owner"],
                       cancelled: Bool = false, start: Date = Make.t0.addingTimeInterval(86400)) -> BijouDTO {
        BijouDTO(id: "b1", conversationId: "c1", ownerId: owner, organizerIds: organizers, title: "Les 30 ans de Rob",
                 startsAt: start, visibility: visibility, guestsCanInvite: guestsCanInvite,
                 cancelledAt: cancelled ? Make.t0 : nil, counts: BijouCounts(going: 0, maybe: 0, invited: 0),
                 myStatus: my, createdAt: Make.t0, updatedAt: Make.t0)
    }

    func testRights() {
        let now = Make.t0
        XCTAssertFalse(BijouRules.canInvite(bijou(my: .invited), me: me, now: now))
        XCTAssertTrue(BijouRules.canInvite(bijou(my: .invited, organizers: ["owner", me]), me: me, now: now))
        XCTAssertTrue(BijouRules.canInvite(bijou(guestsCanInvite: true, my: .invited), me: me, now: now))
        XCTAssertTrue(BijouRules.canInvite(bijou(guestsCanInvite: true, my: .maybe), me: me, now: now))
        XCTAssertFalse(BijouRules.canInvite(bijou(guestsCanInvite: true, my: .declined), me: me, now: now))
        XCTAssertFalse(BijouRules.canInvite(bijou(guestsCanInvite: true, my: nil), me: me, now: now))
        XCTAssertTrue(BijouRules.canInvite(bijou(.public_, my: nil), me: me, now: now))
        XCTAssertTrue(BijouRules.isOrganizer(bijou(organizers: ["owner", me]), me: me))
        XCTAssertFalse(BijouRules.isOrganizer(bijou(), me: me))

        XCTAssertFalse(BijouRules.canDecline(bijou(owner: me, organizers: [me]), me: me))
        XCTAssertTrue(BijouRules.canDecline(bijou(organizers: ["owner", me]), me: me))

        XCTAssertTrue(BijouRules.canRespond(bijou(), now: now))
        XCTAssertFalse(BijouRules.canRespond(bijou(cancelled: true), now: now))
        XCTAssertFalse(BijouRules.canRespond(bijou(start: now.addingTimeInterval(-7 * 3600)), now: now))

        XCTAssertNil(BijouRules.inviteAllDefault(bijou(.public_), me: me, now: now))
        XCTAssertEqual(BijouRules.inviteAllDefault(bijou(organizers: ["owner", me]), me: me, now: now), true)
        XCTAssertEqual(BijouRules.inviteAllDefault(bijou(guestsCanInvite: true, my: .going), me: me, now: now), false)
        XCTAssertNil(BijouRules.inviteAllDefault(bijou(my: .going), me: me, now: now))
    }

    /// « Désinviter » (#271): an organizer, on an open Bijou, anyone but the owner and themselves; on a public Bijou,
    /// not someone who already said « Non ».
    func testUninviteRights() {
        let now = Make.t0
        func with(_ b: BijouDTO, _ responses: [(String, BijouStatus)]) -> BijouDTO {
            var b = b
            b.responses = responses.map { BijouResponseDTO(userId: $0.0, status: $0.1) }
            return b
        }
        let rows: [(String, BijouStatus)] = [("owner", .going), (me, .going), ("ana", .going), ("bob", .maybe),
                                             ("cyd", .invited), ("dan", .declined)]
        let mine = with(bijou(organizers: ["owner", me]), rows)
        for id in ["ana", "bob", "cyd", "dan"] {
            XCTAssertTrue(BijouRules.canUninvite(mine, userId: id, me: me, now: now), id)
        }
        XCTAssertFalse(BijouRules.canUninvite(mine, userId: "owner", me: me, now: now))
        XCTAssertFalse(BijouRules.canUninvite(mine, userId: me, me: me, now: now))
        XCTAssertFalse(BijouRules.canUninvite(mine, userId: "nobody", me: me, now: now))
        XCTAssertTrue(BijouRules.canUninvite(with(bijou(owner: me, organizers: [me]), rows), userId: "ana", me: me, now: now))
        XCTAssertFalse(BijouRules.canUninvite(with(bijou(), rows), userId: "ana", me: me, now: now), "a guest")
        let open = with(bijou(.public_, organizers: ["owner", me]), rows)
        XCTAssertFalse(BijouRules.canUninvite(open, userId: "dan", me: me, now: now), "already « Non »")
        XCTAssertTrue(BijouRules.canUninvite(open, userId: "cyd", me: me, now: now))
        for closed in [bijou(organizers: ["owner", me], cancelled: true),
                       bijou(organizers: ["owner", me], start: now.addingTimeInterval(-7 * 3600))] {
            XCTAssertFalse(BijouRules.canUninvite(with(closed, rows), userId: "ana", me: me, now: now))
        }

        XCTAssertTrue(BijouRules.uninviteNeedsConfirmation(.going))
        XCTAssertTrue(BijouRules.uninviteNeedsConfirmation(.maybe))
        XCTAssertFalse(BijouRules.uninviteNeedsConfirmation(.invited))
        XCTAssertFalse(BijouRules.uninviteNeedsConfirmation(.declined))
        XCTAssertEqual(BijouRules.uninviteQuestion(name: "Gabou"), "Retirer Gabou du Bijou ?")
        XCTAssertEqual(BijouRules.uninviteWarning(name: "Gabou"), "Gabou sera prévenu.")
    }

    /// A closed Bijou (cancelled or over) is neither invited to nor shared, whoever asks.
    func testAClosedBijouCannotBeInvitedToOrShared() {
        let now = Make.t0
        let over = now.addingTimeInterval(-7 * 3600)
        for closed in [bijou(.public_, cancelled: true), bijou(organizers: ["owner", me], cancelled: true),
                       bijou(guestsCanInvite: true, my: .going, cancelled: true),
                       bijou(.public_, start: over), bijou(organizers: ["owner", me], start: over),
                       bijou(guestsCanInvite: true, my: .going, start: over)] {
            XCTAssertFalse(BijouRules.canInvite(closed, me: me, now: now))
            XCTAssertFalse(BijouRules.canShare(closed, me: me, now: now))
            XCTAssertNil(BijouRules.inviteAllDefault(closed, me: me, now: now))
        }
        XCTAssertTrue(BijouRules.canShare(bijou(organizers: ["owner", me]), me: me, now: now))
    }

    /// A card in a conversation: every full card opens the Bijou, « Participer » only while answers are open.
    func testCardButtons() {
        XCTAssertEqual(BijouRules.cardButtons(visible: true, cancelled: false, past: false),
                       BijouRules.CardButtons(answer: true, open: true))
        XCTAssertEqual(BijouRules.cardButtons(visible: true, cancelled: true, past: false),
                       BijouRules.CardButtons(answer: false, open: true), "cancelled: it opens only")
        XCTAssertEqual(BijouRules.cardButtons(visible: true, cancelled: false, past: true),
                       BijouRules.CardButtons(answer: false, open: true), "over: it opens only")
        XCTAssertEqual(BijouRules.cardButtons(visible: false, cancelled: false, past: false),
                       BijouRules.CardButtons(answer: false, open: false), "reduced card: neither")
        XCTAssertEqual(BijouRules.cardButtons(visible: false, cancelled: true, past: false),
                       BijouRules.CardButtons(answer: false, open: false))
    }

    func testBadgeCount() {
        let now = Make.t0
        let past = now.addingTimeInterval(-7 * 3600)
        let list = [
            bijou(my: .invited),
            bijou(my: .invited, cancelled: true),
            bijou(my: .going),
            bijou(my: .invited, start: past),
        ]
        XCTAssertEqual(BijouRules.badgeCount(list, now: now), 1)
    }

    /// The upcoming list: consecutive Bijoux under one heading, in the list's order.
    func testListSectionsGroupConsecutiveHeadings() {
        let now = local("2026-10-20T10:00")
        var beer = bijou(start: local("2026-10-21T20:00"))
        beer.id = "beer"
        var rob = bijou(start: local("2026-10-24T21:00"))
        rob.id = "rob"
        var barn = bijou(start: local("2026-11-08T11:00"))
        barn.id = "barn"
        var tonight = bijou(start: local("2026-10-20T21:00"))
        tonight.id = "tonight"
        let sections = BijouRules.listSections([tonight, beer, rob, barn], now: now, calendar: calendar)
        XCTAssertEqual(sections.map(\.title), ["Aujourd'hui", "Cette semaine", "Novembre"])
        XCTAssertEqual(sections.map { $0.bijoux.map(\.id) }, [["tonight"], ["beer", "rob"], ["barn"]])
        XCTAssertTrue(BijouRules.listSections([], now: now, calendar: calendar).isEmpty)
    }

    /// The list tags' text is AA on their own tint, over the screen background of each mode.
    func testTagColoursAreReadableOnTheirTint() {
        for tone in BijouRules.TagTone.allCases {
            let pair = tone.colors
            let light = pair.light.blended(alpha: BijouRules.TagTone.tintOpacity, over: .white)
            let dark = pair.dark.blended(alpha: BijouRules.TagTone.tintOpacity, over: .black)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(pair.light, light), Contrast.aaText, "\(tone) light")
            XCTAssertGreaterThanOrEqual(Contrast.ratio(pair.dark, dark), Contrast.aaText, "\(tone) dark")
        }
        XCTAssertEqual(BijouRules.TagTone(myStatus: .invited, cancelled: false), .invite)
        XCTAssertEqual(BijouRules.TagTone(myStatus: .going, cancelled: false), .going)
        XCTAssertEqual(BijouRules.TagTone(myStatus: .maybe, cancelled: false), .neutral)
        XCTAssertEqual(BijouRules.TagTone(myStatus: .declined, cancelled: false), .neutral)
        XCTAssertEqual(BijouRules.TagTone(myStatus: .going, cancelled: true), .neutral)
    }

    /// #245: « Non » shows in the list like « Peut-être », once over too, in grey.
    func testDeclinedTag() {
        XCTAssertEqual(BijouRules.tag(myStatus: .declined, cancelled: false, past: false), "Non")
        XCTAssertEqual(BijouRules.tag(myStatus: .declined, cancelled: false, past: true), "Non")
        XCTAssertEqual(BijouRules.tag(myStatus: .declined, cancelled: true, past: false), "Annulé")
        XCTAssertNil(BijouRules.tag(myStatus: nil, cancelled: false, past: false))
    }

    // MARK: Calendar

    private func rob() -> BijouDTO {
        var b = bijou(start: utc("2026-10-24T19:00:00Z"))
        b.id = "11111111-1111-4111-8111-111111111111"
        return b
    }

    func testCalendarEventDefaultsToTwoHours() throws {
        let server = URL(string: "https://bije.pariente.org")!
        var b = rob()
        let e = BijouRules.calendarEvent(b, server: server)
        XCTAssertEqual(e.title, "💎 Les 30 ans de Rob")
        XCTAssertEqual(e.end, e.start.addingTimeInterval(7200))
        XCTAssertNil(e.location)
        XCTAssertEqual(e.notes, "https://bije.pariente.org/b/\(b.id)")
        XCTAssertEqual(e.url.absoluteString, "https://bije.pariente.org/b/\(b.id)")
        XCTAssertEqual(AppLink(url: e.url, server: server), .bijou(b.id), "the event's link opens the app")
        b.description = "Apportez un gâteau"
        b.location = "Le Perchoir"
        b.endsAt = utc("2026-10-24T22:00:00Z")
        let full = BijouRules.calendarEvent(b, server: server)
        XCTAssertEqual(full.end, utc("2026-10-24T22:00:00Z"))
        XCTAssertEqual(full.location, "Le Perchoir")
        XCTAssertEqual(full.notes, "Apportez un gâteau\n\nhttps://bije.pariente.org/b/\(b.id)")
        XCTAssertEqual(BijouRules.uid(bijouId: b.id, server: server), "\(b.id)@bije.pariente.org")
        XCTAssertEqual(BijouRules.uid(bijouId: "x", server: URL(string: "http://localhost:8080")!), "x@localhost:8080")
    }

    func testIcsMatchesTheServerFeed() throws {
        let server = URL(string: "https://bije.pariente.org")!
        var b = rob()
        b.description = String(repeating: "a, b; ", count: 40)
        b.location = "Chez Rob, Lyon"
        let e = BijouRules.calendarEvent(b, server: server)
        let text = BijouRules.ics(e, uid: BijouRules.uid(bijouId: b.id, server: server), now: utc("2026-10-20T09:15:30Z"))
        XCTAssertTrue(text.hasPrefix("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Bije//Bijoux//FR\r\n"))
        XCTAssertTrue(text.hasSuffix("END:VEVENT\r\nEND:VCALENDAR\r\n"))
        let lines = text.components(separatedBy: "\r\n").dropLast()
        XCTAssertFalse(text.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        for line in lines { XCTAssertLessThanOrEqual(line.utf8.count, 75, line) }
        XCTAssertTrue(lines.contains { $0.hasPrefix(" ") })
        XCTAssertTrue(lines.contains("UID:\(b.id)@bije.pariente.org"))
        XCTAssertTrue(lines.contains("DTSTAMP:20261020T091530Z"))
        XCTAssertTrue(lines.contains("DTSTART:20261024T190000Z"))
        XCTAssertTrue(lines.contains("DTEND:20261024T210000Z"))
        XCTAssertTrue(lines.contains("SUMMARY:💎 Les 30 ans de Rob"))
        XCTAssertTrue(lines.contains("LOCATION:Chez Rob\\, Lyon"))
        XCTAssertTrue(lines.contains("STATUS:CONFIRMED"))
        // Unfolded, the description escapes `,` `;` and the blank line.
        let unfolded = text.replacingOccurrences(of: "\r\n ", with: "")
        XCTAssertTrue(unfolded.contains("DESCRIPTION:a\\, b\\; a\\, b\\; "))
        XCTAssertTrue(unfolded.contains("\\n\\nhttps://bije.pariente.org/b/\(b.id)\r\n"))
        XCTAssertTrue(unfolded.contains("URL:https://bije.pariente.org/b/\(b.id)\r\n"))
    }

    func testIcsFoldsAtUtf8Boundaries() {
        let e = BijouRules.CalendarEvent(title: String(repeating: "é", count: 60), start: Make.t0,
                                         end: Make.t0.addingTimeInterval(60), location: nil, notes: "n",
                                         url: URL(string: "https://x.test/b/1")!)
        let text = BijouRules.ics(e, uid: "1@x.test", now: Make.t0)
        for line in text.components(separatedBy: "\r\n") { XCTAssertLessThanOrEqual(line.utf8.count, 75) }
        XCTAssertTrue(text.replacingOccurrences(of: "\r\n ", with: "")
            .contains("SUMMARY:" + String(repeating: "é", count: 60)))
    }

    func testGoogleAndMapsURLs() {
        let e = BijouRules.CalendarEvent(title: "💎 Rob & Co", start: utc("2026-10-24T19:00:00Z"),
                                         end: utc("2026-10-24T21:00:00Z"), location: "Le Perchoir, Paris",
                                         notes: "a+b\n\nhttps://bije.pariente.org/b/1",
                                         url: URL(string: "https://bije.pariente.org/b/1")!)
        let url = BijouRules.googleTemplateURL(e).absoluteString
        XCTAssertTrue(url.hasPrefix("https://calendar.google.com/calendar/render?action=TEMPLATE&"))
        XCTAssertTrue(url.contains("dates=20261024T190000Z/20261024T210000Z"))
        XCTAssertTrue(url.contains("text=%F0%9F%92%8E%20Rob%20%26%20Co"))
        XCTAssertTrue(url.contains("location=Le%20Perchoir%2C%20Paris"))
        XCTAssertTrue(url.contains("details=a%2Bb%0A%0Ahttps%3A%2F%2Fbije.pariente.org%2Fb%2F1"))

        let sub = BijouRules.googleSubscribeURL(webcal: "webcal://bije.pariente.org/agenda/tok.ics").absoluteString
        XCTAssertEqual(sub, "https://calendar.google.com/calendar/r?cid=webcal%3A%2F%2Fbije.pariente.org%2Fagenda%2Ftok.ics")

        XCTAssertEqual(BijouRules.mapsURL("Le Perchoir, Paris").absoluteString, "http://maps.apple.com/?q=Le%20Perchoir%2C%20Paris")
    }

    // MARK: Detail page

    func testDiscussionOpensOnceAnswered() {
        XCTAssertFalse(BijouRules.canOpenDiscussion(nil))
        XCTAssertFalse(BijouRules.canOpenDiscussion(.invited))
        XCTAssertFalse(BijouRules.canOpenDiscussion(.declined))
        XCTAssertTrue(BijouRules.canOpenDiscussion(.going))
        XCTAssertTrue(BijouRules.canOpenDiscussion(.maybe))
    }

    func testResponseChoices() {
        XCTAssertEqual(BijouRules.responseChoices(bijou(my: .invited), me: me), [.going, .maybe, .declined])
        XCTAssertEqual(BijouRules.responseChoices(bijou(my: .going, owner: me, organizers: [me]), me: me), [.going, .maybe])
        XCTAssertEqual(BijouRules.choiceLabel(.going), "Je participe")
        XCTAssertEqual(BijouRules.choiceLabel(.maybe), "Peut-être")
        XCTAssertEqual(BijouRules.choiceLabel(.declined), "Non")
        // Only an organizer who is not the owner loses something by saying « Non ».
        XCTAssertTrue(BijouRules.declineNeedsConfirmation(bijou(my: .going, organizers: ["owner", me]), me: me))
        XCTAssertFalse(BijouRules.declineNeedsConfirmation(bijou(my: .going), me: me))
    }

    /// The people by answer: « Non » listed last, empty sections left out, the order of `responses` kept.
    func testPeopleSections() {
        var b = bijou()
        b.responses = [BijouResponseDTO(userId: "a", status: .going), BijouResponseDTO(userId: "b", status: .declined),
                       BijouResponseDTO(userId: "c", status: .invited), BijouResponseDTO(userId: "d", status: .going)]
        let sections = BijouRules.peopleSections(b.responses)
        XCTAssertEqual(sections.map(\.title), ["Je participe", "Sans réponse", "Non"])
        XCTAssertEqual(sections.map(\.userIds), [["a", "d"], ["c"], ["b"]])
        XCTAssertEqual(sections.map(\.status), [.going, .invited, .declined])
    }

    /// Faces: the first three who go; the line counts every one of them.
    func testGoingFacesAndCounterLabels() {
        var b = bijou()
        b.responses = ["a", "b", "c", "d"].map { BijouResponseDTO(userId: $0, status: .going) }
            + [BijouResponseDTO(userId: "m", status: .maybe)]
        XCTAssertEqual(BijouRules.goingFaces(b), ["a", "b", "c"])
        XCTAssertEqual(BijouRules.counterLabels(BijouCounts(going: 1, maybe: 0, invited: 2)),
                       ["participe", "peut-être", "sans réponse"])
        XCTAssertEqual(BijouRules.counterLabels(BijouCounts(going: 8, maybe: 3, invited: 5)),
                       ["participent", "peut-être", "sans réponse"])
    }

    func testBijouErrorsSpeakFrench() {
        XCTAssertEqual(UserFacingError.message(for: BijouError.closed), "Ce Bijou n'accepte plus de réponses.")
        XCTAssertEqual(UserFacingError.message(for: BijouError.ended), "Ce Bijou est terminé ou annulé.")
        XCTAssertEqual(UserFacingError.message(for: BijouError.unavailable), "Ce Bijou n'est plus disponible.")
    }

    /// Up to three names are written out; past three, two names and « N autres » (the shared `names` cases).
    func testNamesLine() {
        XCTAssertEqual(BijouRules.namesLine(["Justin", "Gabou", "Rom1"], total: 3, verb: .isKeen),
                       "Justin, Gabou et Rom1 sont chauds")
        XCTAssertEqual(BijouRules.namesLine(["Justin", "Gabou", "Rom1"], total: 8, verb: .participate),
                       "Justin, Gabou et 6 autres participent")
        XCTAssertEqual(BijouRules.namesLine(["Justin"], total: 1, verb: .participate), "Justin participe")
        XCTAssertEqual(BijouRules.namesLine([], total: 0, verb: .participate), "")
    }

    /// The form starts at the next full hour plus one: 10 h 20 → 12 h, 10 h → 12 h, 23 h 30 → 1 h the next day.
    func testDefaultStart() throws {
        func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
        }
        XCTAssertEqual(BijouRules.defaultStart(now: at(20, 10, 20), calendar: calendar), at(20, 12, 0))
        XCTAssertEqual(BijouRules.defaultStart(now: at(20, 10, 0), calendar: calendar), at(20, 12, 0))
        XCTAssertEqual(BijouRules.defaultStart(now: at(20, 23, 30), calendar: calendar), at(21, 1, 0))
    }

    /// An edit sends what changed only; emptied texts and a removed end are sent as null; nothing changed, nothing sent.
    func testEditFormSendsTheChanges() throws {
        var original = bijou()
        original.description = "Avant"
        original.location = "Le Baron"
        original.endsAt = original.startsAt.addingTimeInterval(3600)
        let same = BijouRules.editForm(original, title: " Les 30 ans de Rob ", description: "Avant", location: "Le Baron",
                                       startsAt: original.startsAt, endsAt: original.endsAt,
                                       visibility: .private_, guestsCanInvite: false)
        XCTAssertNil(same, "nothing changed")

        let later = original.startsAt.addingTimeInterval(1800)
        let form = try XCTUnwrap(BijouRules.editForm(original, title: "Rob a 30 ans", description: "  ", location: "Le Baron",
                                                     startsAt: later, endsAt: nil, visibility: .public_,
                                                     guestsCanInvite: false))
        XCTAssertNil(form.clientId)
        XCTAssertEqual(form.title, "Rob a 30 ans")
        XCTAssertEqual(form.startsAt, later)
        XCTAssertNil(form.location, "unchanged")
        XCTAssertEqual(form.visibility, .public_)
        XCTAssertNil(form.guestsCanInvite, "unchanged")
        XCTAssertEqual(form.clearing, [.description, .endsAt])
    }

    /// The 🖊: an organizer, while the Bijou is neither cancelled nor over.
    func testCanManage() {
        let now = Make.t0
        XCTAssertTrue(BijouRules.canManage(bijou(organizers: ["owner", me]), me: me, now: now))
        XCTAssertFalse(BijouRules.canManage(bijou(my: .going), me: me, now: now), "a guest")
        XCTAssertFalse(BijouRules.canManage(bijou(organizers: [me], cancelled: true), me: me, now: now), "cancelled")
        XCTAssertFalse(BijouRules.canManage(bijou(organizers: [me], start: now.addingTimeInterval(-7 * 3600)), me: me,
                                            now: now), "over")
    }

    /// The owner organizes, the other organizers co-organize, a guest gets nothing (cancelled or over Bijoux alike).
    func testOrganizerCallout() {
        XCTAssertEqual(BijouRules.organizerCallout(bijou(owner: me, organizers: [me]), me: me),
                       "Tu es l'organisateur de ce Bijou")
        XCTAssertEqual(BijouRules.organizerCallout(bijou(organizers: ["owner", me]), me: me),
                       "Tu es co-organisateur de ce Bijou")
        XCTAssertEqual(BijouRules.organizerCallout(bijou(organizers: ["owner", me], cancelled: true), me: me),
                       "Tu es co-organisateur de ce Bijou")
        XCTAssertNil(BijouRules.organizerCallout(bijou(my: .going), me: me))
    }

    /// Editing only the name of a Bijou that has an end sends the name alone (no `ends_at`, nothing cleared).
    func testTitleOnlyEditOfABijouWithAnEnd() throws {
        var original = bijou()
        original.endsAt = original.startsAt.addingTimeInterval(5 * 3600)
        let form = try XCTUnwrap(BijouRules.editForm(original, title: "Rob a 30 ans", description: "", location: "",
                                                     startsAt: original.startsAt, endsAt: original.endsAt,
                                                     visibility: .private_, guestsCanInvite: false))
        XCTAssertEqual(form.title, "Rob a 30 ans")
        XCTAssertNil(form.startsAt)
        XCTAssertNil(form.endsAt)
        XCTAssertEqual(form.clearing, [])
        let body = String(decoding: try BijeJSON.encoder().encode(form), as: UTF8.self)
        XCTAssertEqual(body, #"{"title":"Rob a 30 ans"}"#)
    }
}

import Foundation

/// Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md): the rules and texts every client shares
/// (`contract/cases/bijoux.json`), the rights, the badge and the calendar exports. Days and months are written here
/// in French, never read from the system locale; every day computation uses the `Calendar` it is given.
public enum BijouRules {
    /// « 💎 Les 30 ans de Rob »: the list line and the quoted reply of a card (its fallback body starts with
    /// « 💎 Bijou : <title> »).
    public static func preview(body: String) -> String {
        let first = body.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? body
        let prefix = "💎 Bijou : "
        return first.hasPrefix(prefix) ? "💎 " + first.dropFirst(prefix.count) : first
    }

    public static let maxTitle = 80
    public static let maxLocation = 200
    public static let maxDescription = 2000
    /// How far ahead a Bijou may start (the server's 730 days) and how long it may last.
    static let maxAhead: TimeInterval = 730 * 86400
    static let maxLength: TimeInterval = 7 * 86400
    /// A Bijou without an end is over this long after its start.
    static let pastAfter: TimeInterval = 6 * 3600

    // MARK: Form

    public enum FormError: String, CaseIterable, Equatable, Sendable {
        case titleEmpty = "title_empty"
        case titleTooLong = "title_too_long"
        case startMissing = "start_missing"
        case startPast = "start_past"
        case startTooFar = "start_too_far"
        case endBeforeStart = "end_before_start"
        case endTooFar = "end_too_far"
        case locationTooLong = "location_too_long"
        case descriptionTooLong = "description_too_long"

        public var message: String { BijouRules.message(self) }
    }

    public static func message(_ error: FormError) -> String {
        switch error {
        case .titleEmpty: "Donne un nom au Bijou."
        case .titleTooLong: "\(maxTitle) caractères au plus."
        case .startMissing: "Choisis le début."
        case .startPast: "Le début est déjà passé."
        case .startTooFar: "Le début doit être dans les 2 ans."
        case .endBeforeStart: "La fin doit être après le début."
        case .endTooFar: "Un Bijou dure 7 jours au plus."
        case .locationTooLong: "\(maxLocation) caractères au plus."
        case .descriptionTooLong: "\(maxDescription) caractères au plus."
        }
    }

    /// The errors of a form, in the order title, start, end, location, description; empty when it can be sent. Same
    /// rules as the server (trimmed fields, lengths in code points). An edit that leaves the start as it was
    /// (`originalStartsAt`) is not blamed for a start that has since passed.
    public static func validate(title: String, startsAt: Date?, endsAt: Date?, location: String, description: String,
                                originalStartsAt: Date? = nil, now: Date = Date()) -> [FormError] {
        func length(_ text: String) -> Int { text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count }
        var errors: [FormError] = []
        let titleLength = length(title)
        if titleLength == 0 { errors.append(.titleEmpty) } else if titleLength > maxTitle { errors.append(.titleTooLong) }
        if let startsAt {
            if startsAt != originalStartsAt {
                if startsAt < now { errors.append(.startPast) } else if startsAt > now.addingTimeInterval(maxAhead) {
                    errors.append(.startTooFar)
                }
            }
            if let endsAt {
                if endsAt <= startsAt { errors.append(.endBeforeStart) } else if endsAt.timeIntervalSince(startsAt) > maxLength {
                    errors.append(.endTooFar)
                }
            }
        } else {
            errors.append(.startMissing)
        }
        if length(location) > maxLocation { errors.append(.locationTooLong) }
        if length(description) > maxDescription { errors.append(.descriptionTooLong) }
        return errors
    }

    /// The form's start: the next full hour, plus one (10 h 20 → 12 h).
    public static func defaultStart(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let hour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        return hour.addingTimeInterval(2 * 3600)
    }

    /// The body of `PATCH /bijoux/{id}` from the edit form: what changed only, an emptied description or place and a
    /// removed end sent as null; nil when nothing changed (the banner is handled apart).
    public static func editForm(_ original: BijouDTO, title: String, description: String, location: String,
                                startsAt: Date, endsAt: Date?, visibility: BijouVisibility,
                                guestsCanInvite: Bool) -> BijouForm? {
        func trimmed(_ text: String?) -> String? {
            text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        var form = BijouForm(clientId: nil)
        var changed = false
        let newTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if newTitle != original.title { form.title = newTitle; changed = true }
        let newDescription = trimmed(description)
        if newDescription != trimmed(original.description) {
            if let newDescription { form.description = newDescription } else { form.clearing.insert(.description) }
            changed = true
        }
        let newLocation = trimmed(location)
        if newLocation != trimmed(original.location) {
            if let newLocation { form.location = newLocation } else { form.clearing.insert(.location) }
            changed = true
        }
        if startsAt != original.startsAt { form.startsAt = startsAt; changed = true }
        if endsAt != original.endsAt {
            if let endsAt { form.endsAt = endsAt } else { form.clearing.insert(.endsAt) }
            changed = true
        }
        if visibility != original.visibility { form.visibility = visibility; changed = true }
        if visibility == .private_, guestsCanInvite != original.guestsCanInvite {
            form.guestsCanInvite = guestsCanInvite
            changed = true
        }
        return changed ? form : nil
    }

    // MARK: Dates

    private static let weekdays = ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"]
    private static let months = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre",
                                 "octobre", "novembre", "décembre"]
    private static let pillDays = ["DIM", "LUN", "MAR", "MER", "JEU", "VEN", "SAM"]

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// « 21 h », « 21 h 30 », « 9 h 05 ».
    private static func hour(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let minute = c.minute ?? 0
        return minute == 0 ? "\(c.hour ?? 0) h" : "\(c.hour ?? 0) h " + (minute < 10 ? "0\(minute)" : "\(minute)")
    }

    /// « samedi 24 octobre » (« 1er » for the first), the year when it is not `now`'s.
    private static func day(_ date: Date, now: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.weekday, .day, .month, .year], from: date)
        var text = "\(weekdays[(c.weekday ?? 1) - 1]) \(c.day == 1 ? "1er" : "\(c.day ?? 0)") \(months[(c.month ?? 1) - 1])"
        if c.year != calendar.component(.year, from: now) { text += " \(c.year ?? 0)" }
        return text
    }

    private static func dayDistance(_ date: Date, from now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// List and card line: « Aujourd'hui, 21 h 30 », « Demain, 9 h », « Hier, 18 h », « Samedi, 21 h » (within 6
    /// days), « Samedi 8 novembre, 21 h » (+ year when it is another one).
    public static func whenLine(_ start: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let distance = dayDistance(start, from: now, calendar)
        let when: String
        switch distance {
        case 0: when = "Aujourd'hui"
        case 1: when = "Demain"
        case -1: when = "Hier"
        case -6...6: when = capitalized(weekdays[calendar.component(.weekday, from: start) - 1])
        default: when = capitalized(day(start, now: now, calendar))
        }
        return "\(when), \(hour(start, calendar))"
    }

    /// The list row: the line, then « · 8 participent » when someone goes.
    public static func rowLabel(_ start: Date, going: Int, now: Date = Date(), calendar: Calendar = .current) -> String {
        let line = whenLine(start, now: now, calendar: calendar)
        return going > 0 ? "\(line) · \(goingLabel(going))" : line
    }

    /// Detail page: « Samedi 24 octobre, 21 h – 2 h » (end less than 24 h after the start), or
    /// « Samedi 24 octobre, 21 h – lundi 26 octobre, 14 h ».
    public static func dateLine(start: Date, end: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        let first = "\(capitalized(day(start, now: now, calendar))), \(hour(start, calendar))"
        guard let end, end > start else { return first }
        if end.timeIntervalSince(start) < 86400 { return "\(first) – \(hour(end, calendar))" }
        return "\(first) – \(day(end, now: now, calendar)), \(hour(end, calendar))"
    }

    /// The day pill: « SAM » and « 24 ».
    public static func pill(_ start: Date, calendar: Calendar = .current) -> (weekday: String, day: String) {
        (pillDays[calendar.component(.weekday, from: start) - 1], String(calendar.component(.day, from: start)))
    }

    /// Heading of an upcoming Bijou: « Aujourd'hui », « Cette semaine » (up to Sunday), then the month.
    public static func section(_ start: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let distance = dayDistance(start, from: now, calendar)
        if distance <= 0 { return "Aujourd'hui" }
        var monday = calendar
        monday.firstWeekday = 2
        if let week = monday.dateInterval(of: .weekOfYear, for: now), start < week.end { return "Cette semaine" }
        let c = calendar.dateComponents([.month, .year], from: start)
        let name = capitalized(months[(c.month ?? 1) - 1])
        return c.year == calendar.component(.year, from: now) ? name : "\(name) \(c.year ?? 0)"
    }

    /// Upcoming Bijoux under their headings (`section`), in the order given (soonest first).
    public struct ListSection: Equatable, Sendable, Identifiable {
        public var title: String
        public var bijoux: [BijouDTO]
        public var id: String { title }
    }

    public static func listSections(_ upcoming: [BijouDTO], now: Date = Date(), calendar: Calendar = .current) -> [ListSection] {
        var sections: [ListSection] = []
        for bijou in upcoming {
            let title = section(bijou.startsAt, now: now, calendar: calendar)
            if sections.last?.title == title { sections[sections.count - 1].bijoux.append(bijou) } else {
                sections.append(ListSection(title: title, bijoux: [bijou]))
            }
        }
        return sections
    }

    /// Over: the end has passed, or 6 hours after the start when there is no end.
    public static func isPast(start: Date, end: Date?, now: Date) -> Bool {
        now >= (end ?? start.addingTimeInterval(pastAfter))
    }

    // MARK: Labels

    /// « Aucun participant », « 1 participe », « 8 participent ».
    public static func goingLabel(_ count: Int) -> String {
        switch count {
        case 0: "Aucun participant"
        case 1: "1 participe"
        default: "\(count) participent"
        }
    }

    public enum NamesVerb: Sendable { case participate, isKeen }

    /// « Justin participe », « Justin et Gabou participent », « Justin, Gabou et 6 autres sont chauds ». `names` are
    /// the first ones, `total` the number of people.
    public static func names(_ names: [String], total: Int, verb: NamesVerb) -> String {
        let count = max(total, names.count)
        guard count > 0 else { return "" }
        let others = count - names.count
        let subject: String
        if names.isEmpty {
            subject = "\(count) personne\(count == 1 ? "" : "s")"
        } else {
            let tail = others > 0 ? "\(others) autre\(others == 1 ? "" : "s")" : names.last!
            let head = others > 0 ? names : Array(names.dropLast())
            subject = head.isEmpty ? tail : head.joined(separator: ", ") + " et " + tail
        }
        let plural = count > 1
        switch verb {
        case .participate: return "\(subject) \(plural ? "participent" : "participe")"
        case .isKeen: return "\(subject) \(plural ? "sont chauds" : "est chaud")"
        }
    }

    /// The names line of the card, the page and the suggestion: every name up to three people, past three the first
    /// two and « N autres » (« Justin, Gabou et 6 autres participent »).
    public static func namesLine(_ shown: [String], total: Int, verb: NamesVerb) -> String {
        names(max(total, shown.count) > 3 ? Array(shown.prefix(2)) : shown, total: total, verb: verb)
    }

    /// The list tag: « Annulé », « ✓ J'y vais », « Peut-être », « Non » (#245), « À répondre » (not once over),
    /// else nil.
    public static func tag(myStatus: BijouStatus?, cancelled: Bool, past: Bool) -> String? {
        if cancelled { return "Annulé" }
        switch myStatus {
        case .going: return "✓ J'y vais"
        case .maybe: return "Peut-être"
        case .declined: return "Non"
        case .invited: return past ? nil : "À répondre"
        case nil: return nil
        }
    }

    /// The colour of a list tag: pink for « À répondre », green for « ✓ J'y vais », grey otherwise (« Annulé » is
    /// also struck through). Text colours on a tint of themselves (`tintOpacity`), AA in both modes (tested).
    public enum TagTone: CaseIterable, Equatable, Sendable {
        case invite, going, neutral

        public static let tintOpacity = 0.15

        public init(myStatus: BijouStatus?, cancelled: Bool) {
            if cancelled { self = .neutral; return }
            switch myStatus {
            case .invited: self = .invite
            case .going: self = .going
            case .maybe, .declined, nil: self = .neutral
            }
        }

        public var colors: AuthorColor.Pair {
            switch self {
            case .invite: Self.pair("#AD1457", "#F48FB1")
            case .going: Self.pair("#1B6E2A", "#81C784")
            case .neutral: Self.pair("#55555C", "#A0A0A8")
            }
        }

        private static func pair(_ light: String, _ dark: String) -> AuthorColor.Pair {
            AuthorColor.Pair(light: RGB(hex: light)!, dark: RGB(hex: dark)!)
        }
    }

    /// « 8 participent · 3 peut-être · 5 sans réponse » (the three always shown).
    public static func countsLine(_ counts: BijouCounts) -> String {
        "\(counts.going) \(counts.going > 1 ? "participent" : "participe") · \(counts.maybe) peut-être · \(counts.invited) sans réponse"
    }

    /// « Organisé par Tony · Privé », « Tony et Rob », « Tony, Rob et 2 autres ».
    public static func organizersLine(names: [String], visibility: BijouVisibility) -> String {
        let kind = visibility == .public_ ? "Public" : "Privé"
        guard !names.isEmpty else { return kind }
        let who: String
        switch names.count {
        case 1: who = names[0]
        case 2: who = "\(names[0]) et \(names[1])"
        default:
            let others = names.count - 2
            who = "\(names[0]), \(names[1]) et \(others) autre\(others == 1 ? "" : "s")"
        }
        return "Organisé par \(who) · \(kind)"
    }

    /// The answer button: « Participer » until answered.
    public static func responseButton(_ status: BijouStatus?) -> String {
        switch status {
        case .going: "✓ Je participe ▾"
        case .maybe: "Peut-être ▾"
        case .declined: "Non ▾"
        case .invited, nil: "Participer"
        }
    }

    /// The answers of the response menu, « Non » left out for the owner.
    public static func responseChoices(_ b: BijouDTO, me: String) -> [BijouStatus] {
        canDecline(b, me: me) ? [.going, .maybe, .declined] : [.going, .maybe]
    }

    /// « Je participe », « Peut-être », « Non ».
    public static func choiceLabel(_ status: BijouStatus) -> String {
        switch status {
        case .going: "Je participe"
        case .maybe: "Peut-être"
        case .declined: "Non"
        case .invited: "Sans réponse"
        }
    }

    /// An organizer who is not the owner loses the role by answering « Non »: confirmed first.
    public static func declineNeedsConfirmation(_ b: BijouDTO, me: String) -> Bool {
        b.ownerId != me && b.organizerIds.contains(me)
    }

    /// The discussion opens to those who answered « Je participe » or « Peut-être » (its members).
    public static func canOpenDiscussion(_ status: BijouStatus?) -> Bool {
        status == .going || status == .maybe
    }

    /// The people by answer: « Je participe », « Peut-être », « Sans réponse », « Non », empty ones left out, each in
    /// the order of `responses`.
    public struct PeopleSection: Equatable, Sendable, Identifiable {
        public var status: BijouStatus
        public var userIds: [String]
        public var title: String { choiceLabel(status) }
        public var id: String { status.rawValue }
    }

    public static func peopleSections(_ responses: [BijouResponseDTO]) -> [PeopleSection] {
        [BijouStatus.going, .maybe, .invited, .declined].compactMap { status in
            let ids = responses.filter { $0.status == status }.map(\.userId)
            return ids.isEmpty ? nil : PeopleSection(status: status, userIds: ids)
        }
    }

    /// The faces under the counters: the first three who go (like the card's `going_preview`).
    public static func goingFaces(_ b: BijouDTO) -> [String] {
        Array(b.responses.filter { $0.status == .going }.prefix(3).map(\.userId))
    }

    /// The words under the detail page's three numbers.
    public static func counterLabels(_ counts: BijouCounts) -> [String] {
        [counts.going > 1 ? "participent" : "participe", "peut-être", "sans réponse"]
    }

    /// « 💎 Tony a créé un Bijou », « 💎 Bijou partagé par Tony », and for my own cards « 💎 Tu as créé un Bijou »,
    /// « 💎 Tu as partagé un Bijou ». `header` is the card's (`created` when absent).
    public static func cardHeader(header: String?, authorName: String, mine: Bool) -> String {
        let shared = header == "shared"
        if mine { return shared ? "💎 Tu as partagé un Bijou" : "💎 Tu as créé un Bijou" }
        return shared ? "💎 Bijou partagé par \(authorName)" : "💎 \(authorName) a créé un Bijou"
    }

    /// « 💎 Les 30 ans de Rob ».
    public static func preview(title: String) -> String { "💎 \(title)" }

    // MARK: Rights

    public static func isOrganizer(_ b: BijouDTO, me: String) -> Bool {
        b.ownerId == me || b.organizerIds.contains(me)
    }

    /// Answering: neither cancelled nor over.
    public static func canRespond(_ b: BijouDTO, now: Date = Date()) -> Bool {
        b.cancelledAt == nil && !b.isOver(now: now)
    }

    /// Inviting and sharing (one right), while the Bijou is neither cancelled nor over: a public Bijou, an organizer,
    /// or, when guests may invite, someone invited who has not said « Non ».
    public static func canInvite(_ b: BijouDTO, me: String, now: Date = Date()) -> Bool {
        guard canRespond(b, now: now) else { return false }
        if b.visibility == .public_ || isOrganizer(b, me: me) { return true }
        guard b.guestsCanInvite else { return false }
        switch b.myStatus {
        case .invited, .going, .maybe: return true
        case .declined, .none: return false
        }
    }

    public static func canShare(_ b: BijouDTO, me: String, now: Date = Date()) -> Bool { canInvite(b, me: me, now: now) }

    /// The 🖊 of the page (the edit sheet, with « Gérer les organisateurs » and « Annuler le Bijou »): an organizer,
    /// while it is neither cancelled nor over.
    public static func canManage(_ b: BijouDTO, me: String, now: Date = Date()) -> Bool {
        isOrganizer(b, me: me) && canRespond(b, now: now)
    }

    /// The callout under the organizers line: « Tu es l'organisateur de ce Bijou » (the owner), « Tu es
    /// co-organisateur de ce Bijou » (another organizer), nil for everyone else.
    public static func organizerCallout(_ b: BijouDTO, me: String) -> String? {
        if b.ownerId == me { return "Tu es l'organisateur de ce Bijou" }
        return b.organizerIds.contains(me) ? "Tu es co-organisateur de ce Bijou" : nil
    }

    /// A card in a conversation: the reduced card neither answers nor opens; « Participer » only while the Bijou can
    /// still be answered; every full card opens the Bijou (its title or banner, a double click on the Mac), cancelled
    /// and over ones included.
    public struct CardButtons: Equatable, Sendable {
        public let answer: Bool
        public let open: Bool
    }

    public static func cardButtons(visible: Bool, cancelled: Bool, past: Bool) -> CardButtons {
        CardButtons(answer: visible && !cancelled && !past, open: visible)
    }

    /// « Désinviter » on a row of the people list (#271): an organizer, while the Bijou is open, on anyone with an
    /// answer but the owner and themselves; on a public Bijou, not someone who already said « Non » (nothing to undo).
    public static func canUninvite(_ b: BijouDTO, userId: String, me: String, now: Date = Date()) -> Bool {
        guard canManage(b, me: me, now: now), userId != b.ownerId, userId != me,
              let response = b.responses.first(where: { $0.userId == userId }) else { return false }
        return !(b.visibility == .public_ && response.status == .declined)
    }

    /// Only those who said « Je participe » or « Peut-être » are told, so only they are confirmed first.
    public static func uninviteNeedsConfirmation(_ status: BijouStatus) -> Bool {
        status == .going || status == .maybe
    }

    /// « Retirer Gabou du Bijou ? »
    public static func uninviteQuestion(name: String) -> String { "Retirer \(name) du Bijou ?" }

    /// « Gabou sera prévenu. »
    public static func uninviteWarning(name: String) -> String { "\(name) sera prévenu." }

    /// « Non » is not offered to the owner.
    public static func canDecline(_ b: BijouDTO, me: String) -> Bool { b.ownerId != me }

    /// The « Inviter tous les membres » switch when sharing: on for an organizer, off for a guest who may invite,
    /// nil (no switch) for a public Bijou or someone who cannot share.
    public static func inviteAllDefault(_ b: BijouDTO, me: String, now: Date = Date()) -> Bool? {
        guard b.visibility != .public_, canInvite(b, me: me, now: now) else { return nil }
        return isOrganizer(b, me: me)
    }

    /// Tab badge: Bijoux I am invited to and have not answered, not cancelled, not over.
    public static func badgeCount(_ upcoming: [BijouDTO], now: Date = Date()) -> Int {
        upcoming.filter { $0.myStatus == .invited && $0.cancelledAt == nil && !$0.isOver(now: now) }.count
    }

    // MARK: Calendar export

    /// What the 📅 button hands to a calendar (same fields as the Agenda Bije feed).
    public struct CalendarEvent: Equatable, Sendable {
        public var title: String
        public var start: Date
        public var end: Date
        public var location: String?
        public var notes: String
        public var url: URL

        public init(title: String, start: Date, end: Date, location: String?, notes: String, url: URL) {
            self.title = title
            self.start = start
            self.end = end
            self.location = location
            self.notes = notes
            self.url = url
        }
    }

    private static func nonBlank(_ text: String?) -> String? {
        text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    /// The Bijou's page on the server, `<server>/b/<id>`: the event's URL, and how a calendar event of it is found.
    public static func link(bijouId: String, server: URL) -> URL {
        server.appendingPathComponent("b").appendingPathComponent(bijouId)
    }

    /// « 💎 title », end (or start + 2 h), place, then the description, a blank line and the Bijou's link.
    public static func calendarEvent(_ b: BijouDTO, server: URL) -> CalendarEvent {
        let link = link(bijouId: b.id, server: server)
        let notes = nonBlank(b.description).map { "\($0)\n\n\(link.absoluteString)" } ?? link.absoluteString
        let end = b.endsAt.flatMap { $0 > b.startsAt ? $0 : nil } ?? b.startsAt.addingTimeInterval(7200)
        return CalendarEvent(title: "💎 \(b.title)", start: b.startsAt, end: end, location: nonBlank(b.location),
                             notes: notes, url: link)
    }

    /// `<id>@host[:port]`, the UID the feed uses, so a Bijou added by hand and the subscription agree.
    public static func uid(bijouId: String, server: URL) -> String {
        "\(bijouId)@\(server.host ?? "bije")" + (server.port.map { ":\($0)" } ?? "")
    }

    /// TEXT values: `\`, `;` and `,` escaped, line breaks as `\n` (RFC 5545).
    static func icsEscape(_ text: String) -> String {
        var out = ""
        var previousWasCR = false
        for c in text.unicodeScalars {
            switch c {
            case "\\": out += "\\\\"
            case ";": out += "\\;"
            case ",": out += "\\,"
            case "\r": out += "\\n"
            case "\n": if !previousWasCR { out += "\\n" }
            default: out.unicodeScalars.append(c)
            }
            previousWasCR = c == "\r"
        }
        return out
    }

    /// Physical lines of at most 75 octets, never inside a UTF-8 sequence; a continuation starts with one space
    /// (counted in its 75). Every line ends with CRLF.
    static func icsFold(_ line: String) -> String {
        var out = ""
        var used = 0
        for c in line.unicodeScalars {
            let size = String(c).utf8.count
            if used + size > 75 {
                out += "\r\n "
                used = 1
            }
            out.unicodeScalars.append(c)
            used += size
        }
        return out + "\r\n"
    }

    private static func utcStamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ n: Int?) -> String { String(format: "%02d", n ?? 0) }
        return String(format: "%04d", c.year ?? 0) + two(c.month) + two(c.day) + "T" + two(c.hour) + two(c.minute)
            + two(c.second) + "Z"
    }

    /// One VEVENT in a VCALENDAR, written like the feed (`server/src/bijoux/feed.rs`).
    public static func ics(_ e: CalendarEvent, uid: String, now: Date = Date()) -> String {
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Bije//Bijoux//FR", "CALSCALE:GREGORIAN",
                     "METHOD:PUBLISH", "BEGIN:VEVENT", "UID:\(uid)", "DTSTAMP:\(utcStamp(now))",
                     "DTSTART:\(utcStamp(e.start))", "DTEND:\(utcStamp(e.end))", "SUMMARY:\(icsEscape(e.title))"]
        if let place = e.location { lines.append("LOCATION:\(icsEscape(place))") }
        lines += ["DESCRIPTION:\(icsEscape(e.notes))", "URL:\(e.url.absoluteString)", "STATUS:CONFIRMED", "END:VEVENT",
                  "END:VCALENDAR"]
        return lines.map(icsFold).joined()
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
    }

    /// Google Calendar's « add an event » page.
    public static func googleTemplateURL(_ e: CalendarEvent) -> URL {
        var query = "action=TEMPLATE&text=\(encode(e.title))&dates=\(utcStamp(e.start))/\(utcStamp(e.end))"
        if let place = e.location { query += "&location=\(encode(place))" }
        query += "&details=\(encode(e.notes))"
        return URL(string: "https://calendar.google.com/calendar/render?" + query)!
    }

    /// Google Calendar's « subscribe to a calendar » link for the Agenda Bije (`webcal://` address).
    public static func googleSubscribeURL(webcal: String) -> URL {
        URL(string: "https://calendar.google.com/calendar/r?cid=\(encode(webcal))")!
    }

    /// Apple Maps search for a place.
    public static func mapsURL(_ location: String) -> URL {
        URL(string: "http://maps.apple.com/?q=\(encode(location))")!
    }
}

import Foundation

/// Polls (docs/superpowers/specs/2026-10-17-polls-design.md): the rules every client shares
/// (`contract/cases/polls.json`) and the texts of the card.
public enum PollRules {
    public static let maxQuestionChars = 300
    public static let maxOptionChars = 100
    public static let maxOptions = 10
    public static let maxTotalOptions = 20

    /// Case and repeated spaces ignored: « Pizza  au feu » is « pizza au FEU ».
    static func fold(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// Lengths in code points, like the server, the web and Android (not graphemes: « 👨‍👩‍👧 » is 5).
    static func length(_ text: String) -> Int { text.unicodeScalars.count }

    /// The answers kept (trimmed, empty ones dropped) when the poll can be sent, else nil.
    public static func validate(question: String, options: [String]) -> [String]? {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, length(question) <= maxQuestionChars else { return nil }
        let kept = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard (2...maxOptions).contains(kept.count), kept.allSatisfy({ length($0) <= maxOptionChars }) else { return nil }
        guard Set(kept.map(fold)).count == kept.count else { return nil }
        return kept
    }

    /// An answer a member may add: not empty, not too long, not already there.
    public static func canAdd(_ text: String, to poll: PollDTO) -> Bool {
        !text.allSatisfy(\.isWhitespace) && addProblem(text, to: poll) == nil
    }

    /// Why a typed answer cannot be added; nil when it can, or while nothing is typed.
    public static func addProblem(_ text: String, to poll: PollDTO) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if poll.options.count >= maxTotalOptions { return "\(maxTotalOptions) réponses au maximum." }
        if length(text) > maxOptionChars { return "\(maxOptionChars) caractères au maximum." }
        if poll.options.contains(where: { fold($0.text) == fold(text) }) { return "Cette réponse existe déjà." }
        return nil
    }

    /// « Aucun votant », « 1 votant », « 12 votants » (people, not votes).
    public static func votersLabel(_ count: Int) -> String {
        switch count {
        case 0: "Aucun votant"
        case 1: "1 votant"
        default: "\(count) votants"
        }
    }

    /// Closed by someone, or past its date (the server closes it within a minute).
    public static func isClosed(_ poll: PollDTO, now: Date = Date()) -> Bool {
        poll.closedAt != nil || (poll.closesAt.map { $0 <= now } ?? false)
    }

    /// The winners (indices, only once closed and with votes) and each bar's width (votes / the highest count).
    public static func results(votes: [Int], closed: Bool) -> (winners: [Int], widths: [Double]) {
        let best = votes.max() ?? 0
        let winners = closed && best > 0 ? votes.indices.filter { votes[$0] == best } : []
        let widths = votes.map { best == 0 ? 0 : Double($0) / Double(best) }
        return (winners, widths)
    }

    /// My answers after touching `optionId`: moves (single) or toggles (multiple); touching my single answer
    /// takes it back.
    public static func toggled(_ mine: [String], optionId: String, multiple: Bool) -> [String] {
        if multiple {
            return mine.contains(optionId) ? mine.filter { $0 != optionId } : mine + [optionId]
        }
        return mine == [optionId] ? [] : [optionId]
    }

    /// `poll` with my answers replaced by `mine`: its totals and voters as the server will give them, so a touch shows
    /// at once (`my_vote` of the shared cases).
    public static func applying(_ mine: [String], to poll: PollDTO, me: String) -> PollDTO {
        let before = Set(poll.myVotes ?? []), after = Set(mine)
        var poll = poll
        for index in poll.options.indices {
            let id = poll.options[index].id
            guard before.contains(id) != after.contains(id) else { continue }
            if after.contains(id) {
                poll.options[index].votes += 1
                poll.options[index].voters?.append(me)
            } else {
                poll.options[index].votes = max(0, poll.options[index].votes - 1)
                poll.options[index].voters?.removeAll { $0 == me }
            }
        }
        if before.isEmpty, !after.isEmpty { poll.voterCount += 1 }
        if !before.isEmpty, after.isEmpty { poll.voterCount = max(0, poll.voterCount - 1) }
        poll.myVotes = mine
        return poll
    }

    /// « Aucun vote », « 1 vote », « 5 votes » (one answer's).
    public static func votesLabel(_ count: Int) -> String {
        switch count {
        case 0: "Aucun vote"
        case 1: "1 vote"
        default: "\(count) votes"
        }
    }

    /// `text` cut to `max` code points, never inside a character.
    static func limited(_ text: String, to max: Int) -> String {
        guard length(text) > max else { return text }
        var kept = "", count = 0
        for character in text {
            count += character.unicodeScalars.count
            if count > max { break }
            kept.append(character)
        }
        return kept
    }

    /// The question field after a change from `old` to `text`: Return (a tall field takes it as a line break) means
    /// « on to the answers » (`done`), alone anywhere or at the end of what changed: it also accepts the keyboard's
    /// correction, in one change. Other line breaks, pasted, become spaces.
    public static func typedQuestion(_ text: String, after old: String) -> (text: String, done: Bool) {
        guard text.contains(where: \.isNewline) else { return (limited(text, to: maxQuestionChars), false) }
        if text.count == old.count + 1, text.filter({ !$0.isNewline }) == old { return (old, true) }
        let joined = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return (limited(joined, to: maxQuestionChars), text.last?.isNewline == true)
    }

    /// « Se termine aujourd'hui à 21 h », « … demain à 9 h 30 », « … le 24/10 à 21 h » (local time).
    public static func closesLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let parts = calendar.dateComponents([.day, .month, .hour, .minute], from: date)
        let day: String
        switch days {
        case 0: day = "aujourd’hui"
        case 1: day = "demain"
        default: day = String(format: "le %02d/%02d", parts.day ?? 0, parts.month ?? 0)
        }
        let minute = parts.minute ?? 0
        let hour = minute == 0 ? "\(parts.hour ?? 0) h" : String(format: "%d h %02d", parts.hour ?? 0, minute)
        return "Se termine \(day) à \(hour)"
    }

    public struct ClosePreset: Equatable, Sendable {
        public let label: String
        /// Nil: never closes.
        public let date: Date?
    }

    /// The closing choices of the composer; « Ce soir » only before 20 h.
    public static func closePresets(now: Date = Date(), calendar: Calendar = .current) -> [ClosePreset] {
        var presets = [ClosePreset(label: "Jamais", date: nil),
                       ClosePreset(label: "Dans 1 heure", date: now.addingTimeInterval(3600))]
        if calendar.component(.hour, from: now) < 20,
           let tonight = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: now) {
            presets.append(ClosePreset(label: "Ce soir", date: tonight))
        }
        presets.append(ClosePreset(label: "Demain", date: calendar.date(byAdding: .day, value: 1, to: now)))
        presets.append(ClosePreset(label: "Dans une semaine", date: calendar.date(byAdding: .day, value: 7, to: now)))
        return presets
    }

    /// A chosen date the server accepts: 5 minutes to 90 days ahead.
    public static func closeDateIsValid(_ date: Date, now: Date = Date()) -> Bool {
        let ahead = date.timeIntervalSince(now)
        return ahead >= 5 * 60 && ahead <= 90 * 86_400
    }

    /// « 📊 Où dîner ? »: the list line and the quoted reply of a poll (its fallback body starts with
    /// « 📊 Sondage : <question> »).
    public static func preview(body: String) -> String {
        "📊 " + question(of: nil, body: body)
    }

    /// The question of a poll message; without its `poll` object (an older server), from the fallback body.
    public static func question(of poll: PollDTO?, body: String) -> String {
        if let poll { return poll.question }
        let first = body.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? body
        let prefix = "📊 Sondage : "
        return first.hasPrefix(prefix) ? String(first.dropFirst(prefix.count)) : first
    }
}

/// My touches on a poll's card until the server's answer is stored: shown at once, sent one request at a time (each
/// replaces all my answers), the last touch winning. So several answers can be ticked in a row on a slow network.
public struct PollVoting: Equatable, Sendable {
    /// My answers as last touched, until the store holds them.
    private var wanted: [String]?
    /// The answers of the request on its way.
    private var inFlight: [String]?
    /// The poll at my first touch: my answers apply to it, so totals that arrive before my own answers (the shared
    /// event comes on its own) do not count me twice.
    private var base: PollDTO?

    public init() {}

    /// What the card shows.
    public func shown(_ stored: PollDTO, me: String) -> PollDTO {
        guard let wanted, let base else { return stored }
        return PollRules.applying(wanted, to: base, me: me)
    }

    /// An answer touched: what to send now, nil while a request is on its way (`finished` gives the next one).
    public mutating func touched(_ optionId: String, in stored: PollDTO) -> [String]? {
        if wanted == nil { base = stored }
        let votes = PollRules.toggled(wanted ?? stored.myVotes ?? [], optionId: optionId, multiple: stored.multiple)
        wanted = votes
        guard inFlight == nil else { return nil }
        inFlight = votes
        return votes
    }

    /// The request ended: what to send next when I touched more meanwhile. Refused: the stored answers show again.
    public mutating func finished(ok: Bool) -> [String]? {
        let sent = inFlight
        inFlight = nil
        guard ok else {
            clear()
            return nil
        }
        guard let wanted, Set(wanted) != Set(sent ?? []) else { return nil }
        inFlight = wanted
        return wanted
    }

    /// The stored poll changed: it takes over once it holds my last touch, or when nothing is on its way.
    public mutating func stored(_ votes: [String]?) {
        guard let wanted else { return }
        if inFlight == nil || Set(votes ?? []) == Set(wanted) { clear() }
    }

    private mutating func clear() {
        wanted = nil
        base = nil
    }
}

/// The answers of the creation form: there is always an empty field to type the next one (10 at most), so nothing has
/// to be added by hand, and the empty ones are not sent.
public struct PollDraft: Equatable, Sendable {
    public struct Answer: Identifiable, Equatable, Sendable {
        public let id: UUID
        public var text: String

        public init(_ text: String = "") {
            id = UUID()
            self.text = text
        }

        var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }
    }

    public private(set) var answers: [Answer]

    public init(_ texts: [String] = []) {
        answers = texts.map(Answer.init)
        tidy()
    }

    public var options: [String] { answers.map(\.text) }

    public func text(of id: UUID) -> String { answers.first { $0.id == id }?.text ?? "" }

    /// As typed; `tidy` cuts it and opens the next field.
    public mutating func setText(_ text: String, of id: UUID) {
        guard let index = answers.firstIndex(where: { $0.id == id }) else { return }
        answers[index].text = text
    }

    /// Answers cut to their length, two fields at least, one empty field at the end, no more.
    public mutating func tidy() {
        for index in answers.indices { answers[index].text = PollRules.limited(answers[index].text, to: PollRules.maxOptionChars) }
        while answers.count > 2, answers[answers.count - 1].isEmpty, answers[answers.count - 2].isEmpty { answers.removeLast() }
        while answers.count < 2 { answers.append(Answer()) }
        if answers.count < PollRules.maxOptions, answers.last?.isEmpty == false { answers.append(Answer()) }
    }

    /// Not the last empty field, which would come back at once.
    public func canRemove(_ id: UUID) -> Bool {
        guard answers.count > 2, let index = answers.firstIndex(where: { $0.id == id }) else { return false }
        return index < answers.count - 1 || !answers[index].isEmpty
    }

    public mutating func remove(_ id: UUID) {
        guard canRemove(id) else { return }
        answers.removeAll { $0.id == id }
        tidy()
    }

    /// The field after `id`, where Return goes; nil on the last one.
    public func next(after id: UUID) -> UUID? {
        guard let index = answers.firstIndex(where: { $0.id == id }), index + 1 < answers.count else { return nil }
        return answers[index + 1].id
    }

    /// Two answers are the same (case and spaces ignored): why « Envoyer » stays grey.
    public var hasDuplicates: Bool {
        let kept = answers.filter { !$0.isEmpty }.map { PollRules.fold($0.text) }
        return Set(kept).count != kept.count
    }

    public var isFull: Bool { answers.count == PollRules.maxOptions && answers.last?.isEmpty == false }
}

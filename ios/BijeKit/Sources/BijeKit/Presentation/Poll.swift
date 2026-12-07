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
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && length(text) <= maxOptionChars && poll.options.count < maxTotalOptions
            && !poll.options.contains { fold($0.text) == fold(text) }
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

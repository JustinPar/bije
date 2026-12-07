import Foundation

/// How alive a public group is, under its name in « Groupes publics »
/// (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md). The same texts on every client:
/// shared cases in `contract/cases/public_groups.json`.
public enum PublicGroupActivity {
    /// « ≈ 12 messages par mois », « ≈ 1 message par mois » (plain digits); « Aucun message depuis 2 mois »
    /// when the last message is older than the 8 weeks counted; « Aucun message pour l'instant » without any.
    public static func activityText(messagesPerMonth: Int, lastMessageAt: Date?) -> String {
        guard lastMessageAt != nil else { return "Aucun message pour l'instant" }
        switch messagesPerMonth {
        case ...0: return "Aucun message depuis 2 mois"
        case 1: return "≈ 1 message par mois"
        default: return "≈ \(messagesPerMonth) messages par mois"
        }
    }

    /// « dernier message aujourd'hui », « … hier », « … il y a 3 jours » (2 to 6 days), then « … le 3 juillet »,
    /// « … le 1er août », and « … le 31 décembre 2025 » another year. By calendar day in `timeZone` (the
    /// device's); a message ahead of `now` (clocks apart) reads as today. Month names are written here rather
    /// than by a date formatter, so every client says the same.
    public static func lastMessageText(_ lastMessageAt: Date, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: lastMessageAt),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "dernier message aujourd'hui"
        case 1: return "dernier message hier"
        case 2...6: return "dernier message il y a \(days) jours"
        default:
            let parts = calendar.dateComponents([.year, .month, .day], from: lastMessageAt)
            let day = parts.day.map { $0 == 1 ? "1er" : "\($0)" } ?? ""
            let month = parts.month.flatMap { months.indices.contains($0 - 1) ? months[$0 - 1] : nil } ?? ""
            var text = "dernier message le \(day) \(month)"
            if let year = parts.year, year != calendar.component(.year, from: now) { text += " \(year)" }
            return text
        }
    }

    /// The line under the description: « 12 membres · dernier message hier » when the server sends the activity
    /// (`messagesPerMonth`) and the group has a message; the member count alone otherwise.
    public static func details(memberCount: Int, messagesPerMonth: Int?, lastMessageAt: Date?, now: Date = Date(),
                               timeZone: TimeZone = .current) -> String {
        let members = MessageText.memberCount(memberCount)
        guard messagesPerMonth != nil, let lastMessageAt else { return members }
        return "\(members) · \(lastMessageText(lastMessageAt, now: now, timeZone: timeZone))"
    }

    /// Heights of the weekly bars, 0 to 1 of the busiest week. A week with messages keeps at least
    /// `minimumBar`, so a lone message shows next to a busy week; an empty week stays 0 (drawn as a stub).
    public static func activityBars(_ activity: [Int]) -> [Double] {
        guard let busiest = activity.max(), busiest > 0 else { return activity.map { _ in 0 } }
        return activity.map { $0 > 0 ? max(minimumBar, Double($0) / Double(busiest)) : 0 }
    }

    public static let minimumBar = 0.15

    static let months = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre",
                         "octobre", "novembre", "décembre"]
}

import Foundation

/// French date and time labels used by the screens. `calendar` and `now` are parameters so
/// tests do not depend on the machine's clock or time zone.
public enum DateLabels {
    public static let locale = Locale(identifier: "fr_FR")

    /// Bubble time: "14:05".
    public static func time(_ date: Date, calendar: Calendar = .current) -> String {
        formatter("HH:mm", calendar).string(from: date)
    }

    /// VoiceOver time: "14 h 05".
    public static func spokenTime(_ date: Date, calendar: Calendar = .current) -> String {
        formatter("H 'h' mm", calendar).string(from: date)
    }

    /// Day separator: "Aujourd'hui", "Hier", "Lundi 28 septembre", "Lundi 28 septembre 2025".
    public static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Aujourd'hui" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Hier"
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let text = formatter(sameYear ? "EEEE d MMMM" : "EEEE d MMMM yyyy", calendar).string(from: date)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Conversation list: "14:05" today, "Hier", weekday within the last 6 days, else "28/09/2026".
    public static func listTimestamp(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return time(date, calendar: calendar) }
        let startOfToday = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: startOfToday).day ?? 0
        if days == 1 { return "Hier" }
        if (2...6).contains(days) { return formatter("EEEE", calendar).string(from: date) }
        return formatter("dd/MM/yyyy", calendar).string(from: date)
    }

    /// Mute end in the details screen (a future date): "Jusqu'à 22:05" today, "Jusqu'à demain,
    /// 06:05", else "Jusqu'au 7 octobre, 22:05" (with the year when it differs). The time once.
    public static func mutedUntil(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let clock = time(date, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: now) { return "Jusqu'à \(clock)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Jusqu'à demain, \(clock)"
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return "Jusqu'au \(formatter(sameYear ? "d MMMM" : "d MMMM yyyy", calendar).string(from: date)), \(clock)"
    }

    /// Under a message a `/rappel` will bring back (#267): « ⏰ Reviendra le 22 octobre à 12 h 18 », with the year
    /// after the month when it is not this year's.
    public static func remindAt(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        "⏰ Reviendra \(due(date, now: now, calendar: calendar))"
    }

    /// When a reminder comes due (#285): « le 27 octobre à 8 h 00 », the year after the month when it is not this
    /// year's. The format of `remindAt`, for « Rappel programmé pour … » and « Mes rappels ».
    public static func due(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let day = formatter(sameYear ? "d MMMM" : "d MMMM yyyy", calendar).string(from: date)
        return "le \(day) à \(spokenTime(date, calendar: calendar))"
    }

    /// A short day, without the time: « 3 janvier », with the year after the month when it is not this year's
    /// (« 3 janvier 2027 »). « Invitations en cours »: « jusqu'au 3 janvier ».
    public static func dayMonth(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return formatter(sameYear ? "d MMMM" : "d MMMM yyyy", calendar).string(from: date)
    }

    private static func formatter(_ format: String, _ calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }
}

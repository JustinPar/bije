import Foundation

/// Bubble grouping for the conversation screen. Consecutive messages of one author less than
/// 2 minutes apart on the same day form a run: tighter spacing, the author name on the first
/// bubble of the run, the avatar next to the last one. A day separator precedes the first
/// message of each day.
public struct BubblePosition: Equatable, Sendable {
    public var startsRun: Bool
    public var endsRun: Bool
    /// Label to draw above this message ("Aujourd'hui", "Hier", date), nil if same day as the previous one.
    public var daySeparator: String?

    public init(startsRun: Bool, endsRun: Bool, daySeparator: String?) {
        self.startsRun = startsRun
        self.endsRun = endsRun
        self.daySeparator = daySeparator
    }
}

public enum MessageLayout {
    public static let groupingWindow: TimeInterval = 120

    public struct Item: Equatable, Sendable {
        public var authorId: String
        public var date: Date
        public var isSystem: Bool

        public init(authorId: String, date: Date, isSystem: Bool = false) {
            self.authorId = authorId
            self.date = date
            self.isSystem = isSystem
        }
    }

    /// `items` newest first (the order of `Queries.messagePage`); the result is in the same order.
    public static func positions(newestFirst items: [Item], now: Date = Date(),
                                 calendar: Calendar = .current) -> [BubblePosition] {
        let chronological = Array(items.reversed())
        var result: [BubblePosition] = []
        for (index, item) in chronological.enumerated() {
            let previous = index > 0 ? chronological[index - 1] : nil
            let next = index + 1 < chronological.count ? chronological[index + 1] : nil
            let newDay = previous.map { !calendar.isDate($0.date, inSameDayAs: item.date) } ?? true
            result.append(BubblePosition(
                startsRun: previous.map { !sameRun($0, item, calendar) } ?? true,
                endsRun: next.map { !sameRun(item, $0, calendar) } ?? true,
                daySeparator: newDay ? DateLabels.day(item.date, now: now, calendar: calendar) : nil))
        }
        return result.reversed()
    }

    private static func sameRun(_ earlier: Item, _ later: Item, _ calendar: Calendar) -> Bool {
        !earlier.isSystem && !later.isSystem
            && earlier.authorId == later.authorId
            && (0..<groupingWindow).contains(later.date.timeIntervalSince(earlier.date))
            && calendar.isDate(earlier.date, inSameDayAs: later.date)
    }
}

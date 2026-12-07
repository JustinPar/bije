import Foundation

/// The « ↓ » button of the conversation screen: visible while the newest message is off screen,
/// with the number of messages from others (system lines excluded) that arrived since it left.
public struct JumpToLatest: Equatable, Sendable {
    /// Highest acknowledged seq when the newest row left the screen; nil while it is on screen.
    private var baselineSeq: Int64?

    public init() {}

    public var isVisible: Bool { baselineSeq != nil }

    /// The newest row scrolled off screen. `latestSeq`: the highest acknowledged seq at that moment.
    public mutating func newestLeftScreen(latestSeq: Int64?) {
        guard baselineSeq == nil else { return }
        baselineSeq = latestSeq ?? 0
    }

    public mutating func newestCameOnScreen() {
        baselineSeq = nil
    }

    /// `rows` in any order (the screen passes its newest-first page).
    public func newMessageCount(in rows: [MessageRow]) -> Int {
        guard let baselineSeq else { return 0 }
        return rows.filter { !$0.isMine && $0.message.kind != "system" && ($0.message.seq ?? 0) > baselineSeq }.count
    }
}

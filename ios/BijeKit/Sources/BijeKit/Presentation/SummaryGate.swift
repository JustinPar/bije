import Foundation

/// Read-position hold of the conversation screen (ruling R1).
///
/// The screen opens on the newest message, and marking it seen (`PUT /read`) would zero the
/// unread count within about a second: the « Résumer ce que j'ai raté » pill would vanish and the
/// summary would get 400. So when the conversation opens with at least `threshold` unread, that
/// count is frozen for the pill and the sheet, and nothing is marked seen until the summary sheet
/// closes, the user sends a message, or dismisses the pill (ruling R1). Below the threshold,
/// marking is allowed as soon as the count is known, but the gate stays open to a backlog: a
/// later value at or above the threshold (a push opened the screen on a stale cache, then the
/// sync brought the messages) starts the hold with that value (ruling R1b). Only a user event
/// releases for good. Leaving the screen is one (F3): the newest message shown during the visit
/// is then marked seen, so reading a busy group and going back clears its unread count.
public struct SummaryGate: Equatable, Sendable {
    public static let threshold: Int64 = 10

    public enum Event: Equatable, Sendable {
        case summaryClosed
        case messageSent
        case pillDismissed
        /// The conversation screen went away (back to the list).
        case screenLeft
    }

    private enum State: Equatable, Sendable {
        /// The unread count at open is not known yet: hold.
        case undecided
        /// Below the threshold so far: marking allowed, a backlog can still start a hold.
        case open
        case holding(unreadAtOpen: Int64)
        /// Released by the user: final.
        case released
    }

    private var state: State = .undecided
    /// Highest seq that was the newest acknowledged message while it was on screen.
    private var newestShownSeq: Int64?

    public init() {}

    /// Feed every value of the conversation's live unread count. A hold freezes the first value
    /// at or above the threshold.
    public mutating func observed(unreadCount: Int64) {
        switch state {
        case .undecided, .open:
            state = unreadCount >= Self.threshold ? .holding(unreadAtOpen: unreadCount) : .open
        case .holding, .released:
            break
        }
    }

    public mutating func handle(_ event: Event) {
        state = .released
    }

    /// The newest acknowledged message (`seq`) is on screen.
    public mutating func newestShown(seq: Int64) {
        newestShownSeq = max(newestShownSeq ?? seq, seq)
    }

    /// The seq to mark when the screen is left: the newest message shown during this visit, once
    /// released. nil when the newest message never came on screen.
    public var seqToMarkOnLeave: Int64? {
        allowsMarkingSeen ? newestShownSeq : nil
    }

    /// Whether the screen may pass the newest seq to `markSeen`.
    public var allowsMarkingSeen: Bool { state == .open || state == .released }

    /// The unread count frozen at open while the pill is offered, nil when there is no pill.
    public var pillUnreadCount: Int64? {
        if case .holding(let count) = state { return count }
        return nil
    }
}

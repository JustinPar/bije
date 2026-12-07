import CoreGraphics
import Foundation

/// Swipe a bubble sideways (WhatsApp style): to the right to reply, to the left to see who read it
/// (« Qui a lu », spec 2026-10-14-read-by-design.md). The bubble follows the finger, then resists past
/// the threshold up to `maxOffset`; crossing the threshold arms the action (one haptic), releasing runs
/// it. The direction is decided once, over the first `decisionDistance` points: a mostly vertical start
/// (a scroll) or a direction without an action on this bubble is rejected for the whole gesture, so
/// scrolling never moves a bubble. Translations in screen points, x to the right.
public struct BubbleSwipe: Equatable, Sendable {
    public enum Direction: Hashable, Sendable {
        /// « Répondre ».
        case right
        /// « Qui a lu ».
        case left
    }

    /// Distance travelled before the direction is decided.
    public static let decisionDistance: CGFloat = 12
    /// Release past this distance to run the action.
    public static let threshold: CGFloat = 50
    /// The bubble never moves further.
    public static let maxOffset: CGFloat = 70
    /// How fast the resistance past the threshold sets in.
    private static let resistance: CGFloat = 40

    public enum Phase: Equatable, Sendable {
        /// Not enough movement yet to tell a swipe from a scroll.
        case undecided
        case swiping(Direction)
        /// A scroll, or a direction this bubble has no action for: ignored until the finger lifts.
        case rejected
    }

    public private(set) var phase: Phase = .undecided
    /// Horizontal offset of the bubble, negative to the left.
    public private(set) var offset: CGFloat = 0
    /// Released now, the gesture would run its direction's action.
    public private(set) var isArmed = false

    public init() {}

    /// The direction being swiped, nil while undecided or rejected.
    public var direction: Direction? {
        if case .swiping(let direction) = phase { return direction }
        return nil
    }

    /// nil while undecided; then the phase the movement starts: swiping a mostly horizontal start in
    /// an `allowed` direction, rejected otherwise.
    public static func decision(dx: CGFloat, dy: CGFloat, allowed: Set<Direction>) -> Phase? {
        guard (dx * dx + dy * dy).squareRoot() >= decisionDistance else { return nil }
        guard let direction = horizontalDirection(dx: dx, dy: dy), allowed.contains(direction) else { return .rejected }
        return .swiping(direction)
    }

    /// The direction rule shared by `decision` and the UIKit pan: more horizontal than vertical, then
    /// left or right; nil otherwise. Works for a translation or a velocity.
    public static func horizontalDirection(dx: CGFloat, dy: CGFloat) -> Direction? {
        guard abs(dx) > abs(dy) else { return nil }
        return dx > 0 ? .right : .left
    }

    /// A drag gesture that only starts after `distance` points reports the whole movement at once:
    /// shortens the translation by that distance along its direction, so the bubble does not jump.
    public static func removingStartDistance(dx: CGFloat, dy: CGFloat,
                                             distance: CGFloat) -> (dx: CGFloat, dy: CGFloat) {
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > distance else { return (0, 0) }
        let scale = (length - distance) / length
        return (dx * scale, dy * scale)
    }

    /// The bubble's offset for a horizontal translation swiped in `direction`: the finger's up to the
    /// threshold, then a rubber band approaching `maxOffset`. Never towards the other side.
    public static func offset(for translation: CGFloat, direction: Direction = .right) -> CGFloat {
        let distance = direction == .right ? translation : -translation
        guard distance > 0 else { return 0 }
        let moved = distance > threshold
            ? threshold + (maxOffset - threshold) * (1 - exp(-(distance - threshold) / resistance))
            : distance
        return direction == .right ? moved : -moved
    }

    public static func crossedThreshold(_ distance: CGFloat) -> Bool {
        distance >= threshold
    }

    /// 0...1: how far the action's icon (reply arrow, eye) has faded and grown in.
    public static func iconProgress(for offset: CGFloat) -> CGFloat {
        min(abs(offset) / threshold, 1)
    }

    /// Feeds the gesture's current translation; `allowed`: the directions with an action on this
    /// bubble. Returns true when the threshold has just been crossed (time for the haptic).
    public mutating func update(dx: CGFloat, dy: CGFloat, allowed: Set<Direction>) -> Bool {
        if phase == .undecided {
            guard let decided = Self.decision(dx: dx, dy: dy, allowed: allowed) else { return false }
            phase = decided
        }
        guard let direction else { return false }
        offset = Self.offset(for: dx, direction: direction)
        let wasArmed = isArmed
        isArmed = Self.crossedThreshold(direction == .right ? dx : -dx)
        return isArmed && !wasArmed
    }

    /// The finger lifted: returns the direction whose action runs (nil: none), and goes back to rest.
    public mutating func end() -> Direction? {
        let done = isArmed ? direction : nil
        self = BubbleSwipe()
        return done
    }
}

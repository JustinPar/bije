import CoreGraphics

/// The Mac's upright message list sticks to its bottom: when its content grows (a photo takes its
/// size once loaded, a message arrives) while the bottom was on screen, it scrolls back there.
/// Someone reading older messages is never pulled down.
public enum BottomFollow {
    /// How close to the bottom still counts as « at the bottom » (a few points of padding or rounding).
    public static let tolerance: CGFloat = 40

    public static func followsGrowth(oldContentHeight: CGFloat, newContentHeight: CGFloat,
                                     oldDistanceFromBottom: CGFloat) -> Bool {
        newContentHeight > oldContentHeight && oldDistanceFromBottom <= tolerance
    }

    /// How long the list waits after its last growth before following it: the rows measured after
    /// a scroll change its height for a few frames (#263).
    public static let settleDelay: Duration = .milliseconds(150)
}

#if os(iOS)
import UIKit
#endif

/// Haptic feedback on the iPhone; nothing on the Mac.
enum Haptics {
    static func send() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    /// A long press opened the message menu, or « Réactions » from a reaction capsule.
    static func menu() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }

    /// A swipe to reply crossed its threshold: releasing now replies.
    static func swipeReply() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    /// A double tap put my quick reaction on a message, or took it off (#131), or a tap on a reaction
    /// capsule did: light, at once (before the server answers).
    static func bubbleReactionToggled() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    /// An answer of a poll touched: the system's selection tick, at once (before the server answers).
    static func vote() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }

    static func reaction() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
}

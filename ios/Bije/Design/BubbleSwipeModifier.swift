import BijeKit
import SwiftUI
#if os(iOS)
import UIKit

extension View {
    /// Swipe right to reply, left to see who read the message (WhatsApp style), see `BubbleSwipe`.
    /// nil: no such action on this message. `onSavePhoto`: a photo someone else sent, not saved yet
    /// (`SavePhotos.Offer.swipeLeft`): the left swipe saves it instead, behind the download arrow.
    /// Apply it before the row's vertical flip, so the icons are flipped back with the bubble.
    func bubbleSwipe(onReply: (() -> Void)?, onShowReaders: (() -> Void)?, onSavePhoto: (() -> Void)? = nil) -> some View {
        modifier(BubbleSwipeModifier(onReply: onReply, onLeft: onSavePhoto ?? onShowReaders,
                                     leftIcon: onSavePhoto == nil ? "eye" : PhotoSaver.systemImage))
    }
}

private struct BubbleSwipeModifier: ViewModifier {
    let onReply: (() -> Void)?
    /// « Qui a lu », or saving a photo received.
    let onLeft: (() -> Void)?
    /// The eye, or the download arrow.
    let leftIcon: String

    @State private var swipe = BubbleSwipe()
    /// iOS 17 fallback: the drag begins after this distance, removed from its translation.
    private static let fallbackStartDistance: CGFloat = 24

    private var allowed: Set<BubbleSwipe.Direction> {
        var directions: Set<BubbleSwipe.Direction> = []
        if onReply != nil { directions.insert(.right) }
        if onLeft != nil { directions.insert(.left) }
        return directions
    }

    func body(content: Content) -> some View {
        if allowed.isEmpty {
            content
        } else {
            let moved = content
                .offset(x: swipe.offset)
                .overlay(alignment: .leading) { icon("arrowshape.turn.up.left", shown: swipe.offset > 0) }
                .overlay(alignment: .trailing) { icon(leftIcon, shown: swipe.offset < 0) }
            if #available(iOS 18, *) {
                // A UIKit pan that refuses to begin unless the finger moves sideways, towards an allowed
                // action, more than up or down: the list's scroll is never held back by it (a SwiftUI
                // drag, even simultaneous, stops a slow vertical drag that starts on a bubble from scrolling).
                moved.gesture(HorizontalPan(allowed: allowed, onChange: { changed($0) }, onEnd: { ended() }))
            } else {
                moved.simultaneousGesture(
                    DragGesture(minimumDistance: Self.fallbackStartDistance, coordinateSpace: .global)
                        .onChanged { value in
                            let moved = BubbleSwipe.removingStartDistance(
                                dx: value.translation.width, dy: value.translation.height,
                                distance: Self.fallbackStartDistance)
                            changed(CGSize(width: moved.dx, height: moved.dy))
                        }
                        .onEnded { _ in ended() }
                )
            }
        }
    }

    private func changed(_ translation: CGSize) {
        if swipe.update(dx: translation.width, dy: translation.height, allowed: allowed) { Haptics.swipeReply() }
    }

    /// Lifted or cancelled: springs back, runs the armed direction's action.
    private func ended() {
        var ended = swipe
        let direction = ended.end()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { swipe = ended }
        switch direction {
        case .right?: onReply?()
        case .left?: onLeft?()
        case nil: break
        }
    }

    /// The reply arrow on the leading side; on the trailing side the eye of « Qui a lu », or the download arrow.
    private func icon(_ systemName: String, shown: Bool) -> some View {
        let progress = shown ? BubbleSwipe.iconProgress(for: swipe.offset) : 0
        return Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.Palette.primary)
            .frame(width: 30, height: 30)
            .background(Circle().fill(Color(.secondarySystemBackground)))
            .scaleEffect(0.5 + 0.5 * progress)
            .opacity(progress)
            .padding(.horizontal, Theme.Spacing.s)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Pan that only begins for a mostly horizontal movement towards an `allowed` direction. Translations
/// in window coordinates (the list's flip does not matter).
@available(iOS 18, *)
private struct HorizontalPan: UIGestureRecognizerRepresentable {
    let allowed: Set<BubbleSwipe.Direction>
    let onChange: (CGSize) -> Void
    let onEnd: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(allowed: allowed) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        return pan
    }

    /// The message's actions can change while the row stays (a send acknowledged, a message deleted).
    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.allowed = allowed
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let translation = pan.translation(in: nil)
        switch pan.state {
        case .began, .changed: onChange(CGSize(width: translation.x, height: translation.y))
        case .ended, .cancelled, .failed: onEnd()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var allowed: Set<BubbleSwipe.Direction>

        init(allowed: Set<BubbleSwipe.Direction>) {
            self.allowed = allowed
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let move = pan.translation(in: nil)
            let velocity = pan.velocity(in: nil)
            // The pan begins after a few points: decide on that movement, or on the speed if still tiny.
            let (dx, dy) = hypot(move.x, move.y) >= 4 ? (move.x, move.y) : (velocity.x, velocity.y)
            guard let direction = BubbleSwipe.horizontalDirection(dx: dx, dy: dy) else { return false }
            return allowed.contains(direction)
        }
    }
}
#else

extension View {
    /// A touch gesture: the Mac replies, shows who read a message and saves a photo from its context menu instead.
    func bubbleSwipe(onReply: (() -> Void)?, onShowReaders: (() -> Void)?, onSavePhoto: (() -> Void)? = nil) -> some View {
        self
    }
}
#endif

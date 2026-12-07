import SwiftUI
#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass

extension View {
    /// The bubble's touches on iOS 18 and later (#329), as UIKit recognizers: they let the list scroll
    /// from a finger that starts on a bubble, unlike SwiftUI gestures. A long press opens the menu, a
    /// double tap anywhere on the bubble reacts (nil: no double tap), and `onPress` follows a finger
    /// resting on the bubble, for the shrink (#283). None of them holds back the buttons inside.
    @available(iOS 18, *)
    func bubbleTouch(onPress: @escaping (Bool) -> Void, onLongPress: @escaping () -> Void,
                     onDoubleTap: (() -> Void)?) -> some View {
        gesture(BubblePress(onPress: onPress))
            .gesture(BubbleLongPress(action: onLongPress))
            .gesture(BubbleDoubleTap(action: onDoubleTap))
    }
}

/// Recognizes with every other recognizer: the bubble's ones never block the list's scroll or each other.
private final class Simultaneous: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// Held 0.35 s without moving more than 10 pt: a scroll that starts on the bubble makes it fail.
@available(iOS 18, *)
private struct BubbleLongPress: UIGestureRecognizerRepresentable {
    let action: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.35
        press.allowableMovement = 10
        return press
    }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        if press.state == .began { action() }
    }
}

/// Two taps anywhere on the bubble. Leaves the touches to the views inside at once (a link, the
/// quote): their single tap is not delayed.
@available(iOS 18, *)
private struct BubbleDoubleTap: UIGestureRecognizerRepresentable {
    /// nil: off (a photo, a poll…).
    let action: (() -> Void)?

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Simultaneous { Simultaneous() }

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let tap = UITapGestureRecognizer()
        tap.numberOfTapsRequired = 2
        tap.cancelsTouchesInView = false
        tap.delaysTouchesEnded = false
        tap.delegate = context.coordinator
        tap.isEnabled = action != nil
        return tap
    }

    func updateUIGestureRecognizer(_ tap: UITapGestureRecognizer, context: Context) {
        tap.isEnabled = action != nil
    }

    func handleUIGestureRecognizerAction(_ tap: UITapGestureRecognizer, context: Context) {
        if tap.state == .ended { action?() }
    }
}

/// Follows a finger resting on the bubble without ever recognizing: it claims no touch, so the list
/// scrolls, the long press and the buttons inside work as without it.
@available(iOS 18, *)
private struct BubblePress: UIGestureRecognizerRepresentable {
    let onPress: (Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Simultaneous { Simultaneous() }

    func makeUIGestureRecognizer(context: Context) -> PressObserver {
        let press = PressObserver()
        press.delegate = context.coordinator
        press.onPress = onPress
        return press
    }

    func updateUIGestureRecognizer(_ press: PressObserver, context: Context) {
        press.onPress = onPress
    }
}

/// Reports `true` a moment after a finger lands (a scroll that starts at once shows nothing), `false`
/// when it lifts, moves away (a scroll) or a second finger comes; then fails, for the next touch.
private final class PressObserver: UIGestureRecognizer {
    var onPress: (Bool) -> Void = { _ in }
    private var start: CGPoint?
    private var pressed = false
    private var pending: DispatchWorkItem?
    /// Short enough to feel immediate, long enough for a scroll's first moves to cancel it.
    private static let delay = 0.08
    private static let slop: CGFloat = 10

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard start == nil, touches.count == 1, let touch = touches.first else { return finish() }
        start = touch.location(in: nil)
        let show = DispatchWorkItem { [weak self] in
            guard let self, self.start != nil, self.state == .possible else { return }
            self.pressed = true
            self.onPress(true)
        }
        pending = show
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: show)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let start, let point = touches.first?.location(in: nil) else { return }
        if hypot(point.x - start.x, point.y - start.y) > Self.slop { finish() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish() }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish() }

    /// Unshrinks at once: UIKit calls `reset()` for a failed recognizer only when the finger lifts, so
    /// waiting for it would leave the bubble shrunk during a scroll or a swipe.
    private func finish() {
        clear()
        state = .failed
    }

    override func reset() {
        super.reset()
        clear()
    }

    private func clear() {
        pending?.cancel()
        pending = nil
        start = nil
        if pressed {
            pressed = false
            onPress(false)
        }
    }
}
#endif

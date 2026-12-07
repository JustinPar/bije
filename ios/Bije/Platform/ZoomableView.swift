import SwiftUI

/// SwiftUI content in the platform's zooming scroll view, the way the Photos app shows a photo (#151):
/// the zoom follows the fingers (the pointer on the Mac), stays when they lift, the zoomed photo pans
/// without leaving its edges, a double tap (double click) zooms on that point or back to ×1.
/// `contentSize`: the photo's own size, so the zoomed view is the photo itself, without the black
/// bands of `.fit`; nil until it is known (the whole view). At ×1 a pull down past `closeDistance`
/// calls `onPullDown` (iPhone).
struct ZoomableView<Content: View>: View {
    var contentSize: CGSize?
    var onPullDown: () -> Void = {}
    @ViewBuilder var content: Content

    static var maxZoom: CGFloat { 5 }
    static var doubleTapZoom: CGFloat { 3 }
    static var closeDistance: CGFloat { 120 }

    var body: some View {
        Representable(contentSize: contentSize, onPullDown: onPullDown, content: content)
    }

    /// `size` scaled down to fit `bounds`, keeping its aspect ratio; `bounds` when unknown.
    static func fitted(_ size: CGSize?, in bounds: CGSize) -> CGSize {
        guard let size, size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

#if os(iOS)
import UIKit

private struct Representable<Content: View>: UIViewRepresentable {
    let contentSize: CGSize?
    let onPullDown: () -> Void
    let content: Content

    func makeCoordinator() -> Coordinator { Coordinator(host: UIHostingController(rootView: content)) }

    func makeUIView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView()
        view.delegate = context.coordinator
        view.minimumZoomScale = 1
        view.maximumZoomScale = ZoomableView<Content>.maxZoom
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.contentInsetAdjustmentBehavior = .never
        view.decelerationRate = .fast
        // At ×1 the photo follows a pull down, which closes the viewer.
        view.alwaysBounceVertical = true
        let host = context.coordinator.host
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        view.addSubview(host.view)
        view.zoomView = host.view
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.zoomOnDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)
        return view
    }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        context.coordinator.host.rootView = content
        context.coordinator.onPullDown = onPullDown
        view.contentAspect = contentSize
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let host: UIHostingController<Content>
        var onPullDown: () -> Void = {}

        init(host: UIHostingController<Content>) { self.host = host }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { host.view }

        func scrollViewDidZoom(_ scrollView: UIScrollView) { (scrollView as? ZoomScrollView)?.centerContent() }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                       targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            let pull = -(scrollView.contentOffset.y + scrollView.contentInset.top)
            if scrollView.zoomScale <= scrollView.minimumZoomScale, pull > ZoomableView<Content>.closeDistance {
                onPullDown()
            }
        }

        @objc func zoomOnDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scrollView = recognizer.view as? UIScrollView else { return }
            if scrollView.zoomScale > scrollView.minimumZoomScale {
                scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
                return
            }
            let point = recognizer.location(in: host.view)
            let zoom = ZoomableView<Content>.doubleTapZoom
            let size = CGSize(width: scrollView.bounds.width / zoom, height: scrollView.bounds.height / zoom)
            scrollView.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
        }
    }
}

/// Sizes the zoomed view to the fitted photo, and keeps it centered while smaller than the screen.
final class ZoomScrollView: UIScrollView {
    weak var zoomView: UIView?
    var contentAspect: CGSize? {
        didSet { if contentAspect != oldValue { laidOutSize = nil; setNeedsLayout() } }
    }
    /// The bounds the zoomed view was last sized for: a new size (rotation) goes back to ×1.
    private var laidOutSize: CGSize?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let zoomView, bounds.size != .zero, bounds.size != laidOutSize else { return }
        laidOutSize = bounds.size
        zoomScale = minimumZoomScale
        zoomView.frame = CGRect(origin: .zero, size: ZoomableView<EmptyView>.fitted(contentAspect, in: bounds.size))
        contentSize = zoomView.frame.size
        centerContent()
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }

    func centerContent() {
        guard let zoomView else { return }
        let horizontal = max(0, (bounds.width - zoomView.frame.width) / 2)
        let vertical = max(0, (bounds.height - zoomView.frame.height) / 2)
        contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }
}

#elseif os(macOS)
import AppKit

private struct Representable<Content: View>: NSViewRepresentable {
    let contentSize: CGSize?
    let onPullDown: () -> Void
    let content: Content

    func makeNSView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView()
        view.contentView = CenteringClipView()
        view.drawsBackground = false
        view.contentView.drawsBackground = false
        view.hasHorizontalScroller = false
        view.hasVerticalScroller = false
        view.allowsMagnification = true
        view.minMagnification = 1
        view.maxMagnification = ZoomableView<Content>.maxZoom
        view.documentView = NSHostingView(rootView: content)
        let doubleClick = NSClickGestureRecognizer(target: view, action: #selector(ZoomScrollView.zoomOnDoubleClick(_:)))
        doubleClick.numberOfClicksRequired = 2
        view.addGestureRecognizer(doubleClick)
        return view
    }

    func updateNSView(_ view: ZoomScrollView, context: Context) {
        (view.documentView as? NSHostingView<Content>)?.rootView = content
        view.contentAspect = contentSize
    }
}

/// Sizes the document view to the fitted photo while at ×1; a new size (window resized) goes back to ×1.
final class ZoomScrollView: NSScrollView {
    var contentAspect: CGSize? {
        didSet { if contentAspect != oldValue { laidOutSize = nil; needsLayout = true } }
    }
    private var laidOutSize: CGSize?

    override func layout() {
        super.layout()
        guard let documentView, bounds.size != .zero, bounds.size != laidOutSize else { return }
        laidOutSize = bounds.size
        magnification = minMagnification
        documentView.frame = CGRect(origin: .zero, size: ZoomableView<EmptyView>.fitted(contentAspect, in: contentSize))
    }

    @objc func zoomOnDoubleClick(_ recognizer: NSClickGestureRecognizer) {
        guard let documentView else { return }
        let zoom = magnification > minMagnification ? minMagnification : ZoomableView<EmptyView>.doubleTapZoom
        animator().setMagnification(zoom, centeredAt: recognizer.location(in: documentView))
    }
}

/// Keeps the document view centered while it is smaller than the visible area.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return rect }
        let frame = documentView.frame
        if rect.width > frame.width { rect.origin.x = frame.minX - (rect.width - frame.width) / 2 }
        if rect.height > frame.height { rect.origin.y = frame.minY - (rect.height - frame.height) / 2 }
        return rect
    }
}
#endif

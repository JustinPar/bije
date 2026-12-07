import SwiftUI
#if os(iOS)
import UIKit

/// The principal class of the share extension (`NSExtensionPrincipalClass`): hosts the SwiftUI sheet, no storyboard.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        // Kept by the hosted view; reads the extension's context once loaded.
        let model = ShareModel { [weak self] in self?.extensionContext }
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        model.load()
    }
}
#else
import AppKit

/// The Mac's principal class (#193): the same SwiftUI sheet in the window macOS opens for the extension, no nib.
final class ShareViewController: NSViewController {
    override var nibName: NSNib.Name? { nil }

    override func loadView() {
        let model = ShareModel { [weak self] in self?.extensionContext }
        let host = NSHostingView(rootView: ShareView(model: model))
        view = host
        preferredContentSize = host.fittingSize
        model.load()
    }
}
#endif

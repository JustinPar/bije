import SwiftUI
import BijeKit
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// The few places where the iPhone and the Mac differ, so that screens stay free of `#if os(...)`.

#if os(iOS)
typealias PlatformImage = UIImage
#else
typealias PlatformImage = NSImage
#endif

#if os(macOS)
extension NSImage {
    /// Same name as UIImage's, so photo code compiles on both (on the Mac only the camera paths use it,
    /// and they never run: the Mac has no camera picker).
    func jpegData(compressionQuality: CGFloat) -> Data? {
        guard let tiff = tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: compressionQuality])
    }
}
#endif

extension Image {
    init(platformImage: PlatformImage) {
        #if os(iOS)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

enum DeviceInfo {
    /// « cet iPhone » / « ce Mac », in sentences about this device.
    static var thisDevice: String {
        #if os(iOS)
        "cet iPhone"
        #else
        "ce Mac"
        #endif
    }

    /// Shown in « Appareils connectés ».
    @MainActor static var name: String {
        #if os(iOS)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? "Mac"
        #endif
    }
}

enum Keyboard {
    /// Ends text editing. Returns whether a field was editing (on the iPhone: the keyboard was up).
    @MainActor @discardableResult
    static func dismiss() -> Bool {
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #else
        guard let window = NSApp.keyWindow, window.firstResponder is NSText else { return false }
        return window.makeFirstResponder(nil)
        #endif
    }
}

extension ToolbarItemPlacement {
    /// The leading and trailing buttons of a navigation bar on the iPhone, the toolbar on the Mac.
    static var leadingBar: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }

    static var trailingBar: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }
}

extension View {
    /// A sheet on the Mac: grouped forms like the iPhone (a sheet does not inherit the window's form
    /// style) and a fixed size, so a screen pushed inside it (« Mes stats ») keeps the room.
    func macSheet(width: CGFloat = 520, height: CGFloat = 560) -> some View {
        #if os(macOS)
        formStyle(.grouped)
            .frame(minWidth: width, idealWidth: width, maxWidth: .infinity,
                   minHeight: min(height, 400), idealHeight: height, maxHeight: .infinity)
        #else
        self
        #endif
    }

    /// The pointing hand over a link on the Mac (macOS 14 has no `pointerStyle`); nothing on the iPhone.
    func linkCursor() -> some View {
        #if os(macOS)
        onHover { inside in
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        #else
        self
        #endif
    }

    /// A small title in the bar (iPhone); the Mac has a single title style.
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// The Mac: no title in the window's toolbar, where a screen with its own header would show its
    /// name twice. The iPhone keeps its navigation bar title.
    @ViewBuilder
    func hidesWindowTitle() -> some View {
        #if os(macOS)
        if #available(macOS 15, *) {
            toolbar(removing: .title)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// ⌘ + key on the Mac (menus and toolbar buttons); nothing on the iPhone.
    func macKeyboardShortcut(_ key: KeyEquivalent) -> some View {
        #if os(macOS)
        keyboardShortcut(key, modifiers: .command)
        #else
        self
        #endif
    }

    /// The window's default button on the Mac: Return triggers it (a focused Mac button answers Space).
    func macDefaultAction() -> some View {
        #if os(macOS)
        keyboardShortcut(.defaultAction)
        #else
        self
        #endif
    }

    func noAutocapitalization() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
        #else
        self
        #endif
    }

    func urlKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.URL)
        #else
        self
        #endif
    }

    func dismissesKeyboardInteractively() -> some View {
        #if os(iOS)
        scrollDismissesKeyboard(.interactively)
        #else
        self
        #endif
    }

    /// The search field of the conversation list: in the navigation bar on the iPhone, at the top
    /// of the sidebar on the Mac.
    func listSearchable(text: Binding<String>, prompt: String) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .automatic), prompt: prompt)
        #else
        searchable(text: text, placement: .sidebar, prompt: prompt)
        #endif
    }

    /// Full screen on the iPhone; a sheet the size of the window on the Mac (no full screen cover there).
    func coverOrSheet<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                         @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, onDismiss: onDismiss, content: content)
        #else
        sheet(item: item, onDismiss: onDismiss) { value in
            content(value).frame(minWidth: 640, idealWidth: 900, minHeight: 480, idealHeight: 700)
        }
        #endif
    }
}

extension EnvironmentValues {
    /// Closes the open conversation (it was left or removed). The Mac clears its sidebar selection;
    /// nil on the iPhone, where the screen dismisses itself.
    @Entry var closeConversation: (() -> Void)? = nil
}

/// The message list is drawn flipped on the iPhone (newest at the scroll origin, the bottom) and
/// upright on the Mac, where a flip would invert the mouse wheel and the trackpad.
enum ListFlip {
    #if os(iOS)
    static let isFlipped = true
    #else
    static let isFlipped = false
    #endif

    /// `rows` come newest first; the upright list shows them oldest first.
    static func inDisplayOrder<Element>(_ newestFirst: [Element]) -> [Element] {
        isFlipped ? newestFirst : newestFirst.reversed()
    }

    /// Where the newest message sits when scrolled to: the flipped content's top is the visual bottom.
    static var newestAnchor: UnitPoint { isFlipped ? .top : .bottom }
}

extension View {
    /// Flips the list (and each row back) on the iPhone; nothing on the Mac.
    func flippedForList() -> some View {
        scaleEffect(x: 1, y: ListFlip.isFlipped ? -1 : 1)
    }

    /// The Mac's message area on the iPhone's screen background (black in dark mode, white in light):
    /// the bubbles' colours (`IncomingBubble` #1C1C1E / #F2F2F7) and the contrast checks were made
    /// against it, while the Mac's default window background is almost the incoming bubble's colour.
    func conversationBackground() -> some View {
        #if os(macOS)
        background(Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .black : .white
        }))
        #else
        self
        #endif
    }

    /// The bar under the messages (reply strip, composer): the system bar material on the iPhone; on
    /// the Mac the conversation's own background, so the composer field stands out on it (as in Signal).
    @ViewBuilder
    func composerBarBackground() -> some View {
        #if os(macOS)
        conversationBackground()
        #else
        background(.bar)
        #endif
    }

    /// The upright Mac list opens on its newest message.
    func newestAtTheBottom() -> some View {
        #if os(macOS)
        defaultScrollAnchor(.bottom)
        #else
        self
        #endif
    }
}

#if os(macOS)
/// The clipboard's image for a conversation on the Mac (see `ImagePaste`).
enum ClipboardImage {
    /// Image files copied in the Finder.
    static func files(_ pasteboard: NSPasteboard = .general) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        return (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }

    static var sendsImage: Bool {
        let pasteboard = NSPasteboard.general
        return ImagePaste.sendsImage(hasImageFiles: !files(pasteboard).isEmpty,
                                     hasImageData: pasteboard.canReadObject(forClasses: [NSImage.self], options: nil),
                                     hasText: pasteboard.string(forType: .string) != nil)
    }
}

/// ⌘V sends the clipboard's image while the conversation is in the main window. The composer is
/// a text field, which would swallow ⌘V and ignore the image: the key is caught before it.
/// `action` returns whether it took the image; if not, ⌘V goes on as usual.
private struct ImagePasteShortcut: ViewModifier {
    let action: () -> Bool
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }   // one monitor, or the image would go twice
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    guard flags == .command, event.charactersIgnoringModifiers?.lowercased() == "v",
                          let window = event.window, window.isKeyWindow, !window.isSheet,
                          ClipboardImage.sendsImage, action() else { return event }
                    return nil
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

/// A selectable bubble text is an AppKit text view, whose right click opens the system's text menu
/// (Chercher, Traduire, Police…) above SwiftUI's `contextMenu` (#197). The click is caught before it,
/// and the menu of the SwiftUI view under the text (the message's) opens instead. A text that is
/// edited (the composer) keeps its own menu; with no SwiftUI menu around, the system's shows.
/// Only a bubble's text (`marksMessageText`) is concerned: the « Infos » panel's description, AI
/// instructions and memories keep the system's text menu.
private struct SelectableTextRowMenu: ViewModifier {
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
                    if event.type == .leftMouseDown, !event.modifierFlags.contains(.control) { return event }
                    guard let window = event.window, !window.isSheet,
                          let frameView = window.contentView?.superview,
                          let text = frameView.hitTest(event.locationInWindow).flatMap(Self.textView),
                          !text.isEditable,
                          MessageTextMarkerView.covers(event.locationInWindow, in: window) else { return event }
                    var view = text.superview
                    while let candidate = view {
                        if let menu = candidate.menu(for: event), !menu.items.isEmpty {
                            Self.offerSelection(of: text, in: menu)
                            NSMenu.popUpContextMenu(menu, with: event, for: candidate)
                            return nil
                        }
                        view = candidate.superview
                    }
                    return event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }

    /// With part of the text selected, « Copier » (the whole message) would read as copying the
    /// selection: it says what it copies, and the selection gets its own item above it.
    private static func offerSelection(of text: NSTextView, in menu: NSMenu) {
        let range = text.selectedRange()
        guard range.length > 0, let string = text.string as NSString?,
              NSMaxRange(range) <= string.length,
              let copy = menu.items.firstIndex(where: { $0.title == MessageMenuAction.copyTitle }) else { return }
        let selected = string.substring(with: range)
        menu.items[copy].title = "Copier le texte du message"
        let item = ActionMenuItem(title: "Copier le texte sélectionné", image: menu.items[copy].image) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(selected, forType: .string)
        }
        menu.insertItem(item, at: copy)
    }

    /// The text view the click landed in: the hit view or one of its parents.
    private static func textView(_ hit: NSView) -> NSTextView? {
        var view: NSView? = hit
        while let candidate = view {
            if let text = candidate as? NSTextView { return text }
            view = candidate.superview
        }
        return nil
    }
}

/// Laid behind a bubble's selectable text: the right click monitor (`SelectableTextRowMenu`) only
/// takes the clicks that land on one of these. Never hit itself.
private final class MessageTextMarkerView: NSView {
    private static let all = NSHashTable<MessageTextMarkerView>.weakObjects()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { Self.all.remove(self) } else { Self.all.add(self) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Whether `point` (window coordinates) lies on a bubble's text shown in `window`.
    static func covers(_ point: NSPoint, in window: NSWindow) -> Bool {
        all.allObjects.contains { marker in
            marker.window === window && !marker.isHiddenOrHasHiddenAncestor
                && marker.convert(marker.bounds, to: nil).contains(point)
        }
    }
}

private struct MessageTextMarker: NSViewRepresentable {
    func makeNSView(context: Context) -> MessageTextMarkerView { MessageTextMarkerView() }
    func updateNSView(_ nsView: MessageTextMarkerView, context: Context) {}
}

/// A menu item that runs a closure (it is its own target, which the item keeps alive).
private final class ActionMenuItem: NSMenuItem {
    private let perform: () -> Void

    init(title: String, image: NSImage?, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        self.image = image
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { perform() }
}

extension View {
    func onImagePaste(_ action: @escaping () -> Bool) -> some View {
        modifier(ImagePasteShortcut(action: action))
    }

    /// The right click on a bubble's selectable text opens the message menu, not the text menu.
    func messageMenuOnSelectableText() -> some View {
        modifier(SelectableTextRowMenu())
    }

    /// Marks a bubble's selectable text, for `messageMenuOnSelectableText`.
    func marksMessageText() -> some View {
        background(MessageTextMarker())
    }

    /// Escape while typing in a search field (the list's): `focusComposer` is told whether a
    /// conversation is open (it clears the search too); when it does not take the focus, the field
    /// just loses it. The search field alone would clear its text and keep the cursor.
    func onSearchEscape(_ focusComposer: @escaping (Bool) -> Bool, hasConversation: @escaping () -> Bool) -> some View {
        modifier(SearchEscape(focusComposer: focusComposer, hasConversation: hasConversation))
    }
}

private struct SearchEscape: ViewModifier {
    let focusComposer: (Bool) -> Bool
    let hasConversation: () -> Bool
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.keyCode == 53,                             // Escape
                          let window = event.window, window.isKeyWindow, !window.isSheet,
                          let editor = window.firstResponder as? NSText,
                          editor.delegate is NSSearchField else { return event }
                    if !focusComposer(hasConversation()) { window.makeFirstResponder(nil) }
                    return nil
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}
#endif

#if os(iOS)
/// The composer's « Coller » (and ⌘V on a keyboard) on the iPhone (#51): an image on the clipboard
/// is sent as a photo, by the Mac's rule (`ImagePaste`: an image, no text). A UITextView offers
/// « Coller » for text only, and SwiftUI's field has no hook for it: like Signal's own text view
/// (`ConversationInputTextView`), the field's text view is given `paste:` and its permission, through
/// a runtime subclass of SwiftUI's private class. Should a future iOS change that class, the field
/// simply pastes text only, as before. `onImage` gets nil for an image that could not be read.
struct ImagePasteTarget: UIViewRepresentable {
    let onImage: (Data?) -> Void

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Finder, context: Context) {
        view.onImage = onImage
        view.attach()
    }

    final class Finder: UIView {
        var onImage: ((Data?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        func attach() {
            guard window != nil else { return }
            // The field is in place once this layout pass is over.
            DispatchQueue.main.async { [weak self] in
                guard let self, let textView = self.nearestTextView() else { return }
                ImagePasteTextView.install(on: textView) { [weak self] data in self?.onImage?(data) }
            }
        }

        /// The text view in the closest ancestor that has one: the field this view is the background of.
        private func nearestTextView() -> UITextView? {
            var ancestor = superview
            while let view = ancestor {
                if let found = Self.firstTextView(in: view) { return found }
                ancestor = view.superview
            }
            return nil
        }

        private static func firstTextView(in view: UIView) -> UITextView? {
            if let textView = view as? UITextView { return textView }
            for subview in view.subviews {
                if let found = firstTextView(in: subview) { return found }
            }
            return nil
        }
    }
}

/// The runtime subclass behind `ImagePasteTarget`: `canPerformAction(_:withSender:)` allows `paste:`
/// for an image, and `paste(_:)` hands the image over instead of inserting it; anything else goes
/// to the original class.
private enum ImagePasteTextView {
    private static let prefix = "BijeImagePaste_"
    private static var handlerKey: UInt8 = 0
    private static var subclasses: [ObjectIdentifier: AnyClass] = [:]

    private final class Handler: NSObject {
        let onImage: (Data?) -> Void
        init(_ onImage: @escaping (Data?) -> Void) { self.onImage = onImage }
    }

    static func install(on textView: UITextView, onImage: @escaping (Data?) -> Void) {
        objc_setAssociatedObject(textView, &handlerKey, Handler(onImage), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        let current: AnyClass = object_getClass(textView) ?? type(of: textView)
        guard !NSStringFromClass(current).hasPrefix(prefix), let subclass = subclass(of: current) else { return }
        object_setClass(textView, subclass)
    }

    /// The clipboard is only looked at here (types, not contents): no « Autoriser à coller ? ».
    private static var clipboardSendsImage: Bool {
        ImagePaste.sendsImage(hasImageFiles: false, hasImageData: UIPasteboard.general.hasImages,
                              hasText: UIPasteboard.general.hasStrings)
    }

    private static func subclass(of base: AnyClass) -> AnyClass? {
        if let known = subclasses[ObjectIdentifier(base)] { return known }
        let name = prefix + NSStringFromClass(base)
        guard let subclass = objc_allocateClassPair(base, name, 0) else { return nil }

        typealias CanPerform = @convention(c) (AnyObject, Selector, Selector, Any?) -> Bool
        let canPerformSelector = #selector(UIResponder.canPerformAction(_:withSender:))
        let originalCanPerform = unsafeBitCast(class_getMethodImplementation(base, canPerformSelector), to: CanPerform.self)
        let canPerform: @convention(block) (AnyObject, Selector, Any?) -> Bool = { view, action, sender in
            if action == #selector(UIResponderStandardEditActions.paste(_:)), clipboardSendsImage { return true }
            return originalCanPerform(view, canPerformSelector, action, sender)
        }

        typealias Paste = @convention(c) (AnyObject, Selector, Any?) -> Void
        let pasteSelector = #selector(UIResponderStandardEditActions.paste(_:))
        let originalPaste = unsafeBitCast(class_getMethodImplementation(base, pasteSelector), to: Paste.self)
        let paste: @convention(block) (AnyObject, Any?) -> Void = { view, sender in
            guard clipboardSendsImage, let handler = objc_getAssociatedObject(view, &handlerKey) as? Handler else {
                originalPaste(view, pasteSelector, sender)
                return
            }
            // Pasted from the edit menu or the keyboard: reading the image asks for no permission.
            let providers = UIPasteboard.general.itemProviders
                .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
            for provider in providers {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    DispatchQueue.main.async { handler.onImage(data) }
                }
            }
        }

        guard let canPerformMethod = class_getInstanceMethod(base, canPerformSelector),
              let pasteMethod = class_getInstanceMethod(base, pasteSelector) else {
            objc_disposeClassPair(subclass)
            return nil
        }
        class_addMethod(subclass, canPerformSelector, imp_implementationWithBlock(canPerform),
                        method_getTypeEncoding(canPerformMethod))
        class_addMethod(subclass, pasteSelector, imp_implementationWithBlock(paste), method_getTypeEncoding(pasteMethod))
        objc_registerClassPair(subclass)
        subclasses[ObjectIdentifier(base)] = subclass
        return subclass
    }
}
#endif

/// A message text whose links show the pointing hand on the Mac (#163): SwiftUI draws the link runs
/// of a `Text` with the arrow. Finding them needs `Text.Layout` (macOS 15); macOS 14 and the iPhone
/// get the plain text.
struct LinkAwareText: View {
    let string: AttributedString

    var body: some View {
        #if os(macOS)
        if #available(macOS 15, *), string.runs[\.link].contains(where: { $0.0 != nil }) {
            string.runs[\.link].reduce(Text(verbatim: "")) { text, run in
                let part = Text(AttributedString(string[run.1]))
                return text + (run.0 == nil ? part : part.customAttribute(LinkRunMark()))
            }
            .modifier(LinkRunCursor())
        } else {
            Text(string)
        }
        #else
        Text(string)
        #endif
    }
}

#if os(macOS)
/// Marks a link run, so the hover can find it in the text's layout.
@available(macOS 15, *)
private struct LinkRunMark: TextAttribute {}

/// The pointing hand while the mouse is over a run marked `LinkRunMark`, the arrow elsewhere.
@available(macOS 15, *)
private struct LinkRunCursor: ViewModifier {
    @State private var mouse: CGPoint?
    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                if case .active(let point) = phase { mouse = point } else { mouse = nil }
            }
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in
                    let overLink = mouse.map { isOverLink($0, layouts: layouts, proxy: proxy) } ?? false
                    Color.clear.onChange(of: overLink, initial: true) { _, over in setHand(over) }
                }
                .allowsHitTesting(false)
            }
            .onDisappear { setHand(false) }
    }

    private func isOverLink(_ point: CGPoint, layouts: [Text.LayoutKey.AnchoredLayout], proxy: GeometryProxy) -> Bool {
        layouts.contains { anchored in
            let origin = proxy[anchored.origin]
            return anchored.layout.contains { line in
                line.contains { run in
                    run[LinkRunMark.self] != nil
                        && run.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y).contains(point)
                }
            }
        }
    }

    private func setHand(_ on: Bool) {
        guard on != pushed else { return }
        pushed = on
        if on { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    }
}
#endif

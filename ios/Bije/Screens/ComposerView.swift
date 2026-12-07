import BijeKit
import PhotosUI
import SwiftUI

struct ComposerView: View {
    @Binding var text: String
    @Binding var photoItem: PhotosPickerItem?
    let isEditing: Bool
    /// A chosen photo waiting for « Envoyer » (the draft is its caption); nil: none.
    var pendingPhoto: PlatformImage? = nil
    /// The ✕ on that photo: it is dropped, nothing is sent.
    var onRemovePhoto: () -> Void = {}
    /// A chosen file waiting for « Envoyer », like a photo (one or the other); nil: none.
    var pendingFile: FileDTO? = nil
    /// The ✕ on that file.
    var onRemoveFile: () -> Void = {}
    /// A chosen video waiting for « Envoyer », like a photo; « Envoyer » waits for its compression.
    var pendingVideo: PendingVideoPreview? = nil
    /// The ✕ on that video: its compression stops, nothing is sent.
    var onRemoveVideo: () -> Void = {}
    /// Each change gives the field the focus (« Répondre »).
    var focusRequest = 0
    /// Each change takes the focus away from the field (the keyboard goes).
    var blurRequest = 0
    /// My own bubble style and the members' names, so the « Aperçu » matches my sent bubble.
    var myStyle: MessageStyle? = nil
    var mentionNames: [String] = []
    /// « Appareil photo » (a photo or a video) in the « + » menu; nil without a camera.
    var onTakePhoto: (() -> Void)? = nil
    /// The Mac: « Choisir une photo ou une vidéo… » and « Coller l'image » in the « + » menu.
    var onChooseImageFile: (() -> Void)? = nil
    var onPasteImage: (() -> Void)? = nil
    /// « Choisir un fichier » (the Mac: « Joindre un fichier… ») in the « + » menu: any file, sent as is.
    var onAttachFile: (() -> Void)? = nil
    /// « Sondage » in the « + » menu (docs/superpowers/specs/2026-10-17-polls-design.md).
    var onCreatePoll: (() -> Void)? = nil
    /// « Bijou » in the « + » menu: the form, with this conversation as the origin (#228).
    var onCreateBijou: (() -> Void)? = nil
    /// « GIF » in the « + » menu (#13); nil hides it.
    var onChooseGif: (() -> Void)? = nil
    /// The iPhone: an image pasted into the field (nil: it could not be read).
    var onPasteImageData: ((Data?) -> Void)? = nil
    /// Told when the text field gains or loses the keyboard focus.
    var onFocusChange: ((Bool) -> Void)? = nil
    /// Voice messages (#14): while a take is under way its bar replaces the field. nil: no microphone.
    var recorder: VoiceRecorder? = nil
    /// The microphone button (shown instead of « Envoyer » while there is nothing to send).
    var onStartVoice: (() -> Void)? = nil
    /// « Envoyer » of the recording bar.
    var onSendVoice: () -> Void = {}
    /// The Mac: a key for the menu open above the field (« @ »), if any; true when the menu took it
    /// (arrows, Tab, Return, Escape). See `SuggestionMenuState`.
    var onMenuKey: ((SuggestionMenuKey) -> Bool)? = nil
    /// The Mac: a local reply suggestion shown in grey in the empty field (#217); Tab takes it.
    var suggestion: String? = nil
    /// The suggestion is dropped: Escape, or the draft is typed in.
    var onDismissSuggestion: (() -> Void)? = nil
    let onTyping: () -> Void
    let onSend: () -> Void

    @FocusState private var fieldFocused: Bool
    /// Bumped on each send to rebuild the text field (see `send()`).
    @State private var fieldGeneration = 0
    /// The library, opened from the « + » menu.
    @State private var showingLibrary = false

    /// Nothing leaves while a video is being prepared.
    private var canSend: Bool {
        if pendingVideo?.isPreparing == true { return false }
        return pendingPhoto != nil || pendingFile != nil || pendingVideo != nil
            || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var showsMicrophone: Bool { onStartVoice != nil && !isEditing && !canSend && pendingVideo == nil }

    var body: some View {
        VStack(spacing: 0) {
            // The field keeps the raw markers; the preview shows the bubble they will make.
            if MarkdownDocument.cached(text).hasFormatting {
                ComposerPreviewBar(text: text, style: myStyle, mentionNames: mentionNames)
            }
            if let pendingPhoto {
                PendingPhotoBar(image: pendingPhoto, onRemove: onRemovePhoto)
            }
            if let pendingFile {
                PendingFileBar(file: pendingFile, onRemove: onRemoveFile)
            }
            if let pendingVideo {
                PendingVideoBar(video: pendingVideo, onRemove: onRemoveVideo)
            }
            if let recorder, recorder.phase != .idle {
                VoiceRecordingBar(phase: recorder.phase, elapsedMs: recorder.elapsedMs, isListening: recorder.isListening,
                                  onDiscard: { recorder.discard() }, onPause: { recorder.pause() },
                                  onListen: { recorder.toggleListening() }, onSend: onSendVoice)
            } else {
                field
            }
        }
    }

    #if os(macOS)
    /// The Mac: the field on one line, and both round buttons, share this height; buttons stay at the
    /// top when the field grows (the iPhone keeps them at the bottom, next to the keyboard).
    private static let macControl: CGFloat = 36
    private static let macButtonDiameter: CGFloat = 28
    /// A field that reads as one on the conversation's black or white background.
    private static let macFieldFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255, alpha: 1)
            : NSColor(srgbRed: 0xEC / 255, green: 0xEC / 255, blue: 0xEF / 255, alpha: 1)
    })
    /// Shift-Tab arrives as the back-tab character.
    private static let backTab = KeyEquivalent("\u{19}")
    private static let rowAlignment = VerticalAlignment.top
    private static let rowVerticalPadding = Theme.Spacing.s
    #else
    private static let rowAlignment = VerticalAlignment.bottom
    private static let rowVerticalPadding = Theme.Spacing.xs
    #endif

    private var field: some View {
        HStack(alignment: Self.rowAlignment, spacing: Theme.Spacing.s) {
            if !isEditing { attachButton }
            textInput
                #if os(macOS)
                .padding(.horizontal, 9)
                .padding(.vertical, 9)
                .frame(minHeight: Self.macControl)
                .background(Self.macFieldFill, in: RoundedRectangle(cornerRadius: Self.macControl / 2, style: .continuous))
                #else
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.s)
                .background(Theme.Palette.bubbleIncoming, in: RoundedRectangle(cornerRadius: Theme.Radius.field,
                                                                                 style: .continuous))
                #endif
                .focused($fieldFocused)
                .id(fieldGeneration)
                .onChange(of: text) { _, value in
                    guard !value.isEmpty else { return }
                    onTyping()
                    onDismissSuggestion?()   // even one still being asked for (#217)
                }
                .onChange(of: focusRequest) { fieldFocused = true }
                .onChange(of: blurRequest) { fieldFocused = false }
                .onChange(of: fieldFocused) { _, focused in onFocusChange?(focused) }
                #if os(macOS)
                // The Mac: Return sends, Shift or Option + Return breaks the line.
                .onKeyPress(keys: [.return], phases: .down) { press in
                    // A pending accent or input-method composition takes Return for itself.
                    if MacComposerEditor.isComposing { return .ignored }
                    switch ComposerReturnKey.outcome(shift: press.modifiers.contains(.shift),
                                                     option: press.modifiers.contains(.option)) {
                    case .send:
                        // An open menu takes Return: it completes, nothing is sent.
                        if onMenuKey?(.complete) == true { return .handled }
                        if canSend || isEditing { send() }
                        return .handled
                    case .newline:
                        return .ignored                      // the editor breaks the line at the cursor
                    }
                }
                // Tab and Shift-Tab move the focus, as in any Mac form, instead of typing a tab (#60).
                .onKeyPress(keys: [.tab, Self.backTab], phases: .down) { press in
                    if MacComposerEditor.isComposing { return .ignored }
                    let window = NSApp.keyWindow
                    if press.key == Self.backTab || press.modifiers.contains(.shift) {
                        window?.selectPreviousKeyView(nil)
                    } else if onMenuKey?(.complete) == true {
                        // an open menu takes Tab: it completes
                    } else if text.isEmpty, let suggestion {      // the grey suggestion becomes the draft (#217)
                        text = suggestion
                        MacComposerEditor.moveCursorToEnd()
                    } else {
                        window?.selectNextKeyView(nil)
                    }
                    return .handled
                }
                // The arrows walk an open menu (with a modifier they keep selecting text); Escape closes it,
                // else drops the grey suggestion.
                .onKeyPress(keys: [.downArrow, .upArrow, .escape], phases: .down) { press in
                    if MacComposerEditor.isComposing { return .ignored }
                    let key: SuggestionMenuKey
                    switch press.key {
                    case .escape: key = .dismiss
                    case _ where !press.modifiers.isDisjoint(with: [.shift, .option, .command, .control]): return .ignored
                    case .downArrow: key = .next
                    default: key = .previous
                    }
                    if onMenuKey?(key) == true { return .handled }
                    if key == .dismiss, suggestion != nil {
                        onDismissSuggestion?()
                        return .handled
                    }
                    return .ignored
                }
                #endif
            if showsMicrophone {
                microphoneButton
            } else {
                Button(action: send) { sendIcon }
                    #if os(macOS)
                    .buttonStyle(.plain)
                    #endif
                    .disabled(!canSend && !isEditing)
                    .accessibilityLabel(isEditing ? "Enregistrer" : "Envoyer")
                    .accessibilityIdentifier("composer.send")
            }
        }
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.vertical, Self.rowVerticalPadding)
    }

    /// The iPhone's growing text field; on the Mac an editor that grows to 6 lines then scrolls (with
    /// the trackpad, the mouse and a scroll bar), which the Mac's text field cannot do.
    @ViewBuilder private var textInput: some View {
        #if os(macOS)
        MacComposerEditor(text: $text, placeholder: suggestion ?? "Message")
            .accessibilityIdentifier("composer.field")
        #else
        // The identifier on the field itself: on the view with the paste target behind it, it also
        // named a container, which UI tests found first and could not type into (#177).
        TextField("Message", text: $text, axis: .vertical)
            .lineLimit(1...6)
            .accessibilityIdentifier("composer.field")
            .background {
                if let onPasteImageData { ImagePasteTarget(onImage: onPasteImageData).accessibilityHidden(true) }
            }
        #endif
    }

    private var sendIcon: some View {
        #if os(macOS)
        Image(systemName: isEditing ? "checkmark.circle.fill" : "arrow.up.circle.fill")
            .font(.system(size: Self.macButtonDiameter))
            .frame(width: Self.macControl, height: Self.macControl)
        #else
        Image(systemName: isEditing ? "checkmark.circle.fill" : "arrow.up.circle.fill")
            .font(.system(size: 32))
            .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
        #endif
    }

    private var microphoneButton: some View {
        Button { onStartVoice?() } label: {
            #if os(macOS)
            Image(systemName: "mic.fill")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: Self.macButtonDiameter, height: Self.macButtonDiameter)
                .background(Self.macFieldFill, in: Circle())
                .frame(width: Self.macControl, height: Self.macControl)
            #else
            Image(systemName: "mic.fill")
                .font(.title2)
                .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
            #endif
        }
        #if os(macOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel("Enregistrer un vocal")
        .accessibilityIdentifier("composer.mic")
    }

    /// « + »: a menu, always. iPhone: « Appareil photo » (with a camera: a photo or a video), « Photos et vidéos »,
    /// « GIF », « Choisir un fichier ». Mac: « Choisir une photo ou une vidéo… », « Photos et vidéos », « Joindre un
    /// fichier… », « Coller l'image » (spec 2026-11-12-video-messages-design.md).
    private var attachButton: some View {
        Menu {
            if let onTakePhoto {
                Button("Appareil photo", systemImage: "camera", action: onTakePhoto)
            }
            if let onChooseImageFile {
                Button("Choisir une photo ou une vidéo…", systemImage: "photo", action: onChooseImageFile)
            }
            Button("Photos et vidéos", systemImage: "photo.on.rectangle") { showingLibrary = true }
            if let onChooseGif {
                Button(GifText.menuItem, systemImage: "sparkles", action: onChooseGif)
                    .accessibilityIdentifier("composer.gif")
            }
            if let onAttachFile {
                Button(Self.attachFileTitle, systemImage: "doc", action: onAttachFile)
            }
            if let onCreatePoll {
                Button("Sondage", systemImage: "chart.bar", action: onCreatePoll)
                    .accessibilityIdentifier("composer.poll")
            }
            if let onCreateBijou {
                Button("Bijou", systemImage: "calendar.badge.plus", action: onCreateBijou)
                    .accessibilityIdentifier("composer.bijou")
            }
            if let onPasteImage {
                Button("Coller l'image", systemImage: "doc.on.clipboard", action: onPasteImage)
            }
        } label: {
            attachIcon
        }
        .menuOrder(.fixed)
        #if os(macOS)
        // A plain button-style menu draws its label as is (a borderless one shrinks it to an icon).
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        #endif
        .accessibilityLabel("Joindre une photo, une vidéo ou un fichier")
        .accessibilityIdentifier("composer.photo")
        .photosPicker(isPresented: $showingLibrary, selection: $photoItem, matching: .any(of: [.images, .videos]))
    }

    /// The Mac's item opens a panel, hence the ellipsis.
    #if os(macOS)
    private static let attachFileTitle = "Joindre un fichier…"
    #else
    private static let attachFileTitle = "Choisir un fichier"
    #endif

    private var attachIcon: some View {
        #if os(macOS)
        // A round button the size of the send button.
        Image(systemName: "plus")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.Palette.secondaryText)
            .frame(width: Self.macButtonDiameter, height: Self.macButtonDiameter)
            .background(Self.macFieldFill, in: Circle())
            .frame(width: Self.macControl, height: Self.macControl)
        #else
        Image(systemName: "plus")
            .font(.title2)
            .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
        #endif
    }

    /// Clearing the binding alone sometimes leaves the sent text on screen: the vertical text
    /// field is a UITextView, and the keyboard can still commit its pending word (autocorrection,
    /// prediction, dictation) into it after `text = ""`, or the view keeps text the binding no
    /// longer has. Rebuilding the field after the send drops that view and its input session;
    /// focus moves to the new field so the keyboard stays up.
    private func send() {
        let wasFocused = fieldFocused
        onSend()
        fieldGeneration += 1
        guard wasFocused else { return }
        fieldFocused = true
        DispatchQueue.main.async { fieldFocused = true }
    }
}

/// « Aperçu » strip above the composer while the draft has Markdown: the draft drawn as my bubble
/// will draw it, up to about four lines, then scrollable.
struct ComposerPreviewBar: View {
    let text: String
    /// My bubble style (Réglages), nil = the default blue bubble.
    var style: MessageStyle? = nil
    var mentionNames: [String] = []

    @ScaledMetric(relativeTo: .body) private var maxHeight: CGFloat = 4 * 22 + 16
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text("Aperçu").font(Theme.Typography.author).foregroundStyle(Theme.Palette.primary)
            ScrollView {
                bubble
                    .background {
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { contentHeight = proxy.size.height }
                                .onChange(of: proxy.size.height) { _, height in contentHeight = height }
                        }
                    }
            }
            .defaultScrollAnchor(.bottom)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(max(contentHeight, 1), maxHeight))
        }
        .padding(.leading, Theme.Spacing.s + 3)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(Theme.Palette.primary).frame(width: 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("composer.preview")
    }

    private var bubble: some View {
        MarkdownText(source: text, onOutgoing: true, style: style, mentionNames: mentionNames)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .foregroundStyle(style.map { Color($0.text) } ?? Theme.Palette.onBrand)
            .background(style.map { Color($0.bubble) } ?? Theme.Palette.bubbleOutgoing,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// The photo chosen but not sent yet: a thumbnail with a ✕ to drop it, above the field.
struct PendingPhotoBar: View {
    let image: PlatformImage
    let onRemove: () -> Void
    private static let side: CGFloat = 96

    var body: some View {
        HStack {
            Image(platformImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: Self.side, height: Self.side)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    Button(action: onRemove) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.6))
                            .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
                    }
                    .buttonStyle(.plain)
                    .offset(x: 10, y: -10)
                    .accessibilityLabel("Retirer la photo")
                    .accessibilityIdentifier("composer.pendingPhoto.remove")
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Photo à envoyer")
                .accessibilityIdentifier("composer.pendingPhoto")
            Spacer()
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.m)
    }
}

/// What the video waiting above the field shows: its first picture, its length, and whether it is still being
/// compressed.
struct PendingVideoPreview {
    var poster: PlatformImage?
    var durationMs: Int
    var isPreparing: Bool
}

/// The video chosen but not sent yet: its first picture with its length bottom left and a ✕ to drop it; « Préparation… »
/// and an activity indicator over it while it is compressed.
struct PendingVideoBar: View {
    let video: PendingVideoPreview
    let onRemove: () -> Void
    private static let side: CGFloat = 96

    var body: some View {
        HStack {
            ZStack {
                if let poster = video.poster {
                    Image(platformImage: poster).resizable().scaledToFill()
                } else {
                    VideoMessageView.noPoster
                }
                if video.isPreparing {
                    Color.black.opacity(0.45)
                    VStack(spacing: Theme.Spacing.xxs) {
                        ProgressView().tint(.white)
                        Text("Préparation…")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("composer.pendingVideo.preparing")
                } else {
                    VideoPlayBadge(size: 32)
                }
            }
            .frame(width: Self.side, height: Self.side)
            .overlay(alignment: .bottomLeading) {
                if !video.isPreparing { VideoDurationPill(text: VideoMessage.duration(ms: video.durationMs)).padding(4) }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
                }
                .buttonStyle(.plain)
                .offset(x: 10, y: -10)
                .accessibilityLabel("Retirer la vidéo")
                .accessibilityIdentifier("composer.pendingVideo.remove")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Vidéo à envoyer, \(VideoMessage.duration(ms: video.durationMs))")
            .accessibilityIdentifier("composer.pendingVideo")
            Spacer()
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.m)
    }
}

/// The file chosen but not sent yet, above the field: its icon, name and « PDF · 1,2 Mo », with a ✕ to drop it.
struct PendingFileBar: View {
    let file: FileDTO
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "doc.fill")
                .font(.title2)
                .foregroundStyle(Theme.Palette.primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(verbatim: file.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: FileAttachment.detail(name: file.name, size: file.size))
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
            Spacer(minLength: 0)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Retirer le fichier")
            .accessibilityIdentifier("composer.pendingFile.remove")
        }
        .padding(.leading, Theme.Spacing.m)
        .background(Theme.Palette.bubbleIncoming,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Fichier à envoyer : \(file.name)")
        .accessibilityIdentifier("composer.pendingFile")
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.m)
    }
}

/// "Réponse à Léa" / "Modifier le message" strip above the composer.
struct ComposerContextBar: View {
    let title: String
    let text: String
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            RoundedRectangle(cornerRadius: 2).fill(Theme.Palette.primary).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Theme.Typography.author).foregroundStyle(Theme.Palette.primary)
                Text(text).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(action: onCancel) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
            }
            .accessibilityLabel("Annuler")
        }
        .padding(.leading, Theme.Spacing.l)
        .frame(height: 48)
    }
}

#Preview("Composer") {
    VStack {
        Spacer()
        ComposerContextBar(title: "Réponse à Léa", text: "On se retrouve où ?") {}
        ComposerView(text: .constant("**Salut**\n- un\n- deux"), photoItem: .constant(nil), isEditing: false, onTyping: {}, onSend: {})
    }
}

#if os(macOS)
/// The Mac's composer text: an editor (scrolls with the trackpad, shows a scroll bar) whose height
/// follows its text up to `maxLines`, measured by an invisible copy of the text at the same width.
struct MacComposerEditor: View {
    @Binding var text: String
    let placeholder: String
    var maxLines = 6
    @State private var textHeight: CGFloat = 0

    private static let font = NSFont.preferredFont(forTextStyle: .body)
    private static let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
    /// NSTextView's line fragment padding, on each side.
    private static let sidePadding: CGFloat = 5

    /// A pending accent (dead key) or input-method composition in the focused editor.
    @MainActor static var isComposing: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
    }

    /// After a text set from code (Tab on a suggestion), the cursor goes to its end, once SwiftUI has passed it on.
    @MainActor static func moveCursorToEnd() {
        DispatchQueue.main.async {
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        }
    }

    private var height: CGFloat {
        min(max(textHeight, Self.lineHeight), Self.lineHeight * CGFloat(maxLines))
    }

    var body: some View {
        TextEditor(text: $text)
            .font(Font(Self.font))
            .scrollContentBackground(.hidden)
            .scrollIndicators(.automatic)
            .frame(height: height)
            // A file dropped on the editor must reach the conversation's drop (sent as a photo), not
            // be typed in as its path (#49).
            .background(EditorDropBlocker())
            .background(alignment: .topLeading) {
                // A trailing line break still takes a line; an empty text still has one.
                Text(text.isEmpty || text.hasSuffix("\n") ? text + " " : text)
                    .font(Font(Self.font))
                    .padding(.horizontal, Self.sidePadding)
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
            }
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(Font(Self.font))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, Self.sidePadding)
                        .allowsHitTesting(false)
                }
            }
    }
}
/// Takes the drag types off the TextEditor's NSTextView, which would type a dropped file's path
/// into the draft: the drop then falls through to the conversation's `dropDestination`. Found as
/// the window's text view under this background (SwiftUI does not hand out the editor's NSView).
private struct EditorDropBlocker: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Finder() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The editor is laid out in the same pass: look once both are in the window.
            DispatchQueue.main.async { [weak self] in self?.blockDrops() }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func blockDrops() {
            guard let content = window?.contentView else { return }
            let frame = convert(bounds, to: nil)
            guard let editor = Self.textViews(in: content).first(where: {
                $0.enclosingScrollView.map { $0.convert($0.bounds, to: nil).intersects(frame) } ?? false
            }) else { return }
            editor.unregisterDraggedTypes()
        }

        private static func textViews(in view: NSView) -> [NSTextView] {
            view.subviews.flatMap { subview -> [NSTextView] in
                (subview as? NSTextView).map { [$0] } ?? textViews(in: subview)
            }
        }
    }
}
#endif

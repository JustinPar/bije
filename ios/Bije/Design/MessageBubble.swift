import BijeKit
import SwiftUI

/// One message: 18 pt tail-less bubble, blue with white text for mine, system grey for others.
/// In groups the author's name sits on the first bubble of a run and the avatar beside the last.
struct MessageBubble: View {
    let row: MessageRow
    let position: BubblePosition
    let isGroup: Bool
    /// The author is the group's king: a 👑 on the avatar.
    var isKing = false
    var uploadFraction: Double?
    /// An animated image plays only when the conversation gives it one of its 3 places (#13).
    var playsAnimation = false
    var onRetry: () -> Void = {}
    /// nil when the message accepts no reply (pending, failed, deleted): no « Répondre » action.
    var onReply: (() -> Void)?
    var onOpenImage: (String) -> Void = { _ in }
    /// Tap on a video message: the player full screen, with its media id.
    var onOpenVideo: (String) -> Void = { _ in }
    /// Tap on the author's avatar (only when it is a photo): opens it full screen.
    var onOpenAvatar: (String) -> Void = { _ in }
    /// The « Réactions » sheet: long press on a reaction capsule (or a tap where the message takes no reaction).
    var onShowReactions: () -> Void = {}
    /// Tap on a reaction capsule: my reaction with its emoji put on (`removes` false) or taken off.
    var onToggleReaction: (_ emoji: String, _ removes: Bool) -> Void = { _, _ in }
    /// My user id: « toi » in the reactions' VoiceOver label.
    var me: String = ""
    /// Tap on the quoted message: bring the original on screen. nil in previews.
    var onTapReply: (() -> Void)?
    /// Brief highlight after a jump to this message.
    var isHighlighted = false
    /// Display names of the conversation's members (me included), highlighted when mentioned.
    var mentionNames: [String] = []
    /// Long press on the bubble: opens the message menu, given a way to read the bubble's frame on
    /// screen (read again once the keyboard is gone). nil: no menu.
    var onLongPress: ((@escaping () -> CGRect) -> Void)?
    /// Double tap on the bubble (iPhone only): my quick reaction (#131). Returns the emoji
    /// that was put on, to pop on the bubble, or nil when the tap took it off. nil: no double tap.
    var onDoubleTap: (() -> String?)?
    /// The menu is open on this message: its copy is drawn over the screen, the bubble in the list is hidden.
    var isMenuTarget = false
    /// Accessibility actions of the message menu (react, copy, edit, delete): the overlay is not the only path.
    var menuAccessibilityActions: [MessageMenuAction] = []
    /// « Traduire » is under way for this message: « 🌐 Traduction… » under its text.
    var isTranslating = false
    /// Copy drawn by the message menu overlay: the bubble alone (no name, avatar or reactions), inert,
    /// without accessibility actions.
    var isPreview = false

    @Environment(\.mediaBaseURL) private var mediaBaseURL
    @Environment(\.openURL) private var openURL
    /// The bubble's frame on screen, kept current without redrawing (read when a long press ends).
    @State private var frameBox = FrameBox()
    /// A finger rests on the bubble, before the long press opens the menu (#283, iOS 18).
    @State private var isPressed = false
    /// The emoji a double tap just put on, popping over the bubble for a moment (#131).
    @State private var pop: ReactionPop.Shown?
    /// Voice messages (#14): the conversation's player, and the transcript unfolded past a summary.
    @Environment(VoicePlayer.self) private var voicePlayer: VoicePlayer?
    @State private var showsFullTranscript = false
    /// A `/traduire` message: its original unfolded under the « 🌐 Traduit du … » line.
    @State private var showsOriginal = false
    /// Translated for me alone (« Traduire »): the original shown again in the translation's place.
    @State private var showsTranslationOriginal = false
    /// File messages: the conversation's opener (download, then Quick Look).
    @Environment(FileOpener.self) private var fileOpener: FileOpener?

    private var message: MessageRecord { row.message }
    private var showsAvatarColumn: Bool { isGroup && !row.isMine }
    /// Others' styles in this conversation (my choice in its Infos, else Réglages > Style de mes bulles).
    @Environment(\.showOthersMessageStyles) private var showOthersStyles

    /// The author's own style (their Réglages), nil = the default colours. Unreadable pairs are
    /// already rejected by `MessageStyle(user:)`; others' styles are dropped while the setting is off.
    private var style: MessageStyle? {
        MessageStyle.displayed(for: row.author.flatMap(MessageStyle.init(user:)),
                               isMine: row.isMine, showOthers: showOthersStyles)
    }
    private var customText: Color? { style.map { Color($0.text) } }
    /// Typeface for the parts outside the Markdown body (quote, footer, deleted/system text). Not applied
    /// bubble-wide: it would override the monospaced code in the body.
    private var design: Font.Design? { style?.typeface.design }
    private var bubbleFill: Color {
        style.map { Color($0.bubble) } ?? (row.isMine ? Theme.Palette.bubbleOutgoing : Theme.Palette.bubbleIncoming)
    }
    private var textColor: Color { customText ?? (row.isMine ? Theme.Palette.onBrand : Color.primary) }
    /// Footer and « Message supprimé ».
    private var metaColor: Color {
        customText ?? (row.isMine ? Theme.Palette.onBrand : Theme.Palette.incomingMeta)
    }

    /// « Message cité » after a jump; in UI tests, also whether a custom style is drawn; « Déjà enregistrée » on a
    /// photo saved on this device.
    private var accessibilityValue: String {
        if isHighlighted { return "Message cité" }
        #if DEBUG
        if UITestHooks.usesFixtures && style != nil { return "uitest.styled" }
        #endif
        if showsSavedBadge { return SavePhotos.savedPhotoLabel }
        return ""
    }

    /// « Déjà enregistrée » on a photo or a GIF saved on this device (spec 2026-10-20-media-links-files-design.md).
    private var showsSavedBadge: Bool {
        row.isSaved && message.kind == "image" && message.mediaId != nil && !message.isDeleted
    }

    var body: some View {
        if isPreview {
            bubble
        } else {
            fullRow(bubble: interactiveBubble)
        }
    }

    private func fullRow(bubble: some View) -> some View {
        // The avatar sits at the bubble's bottom, also when reactions hang below it.
        HStack(alignment: .bubbleBottom, spacing: Theme.Spacing.s) {
            if row.isMine { Spacer(minLength: Theme.Size.bubbleSideInset) }
            if showsAvatarColumn {
                Group {
                    if position.endsRun {
                        if let photo = AvatarViewer.mediaId(for: row.author), !isPreview {
                            // Outside the bubble: its long press and the row's swipe are not affected.
                            Button { onOpenAvatar(photo) } label: {
                                AvatarView(user: row.author, size: Theme.Size.bubbleAvatar).crowned(isKing)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Photo de profil de \(row.authorName.text)")
                            .accessibilityIdentifier("bubble.avatar")
                        } else {
                            AvatarView(user: row.author, size: Theme.Size.bubbleAvatar).crowned(isKing)
                        }
                    } else {
                        Color.clear.frame(width: Theme.Size.bubbleAvatar, height: 1)
                    }
                }
                // A circle flush with the bubble's rounded bottom reads as lower than it: lift it a little (4 pt, set by eye).
                .alignmentGuide(.bubbleBottom) { $0[.bottom] + 4 }
            }
            VStack(alignment: row.isMine ? .trailing : .leading, spacing: Theme.Spacing.xxs) {
                if showsAvatarColumn && position.startsRun {
                    AuthorHeader(name: row.authorName, color: Theme.Palette.author(message.authorId),
                                 isBot: row.author?.isBot == true, isSystem: row.author?.isSystem == true)
                        .padding(.leading, Theme.Spacing.m)
                }
                bubble
                    .alignmentGuide(.bubbleBottom) { $0[.bottom] }
                if !row.reactions.isEmpty {
                    ReactionCapsules(reactions: row.reactions, me: me, tapRemoves: { $0.tapRemoves(on: row) },
                                     onToggle: onToggleReaction, onShowDetails: onShowReactions)
                }
            }
            if !row.isMine { Spacer(minLength: Theme.Size.bubbleSideInset) }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.top, position.startsRun ? Theme.Spacing.betweenRuns : Theme.Spacing.inRun)
        .background(isHighlighted ? Theme.Palette.primary.opacity(0.15) : Color.clear)
        .animation(.easeInOut(duration: 0.3), value: isHighlighted)
    }

    /// The bubble in the list, with its touches: UIKit's on iOS 18 and later, SwiftUI's before and on the Mac.
    @ViewBuilder private var interactiveBubble: some View {
        #if os(iOS)
        if #available(iOS 18, *), let onLongPress {
            touchBubble(onLongPress)
        } else {
            legacyBubble
        }
        #else
        legacyBubble
        #endif
    }

    #if os(iOS)
    /// iOS 18 and later (#329): UIKit touches on the whole bubble (`bubbleTouch`). It shrinks while a
    /// finger rests on it (#283), and a double tap anywhere on a text message reacts.
    @available(iOS 18, *)
    private func touchBubble(_ onLongPress: @escaping (@escaping () -> CGRect) -> Void) -> some View {
        let box = frameBox
        let doubleTap = onDoubleTap.flatMap { react in
            Self.reactsAnywhere(message) ? { if let emoji = react() { pop = ReactionPop.Shown(emoji: emoji) } } : nil
        }
        return doubleTappable(bubble)
            .scaleEffect(isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.2), value: isPressed)
            // Outside the scale, so the menu's copy gets the bubble's full size, not the pressed one.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frameBox.frame = $0 }
            .bubbleTouch(onPress: { isPressed = $0 }, onLongPress: { onLongPress { box.frame } }, onDoubleTap: doubleTap)
            .opacity(isMenuTarget ? 0 : 1)
            // Its recognizer may go away mid-press (the menu's actions emptied): never come back shrunk.
            .onDisappear { isPressed = false }
    }
    #endif

    /// The double tap on the whole bubble (iOS 18): text messages, a link card included. Photos, videos, files,
    /// voice messages, polls and Bijoux keep their own taps.
    private static func reactsAnywhere(_ message: MessageRecord) -> Bool {
        message.kind == "text" && !message.isDeleted
    }

    /// iOS 17 and the Mac: the long press in SwiftUI, the double tap on the text only (`reactsToDoubleTap`).
    /// The long press (fails on movement, so scrolling never opens it) has priority over the photo and
    /// quote buttons inside: held, it opens the menu and they do nothing; a short tap fails it and reaches them.
    @ViewBuilder private var legacyBubble: some View {
        if let onLongPress {
            let box = frameBox
            doubleTappable(bubble)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frameBox.frame = $0 }
                .highPriorityGesture(
                    LongPressGesture(minimumDuration: 0.35, maximumDistance: 10)
                        .onEnded { _ in onLongPress { box.frame } }
                )
                .opacity(isMenuTarget ? 0 : 1)
        } else {
            doubleTappable(bubble)
        }
    }

    /// The emoji a double tap put on pops over the bubble (#131).
    @ViewBuilder private func doubleTappable(_ bubble: some View) -> some View {
        if onDoubleTap != nil {
            bubble
                .overlay {
                    if let pop {
                        ReactionPop(emoji: pop.emoji)
                            .id(pop.id)
                            .task(id: pop.id) {
                                try? await Task.sleep(for: .milliseconds(900))
                                if self.pop?.id == pop.id { self.pop = nil }
                            }
                    }
                }
        } else {
            bubble
        }
    }

    /// The double tap (#131) sits on the text of a text message only. A tap gesture anywhere else in the
    /// bubble (its footer, its background) held back the photo's button for good (UI test
    /// `DoubleTapReactionTests`), so photos, files, voice messages and texts with a link card keep
    /// the long press only. Simultaneous, so a link in the text still opens at the first tap.
    /// On iOS 18 the whole bubble takes the double tap instead (`touchBubble`).
    private func reactsToDoubleTap(_ view: some View) -> some View {
        let enabled = onDoubleTap != nil && message.kind == "text" && linkPreview == nil && !usesBubbleTouch
        return view.simultaneousGesture(TapGesture(count: 2).onEnded {
            if let emoji = onDoubleTap?() { pop = ReactionPop.Shown(emoji: emoji) }
        }, including: enabled ? .all : .subviews)
    }

    /// The bubble's touches are UIKit's (`touchBubble`): iOS 18 and later, with a menu.
    private var usesBubbleTouch: Bool {
        #if os(iOS)
        if #available(iOS 18, *) { return onLongPress != nil && !isPreview }
        #endif
        return false
    }

    /// A Bijou's card is a bubble of its own (banner, buttons); every other message is the usual bubble.
    @ViewBuilder private var bubble: some View {
        if let card = bijouCard {
            BijouCard(card: card, authorName: row.authorName.text, mine: row.isMine,
                      createdAt: message.createdAt, isPreview: isPreview)
                .accessibilityActions {
                    if !isPreview { ForEach(menuAccessibilityActions) { action in Button(action.title, action: action.perform) } }
                }
        } else {
            messageBubble
        }
    }

    /// The card of a `bijou` message; without one (a server rolled back), its fallback text shows as usual.
    private var bijouCard: BijouCardDTO? {
        guard message.kind == "bijou", !message.isDeleted else { return nil }
        return message.bijou
    }

    private var messageBubble: some View {
        FooterLayout(spacing: Theme.Spacing.xs) {
            if let reply = row.reply, !message.isDeleted {
                if let onTapReply {
                    Button(action: onTapReply) { ReplyQuote(reply: reply, onOutgoing: row.isMine, customColor: customText).fontDesign(design) }
                        .buttonStyle(.plain)
                } else {
                    ReplyQuote(reply: reply, onOutgoing: row.isMine, customColor: customText).fontDesign(design)
                }
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) { content }
                // A link or file card sets the bubble's width: the text wraps at the card's edge.
                .frame(maxWidth: linkPreview == nil && !showsFileCard ? nil : LinkPreviewCard.width)
            if let privateTranslation {
                privateTranslationMark(privateTranslation)
            } else if let translation {
                translationMark(translation)
            }
            if isTranslating && !message.isDeleted {
                Text(verbatim: PrivateTranslations.pendingLine)
                    .font(Theme.Typography.messageMeta)
                    .fontDesign(design)
                    .foregroundStyle(metaColor)
                    .accessibilityIdentifier("bubble.translating")
            }
            footer
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .foregroundStyle(textColor)
        .background(bubbleFill, in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
        // A poll keeps its rows apart: combined, VoiceOver could not vote.
        .accessibilityElement(children: showsPoll ? .contain : .combine)
        .accessibilityLabel(MessageText.accessibilityLabel(
            authorName: row.author == nil ? nil : row.authorName.text, isMine: row.isMine, date: message.createdAt, kind: message.kind,
            body: shownMessage.body, deleted: message.isDeleted, status: message.status, receipt: row.receipt,
            voice: voiceForSpeech, file: message.file, animated: message.image?.animated == true, video: message.video))
        // The jump to a quoted message flashes it; VoiceOver hears it too.
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier(isPreview ? "messageMenu.bubble" : "bubble-\(message.status.rawValue)")
        .accessibilityActions {
            if !isPreview { accessibilityActionButtons }
        }
        // Translated again after « Masquer la traduction »: the translation shows first.
        .onChange(of: row.privateTranslation) { showsTranslationOriginal = false }
    }

    /// The voice data as VoiceOver says it: an audio learnt expired (410) counts as expired.
    private var voiceForSpeech: VoiceDTO? {
        guard var voice = shownMessage.voice else { return nil }
        if voicePlayer?.isExpired(message.mediaId) == true { voice.audioExpired = true }
        return voice
    }

    @ViewBuilder private var accessibilityActionButtons: some View {
        Group {
            if message.status == .failed { Button("Réessayer", action: onRetry) }
            if let onReply { Button("Répondre", action: onReply) }
            if let onTapReply { Button("Voir le message cité", action: onTapReply) }
            if message.kind == "image", let mediaId = message.mediaId, !message.isDeleted {
                Button(message.image?.animated == true ? "Agrandir le GIF" : "Agrandir la photo") { onOpenImage(mediaId) }
            }
            if message.kind == "video", let mediaId = message.mediaId, message.status == .sent, !message.isDeleted {
                Button("Lire la vidéo") { onOpenVideo(mediaId) }
            }
            if message.kind == "voice", !message.isDeleted, let mediaId = message.mediaId,
               message.voice?.audioExpired != true, voicePlayer?.isExpired(mediaId) != true {
                Button(voicePlayer?.currentId == mediaId && voicePlayer?.isPlaying == true ? "Pause" : "Écouter le vocal") {
                    voicePlayer?.toggle(mediaId: mediaId)
                }
            }
            if message.kind == "voice", case .summary = Voice.transcript(shownMessage.voice, expired: voiceForSpeech?.audioExpired == true) {
                Button(showsFullTranscript ? "Masquer la transcription" : "Voir la transcription") {
                    showsFullTranscript.toggle()
                }
            }
            if showsFileCard, let mediaId = message.mediaId {
                Button("Ouvrir le fichier") {
                    fileOpener?.open(mediaId: mediaId, name: message.file?.name ?? FileAttachment.defaultName)
                }
            }
            if let url = linkPreview?.webURL {
                Button("Ouvrir le lien") { openURL(url) }
            }
            if privateTranslation != nil {
                Button(PrivateTranslations.toggle(showsOriginal: showsTranslationOriginal)) {
                    showsTranslationOriginal.toggle()
                }
            } else if translation?.original != nil {
                Button(MessageText.translationToggle(showsOriginal: showsOriginal)) { showsOriginal.toggle() }
            }
            ForEach(menuAccessibilityActions) { action in Button(action.title, action: action.perform) }
        }
    }

    @ViewBuilder private var content: some View {
        if message.isDeleted {
            Text("Message supprimé").italic().foregroundStyle(metaColor).fontDesign(design)
        } else {
            if message.kind == "image" { photo }
            if message.kind == "video" {
                VideoMessageView(message: message, pendingPoster: row.pendingImage, uploadFraction: uploadFraction,
                                 isSaved: row.isSaved, isPreview: isPreview, onOpen: onOpenVideo)
            }
            if message.kind == "voice" {
                VoiceMessageView(message: shownMessage, textColor: textColor, metaColor: metaColor,
                                 showsFullTranscript: $showsFullTranscript)
            }
            if message.kind == "file" {
                FileMessageView(message: message, onOutgoing: row.isMine, customColor: customText,
                                uploadFraction: uploadFraction, isPreview: isPreview)
                    .fontDesign(design)
            }
            if message.kind == "poll", let poll = message.poll {
                PollCard(messageId: message.id, poll: poll, onOutgoing: row.isMine, customColor: customText,
                         menuActions: menuAccessibilityActions, isPreview: isPreview)
                    .fontDesign(design)
            }
            if message.kind == "system" {
                Text(verbatim: message.body)
                    .font(Theme.Typography.messageBody).fontDesign(design).fixedSize(horizontal: false, vertical: true)
            } else if !message.body.isEmpty, message.kind != "poll" || message.poll == nil {
                // A poll without its `poll` object (a server rolled back) shows its fallback text. Translated for
                // me alone, the translation in its place.
                reactsToDoubleTap(
                    MarkdownText(source: shownMessage.body, onOutgoing: row.isMine, style: style, mentionNames: mentionNames)
                        #if os(macOS)
                        // Selectable for copying a part (#197): a drag, or a double click on a word, then ⌘C.
                        // The right click keeps the message menu (`messageMenuOnSelectableText`), not the
                        // system's; the marker tells that text from other selectable ones (the « Infos » panel).
                        .textSelection(.enabled)
                        .marksMessageText()
                        #endif
                )
            }
            if let linkPreview {
                LinkPreviewCard(preview: linkPreview, onOutgoing: row.isMine, customColor: customText)
                    .fontDesign(design)
                    .padding(.top, Theme.Spacing.xxs)
            }
        }
    }

    private var showsPoll: Bool { message.kind == "poll" && message.poll != nil && !message.isDeleted }

    /// The translation of a `/traduire` message, not once deleted.
    private var translation: TranslationDTO? {
        message.isDeleted ? nil : message.translation
    }

    /// My own translation of it (« Traduire », on this device), not once deleted.
    private var privateTranslation: PrivateTranslationRecord? {
        message.isDeleted ? nil : row.privateTranslation
    }

    /// The message as the bubble shows it: translated for me alone, the translation in place of its text, its
    /// caption or its transcript (whole, without the summary), unless « Voir l'original » brought the original back.
    private var shownMessage: MessageRecord {
        guard let text = PrivateTranslations.shownText(row, showsOriginal: showsTranslationOriginal) else { return message }
        var shown = message
        if shown.kind == "voice", var voice = shown.voice {
            voice.transcript = text
            voice.summary = nil
            shown.voice = voice
        } else {
            shown.body = text
        }
        return shown
    }

    /// « 🌐 Traduit de l'anglais · Voir l'original » under the translated text, the `/traduire` mark's line: a tap (a
    /// click on the Mac) puts the original back in its place, « · Voir la traduction » then. A plain button, like
    /// `translationMark`'s: the bubble's long press and double tap leave its single tap alone.
    private func privateTranslationMark(_ translation: PrivateTranslationRecord) -> some View {
        Button { showsTranslationOriginal.toggle() } label: {
            Text(verbatim: PrivateTranslations.line(translation, showsOriginal: showsTranslationOriginal))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
        .font(Theme.Typography.messageMeta)
        .fontDesign(design)
        .foregroundStyle(metaColor)
        .accessibilityIdentifier("bubble.privateTranslation")
    }

    /// « 🌐 Traduit du français · Voir l'original » under the text, like « ⏰ Reviendra le … »: a tap (a click on
    /// the Mac) unfolds the original in the meta colour under it. A plain button, like the voice transcript's: the
    /// bubble's long press and double tap leave its single tap alone.
    @ViewBuilder private func translationMark(_ translation: TranslationDTO) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            if let original = translation.original {
                Button { showsOriginal.toggle() } label: {
                    Text(verbatim: MessageText.translationLine(translation, showsOriginal: showsOriginal))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bubble.translation")
                if showsOriginal {
                    Text(verbatim: original)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("bubble.translation.original")
                }
            } else {
                Text(verbatim: translation.label)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("bubble.translation")
            }
        }
        .font(Theme.Typography.messageMeta)
        .fontDesign(design)
        .foregroundStyle(metaColor)
    }

    /// A file message's card (its caption, if any, is the body under it).
    private var showsFileCard: Bool { message.kind == "file" && !message.isDeleted }

    /// The card of the message's first link, on text messages that are not deleted, for a web link only.
    private var linkPreview: LinkPreviewDTO? {
        guard message.kind == "text", !message.isDeleted, let preview = message.linkPreview, preview.webURL != nil else { return nil }
        return preview
    }

    @ViewBuilder private var photo: some View {
        if let image = message.image, image.animated {
            animatedPhoto(image)
        } else {
            stillPhoto
        }
    }

    /// An animated GIF or WebP (#13): its own size, the file playing or the JPEG thumbnail, « GIF » in a corner.
    private func animatedPhoto(_ image: ImageDTO) -> some View {
        let size = BubbleImageSize.fitted(width: image.width, height: image.height) ?? CGSize(width: 200, height: 150)
        let pixels = Int(max(size.width, size.height) * 3)
        return ZStack(alignment: .bottomLeading) {
            if let mediaId = message.mediaId {
                Button { onOpenImage(mediaId) } label: {
                    if playsAnimation, let mediaBaseURL {
                        AnimatedImageView(source: .url(MediaAuth.url(baseURL: mediaBaseURL, mediaId: mediaId, thumbnail: false)),
                                          playing: true, contentMode: .fill, maxPixelSize: pixels) {
                            MediaImage(mediaId: mediaId, contentMode: .fill)
                        }
                    } else {
                        MediaImage(mediaId: mediaId, contentMode: .fill)
                    }
                }
                .buttonStyle(.plain)
                .photoDrag(mediaId: mediaId, date: message.createdAt, mime: image.mime, baseURL: mediaBaseURL)
                .accessibilityLabel(GifText.bubbleLabel)
            } else if let gifId = row.pendingGifId, let mediaBaseURL {
                AnimatedImageView(source: .url(MediaAuth.gifPreviewURL(baseURL: mediaBaseURL, id: gifId)),
                                  playing: playsAnimation, contentMode: .fill, maxPixelSize: pixels) {
                    Theme.Palette.placeholder
                }
                .accessibilityLabel(GifText.bubbleLabel)
            } else if let pendingImage = row.pendingImage {
                AnimatedImageView(source: .data(id: row.message.clientId ?? row.message.id, pendingImage), playing: playsAnimation, contentMode: .fill,
                                  maxPixelSize: pixels) {
                    Theme.Palette.placeholder
                }
                .overlay { if let uploadFraction { ProgressRing(fraction: uploadFraction) } }
                .accessibilityLabel(GifText.bubbleLabel)
            } else {
                Theme.Palette.placeholder
            }
            GifBadge().padding(6)
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .topTrailing) {
            if showsSavedBadge { SavedBadge().padding(6) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.thumbnail, style: .continuous))
    }

    @ViewBuilder private var stillPhoto: some View {
        Group {
            if let mediaId = message.mediaId {
                Button { onOpenImage(mediaId) } label: {
                    MediaImage(mediaId: mediaId, contentMode: .fit)
                        .frame(minWidth: 120, minHeight: 90)
                }
                .buttonStyle(.plain)
                .photoDrag(mediaId: mediaId, date: message.createdAt, baseURL: mediaBaseURL)
                .accessibilityLabel("Photo, toucher pour agrandir")
            } else if let pendingImage = row.pendingImage, let image = PlatformImage(data: pendingImage) {
                Image(platformImage: image).resizable().scaledToFit()
                    .overlay { if let uploadFraction { ProgressRing(fraction: uploadFraction) } }
            } else {
                Theme.Palette.placeholder.frame(width: 200, height: 150)
            }
        }
        .frame(maxWidth: Theme.Size.thumbnailMaxWidth, maxHeight: Theme.Size.thumbnailMaxHeight)
        // On the visible corner: a tall photo is cut to the frame.
        .overlay(alignment: .topTrailing) {
            if showsSavedBadge { SavedBadge().padding(6) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.thumbnail, style: .continuous))
    }

    private var footer: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if message.viaAgent && !message.isDeleted {
                Text("✨ " + MessageText.viaAgentLabel(authorName: row.authorName.text, isMine: row.isMine))
            }
            if let remindAt = message.remindAt, !message.isDeleted { Text(DateLabels.remindAt(remindAt)) }
            if message.editedAt != nil && !message.isDeleted { Text("modifié") }
            Text(DateLabels.time(message.createdAt))
            if row.isMine { DeliveryStateView(status: message.status, receipt: row.receipt, onRetry: onRetry) }
        }
        .font(Theme.Typography.messageMeta)
        .fontDesign(design)
        // Solid colours, no opacity: default pairs checked by BrandColorTests, custom pairs by MessageStyle.
        .foregroundStyle(metaColor)
    }
}

/// Stacks the bubble's children leading-aligned, the last one (the footer) trailing. The bubble is as wide
/// as its widest child, so a short message stays a short bubble (a `maxWidth: .infinity` footer would
/// stretch every bubble to the full row).
private struct FooterLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = subviews.map { $0.sizeThatFits(proposal).width }.max() ?? 0
        // Heights are measured at the final width, the one `placeSubviews` proposes.
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            let x = index == subviews.count - 1 ? bounds.maxX - size.width : bounds.minX
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            y += size.height + spacing
        }
    }
}

/// Not observed: the frame changes on every scroll step and must not redraw the bubble.
private final class FrameBox {
    var frame: CGRect = .zero
}

#Preview("Bubbles") {
    ScrollView {
        VStack(spacing: 0) {
            ForEach(Array(PreviewData.rows.enumerated()), id: \.offset) { index, row in
                MessageBubble(row: row, position: PreviewData.positions[index], isGroup: true)
            }
        }
    }
}

private extension VerticalAlignment {
    /// The bottom of a message's bubble, not of its row (which ends with its reactions).
    enum BubbleBottom: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.bottom] }
    }
    static let bubbleBottom = VerticalAlignment(BubbleBottom.self)
}

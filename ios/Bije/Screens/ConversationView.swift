import BijeKit
import GRDB
import os
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Messages (inverted LazyVStack, 50 more from GRDB each time the top is reached), composer,
/// reply and « Qui a lu » (or saving a photo received) by swipe (`bubbleSwipe`), reactions and edit/delete from a
/// long-press overlay, typing line, summary pill.
struct ConversationView: View {
    static let pageSize = 50
    private static let log = Logger(subsystem: "com.riento.bije", category: "conversation")

    let conversationId: String
    @Environment(LiveSession.self) private var live
    /// The conversation's account (multi-server), and every account for its badge; absent in previews.
    @Environment(\.accountId) private var accountId
    @Environment(AccountManager.self) private var accounts: AccountManager?
    /// How to leave this screen, kept out of `body` (#249): see `LeaveCapture`.
    @State private var leave = LeaveBox()
    /// Absent in previews.
    @Environment(AppNavigator.self) private var navigator: AppNavigator?

    @State private var rows: [MessageRow] = []
    /// The page size `rows` was read with (nil before the first read): `limit` may already be larger.
    @State private var rowsLimit: Int?
    @State private var limit = pageSize
    @State private var details: ConversationDetails?
    /// The emoji row of the long-press menu: my list for this conversation, the group's, mine, or the built-in one.
    @State private var quickReactionEmojis = QuickReactions.builtIn
    /// Whether others' styles show here (my choice for this conversation, else « Afficher les styles des
    /// autres »), handed to the bubbles (and the menu's copy) through the environment.
    @State private var showOthersStyles = SettingsDTO().showOthersStyles
    @State private var loadedDetails = false
    /// Holds the read position while the summary pill is offered (ruling R1).
    @State private var gate = SummaryGate()
    /// Id of the newest row while it is on screen (`shownRows`).
    @State private var newestOnScreen: String?
    /// The « ↓ » button: visible while the newest message is off screen.
    @State private var jump = JumpToLatest()
    /// A scroll the list performs once (`ScrollViewReader` lives inside `messageList`).
    @State private var scrollRequest: ScrollRequest?
    /// The « non lus » bar's row, kept in place near the top (`scrollPosition`) while the banners and
    /// the summary pill resize the list at open, until the user scrolls or jumps. Otherwise nothing
    /// is held: the list keeps its usual behaviour (the newest message stays at the bottom).
    @State private var heldRow: String?
    /// Server id of the quoted message to bring on screen once its page is loaded.
    @State private var jumpTarget: String?
    /// The message of the notification that opened the screen (#50): it opens on it, centred and
    /// flashing, rather than on the « non lus » bar. Kept until it is shown or a sync shows it is gone.
    @State private var notifiedMessageId: String?
    /// Its seq, known when it is a result of the list's message search (#31): the history is loaded up to it at once.
    @State private var notifiedSeq: Int64?
    /// The history is loaded from the server up to a message to jump to (#31): « Chargement du message… ».
    @State private var loadingHistory = false
    /// The message that load is for. A newer jump replaces it (the latest request wins); nil: a jump within the
    /// store took over, the load's end does nothing.
    @State private var historyTarget: HistoryTarget?
    /// The load under way, and its generation: another conversation (the Mac reuses the screen) cancels it, and an
    /// older load's end never touches a newer one's state.
    @State private var historyTask: Task<Void, Never>?
    @State private var historyGeneration = 0
    /// The search in this conversation (#31), nil while closed: a field in place of the header, its results over the
    /// messages, then a bar in place of the composer to move from one result to the next.
    @State private var search: MessageSearchModel?
    /// « Demander à l'IA » above its results (spec 2026-11-06-ask-ai-search-design.md), made and dropped with it.
    @State private var askAI: AskAIModel?
    @State private var searchText = ""
    /// The results from the discussions of the Bijoux born here (spec 2026-11-20-conversation-bijoux-design.md): their
    /// titles and their authors' names there, read from the store as results come.
    @State private var searchElsewhere = SearchElsewhere()
    /// The results cover the messages; hidden once one is chosen, shown again by « Résultats » or a new query.
    @State private var showingSearchResults = true
    @FocusState private var searchFocused: Bool
    /// Row id flashing after a jump.
    @State private var highlightedId: String?
    /// My read position when the screen opened, frozen for the visit (the « non lus » bar).
    @State private var lastReadAtOpen: Int64?
    /// The conversation's last seq at the same moment: later arrivals never join the bar.
    @State private var lastSeqAtOpen: Int64?
    /// The unread count at the same moment.
    @State private var unreadAtOpen: Int64?
    /// Marked « non lu » when the screen opened: the first read clears the mark. One set while the
    /// screen is open (the Mac's list, another device) stays until the next visit.
    @State private var markedUnreadAtOpen = false
    /// Where the screen opens, decided once: the « non lus » bar or the newest message. Nothing is
    /// marked seen while undecided (the list starts on the newest message before it scrolls up).
    @State private var landing: UnreadLanding.Decision = .wait
    /// Rows really on screen (`RowVisibility`), kept outside SwiftUI's state (no redraw on each
    /// change). The lazy list also builds rows just past its edges: `onAppear` is not « seen ».
    @State private var shownRows = ShownRows()
    /// The scroll to the bar is over: marking seen may resume.
    @State private var landingSettled = false
    /// Row whose « + » was tapped in the reaction bar (or « Réagir » in its accessibility actions).
    @State private var emojiPickerRow: MessageRow?
    /// The message whose long-press menu is open.
    @State private var menuTarget: MessageMenuTarget?
    /// What was chosen in that menu, run once it is gone (a sheet cannot open while it closes).
    @State private var afterMenu: (() -> Void)?
    /// The message list on screen (below the header and banners, above the composer): the menu stays in it.
    @State private var listFrame: CGRect = .zero
    /// The header's name and members on one line each, uncut: wider than the bar's room, they are cut.
    @State private var headerTextNaturalWidth: CGFloat = 0
    /// A long press is waiting for the keyboard to go before the menu opens.
    @State private var openingMenu = false
    @State private var draft = ""
    /// The « @ » list's keyboard on the Mac (#159): the selected row, and an « @ » Escape closed.
    @State private var mentionMenu = SuggestionMenuState()
    /// The « IA (n) » row of the « @ » list, unfolded; folded again for each new mention.
    @State private var aiUnfolded = false
    @State private var emojiMenu = SuggestionMenuState()
    /// The « / » list (#267): the selected row on the Mac, and a « / » Escape closed.
    @State private var commandMenu = SuggestionMenuState()
    @State private var replyTo: MessageRow?
    /// Bumped to give the composer the focus (after « Répondre »).
    @State private var composerFocusRequest = 0
    /// Bumped to take the focus away from the composer (before the details are pushed).
    @State private var composerBlurRequest = 0
    @State private var editing: MessageRow?
    /// Local reply suggestions (#217): the setting, and the app's one center (`LocalReplyModel.sharedCenter()`),
    /// made on first use where the Mac has the on-device model (never on the iPhone).
    @AppStorage("replySuggestions.enabled") private var replySuggestionsEnabled = false
    @State private var replySuggestions: ReplySuggestionCenter?
    @State private var photoItem: PhotosPickerItem?
    /// A photo chosen on the iPhone (library, camera, paste): shown above the field, sent with « Envoyer ».
    @State private var pendingPhoto: PendingPhoto?
    /// A chosen (or, on the Mac, dropped) file: its copy waits above the field, sent with « Envoyer ». One
    /// item waits at a time: a file replaces a pending photo or video, and the other way round.
    @State private var pendingFile: StagedFile?
    /// A chosen video (library, camera, the Mac's file or drop): compressed while it waits above the field, sent with
    /// « Envoyer » once ready (spec 2026-11-12-video-messages-design.md).
    @State private var pendingVideo: PendingVideo?
    /// Its loading and compression; cancelled by its ✕, or when another item replaces it.
    @State private var videoPreparation: Task<Void, Never>?
    /// The system's file picker: « Choisir un fichier » (« Joindre un fichier… » on the Mac, any file) or the
    /// Mac's « Choisir une photo ou une vidéo… ». One importer for both: two on one screen clash.
    @State private var showingFilePicker = false
    @State private var filePickerMode = FilePickerMode.file
    /// Opens the files of this screen's bubbles: download, then Quick Look.
    @State private var fileOpener = FileOpener()
    @State private var showingCamera = false
    /// The camera permission was refused: the alert explains how to allow it.
    @State private var cameraDenied = false
    /// The voice message being recorded (#14); dropped when the screen is left.
    @State private var recorder = VoiceRecorder()
    /// Plays the voice messages of this screen, one at a time (#14).
    @State private var player = VoicePlayer()
    @Environment(\.scenePhase) private var scenePhase
    /// The microphone permission was refused: the alert explains how to allow it.
    @State private var microphoneDenied = false
    @State private var summaryCount: Int64?
    @State private var viewerPhoto: ViewedPhoto?
    /// The video playing full screen.
    @State private var viewerVideo: ViewedVideo?
    /// The animated bubbles on screen; the 3 newest play, even with « Réduire les animations » (#13).
    @State private var animatedSlots = AnimatedSlots()
    @State private var photoSaved = false
    @Environment(\.mediaBaseURL) private var mediaBaseURL
    /// The « Réactions » sheet is open on this message.
    @State private var reactionsTarget: ReactionsTarget?
    /// The « Qui a lu » sheet is open on this message.
    @State private var readersTarget: ReadersTarget?
    /// The message whose « Traduire en… » list is open.
    @State private var translateTarget: TranslateTarget?
    @State private var error: String?
    /// The GIF picker is open (#13).
    @State private var showingGifs = false
    @State private var showingPollComposer = false
    /// The question the poll form starts with: what followed « /sondage » (#267), empty from the « + » menu.
    @State private var pollQuestion = ""
    /// « Votes » or « Ajouter une réponse », opened from a poll's card.
    @State private var pollSheet: PollSheetRequest?
    /// « ⏰ Rappel programmé pour … » for two seconds after a `/rappel` or `/rappelperso` was set (#285).
    @State private var reminderNotice: String?
    /// A `/rappel` or `/rappelperso` waits for the server: a second « Envoyer » does not set it twice.
    @State private var schedulingReminder = false
    /// The Bijou form, from the « + » menu or the suggestion bar (#228).
    @State private var bijouComposer: BijouComposerRequest?
    /// A Bijou's page pushed over the conversation (a card's « Ouvrir », the title of a Bijou's discussion).
    @State private var openedBijou: String?
    /// Opened on an id the store did not know: the next successful sync decides whether to pop.
    @State private var awaitingSync = false
    /// The details screen is pushed on top: the conversation screen is covered, not left.
    @State private var showingDetails = false
    /// Bumped when the Mac's side panel closes: it reopens fresh, on « Infos ».
    @State private var detailsGeneration = 0
    /// The composer has the keyboard focus (the Mac's ⌘V sends an image only from there or from no field).
    @State private var composerFocused = false
    /// The people I blocked (#3): their group messages are grey lines, the composer of our direct conversation closed.
    @State private var blockedIds: Set<String> = []
    /// The grey lines tapped open during this visit.
    @State private var revealedIds: Set<String> = []
    /// « Signaler » is open on this message.
    @State private var reportTarget: ReportTarget?
    /// « Merci, le message a été signalé. » for two seconds.
    @State private var reportedNotice: String?
    /// « Bloquer aussi » failed after the report went through: said once the report sheet is gone.
    @State private var reportBlockError: String?
    /// « Bloquer <nom> » from a message's menu asks first.
    @State private var blockRequest: BlockRequest?

    private var positions: [BubblePosition] {
        MessageLayout.positions(newestFirst: rows.map {
            MessageLayout.Item(authorId: $0.message.authorId, date: $0.message.createdAt, isSystem: $0.message.kind == "system")
        })
    }

    /// Built in steps, each erased (`AnyView`) and given to the next. As one chain, the screen's type nested so deeply
    /// that reading it overflowed the main thread's 1 MB stack when the conversation was pushed (1.0.0 on iOS 26.5).
    /// Steps are called one after the other, never one inside another, so their stack frames do not add up. A new
    /// sheet or observation goes in a step, not in a longer chain.
    var body: some View {
        let layout = screenLayout
        let bars = withBars(layout)
        let messageSheets = withMessageSheets(bars)
        let composerSheets = withComposerSheets(messageSheets)
        let screen = withNotices(composerSheets)
        let followed = withLifecycle(screen)
        withObservations(followed)
    }

    /// The messages and the bar under them.
    private var screenLayout: AnyView {
        let messages = AnyView(messageList)
        let results = AnyView(searchResults)
        let bottom = AnyView(bottomBar)
        let view = VStack(spacing: 0) {
            if search != nil {
                ConversationSearchField(text: $searchText, focused: $searchFocused, closesOnEscape: !showingDetails,
                                        onSubmit: { showingSearchResults = true }, onClose: closeSearch)
            }
            messages
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { listFrame = $0 }
                #if DEBUG
                .modifier(UITestLinkCapture())
                #endif
                .overlay { results }
                .overlay(alignment: .top) {
                    if loadingHistory { LoadingMessageBanner() }
                }
            bottom
                // Escape in the search field gives the cursor back to the composer.
                .onChange(of: navigator?.composerFocusRequest) { composerFocusRequest += 1 }
        }
        return AnyView(view)
    }

    /// The title, the toolbar and the details.
    private func withBars(_ content: AnyView) -> AnyView {
        let view = content
        .navigationTitle(details?.title ?? "")
        .inlineNavigationTitle()
        // The Mac: the name shows once, in the header below (#58).
        .hidesWindowTitle()
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: Theme.Spacing.s) {
                    // A photo opens full screen; without one, the avatar belongs to the details button.
                    if let photo = headerPhoto {
                        Button { viewerPhoto = ViewedPhoto(id: photo, date: nil) } label: { headerAvatar }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Photo de \(details?.title ?? "")")
                            .accessibilityIdentifier("conversation.header.avatar")
                    }
                    // A second click closes the Mac's side panel (#56). A Bijou's discussion opens its Bijou.
                    Button {
                        if let bijouId = details?.bijouId { openedBijou = bijouId } else { showingDetails.toggle() }
                    } label: {
                        HStack(spacing: Theme.Spacing.s) {
                            if headerPhoto == nil { headerAvatar }
                            // The bar gives its title the title's whole width: a long list of members
                            // spilled under the back button (#64). A fixed width truncates it.
                            headerText
                                .frame(width: headerTextWidth)
                                .background {
                                    headerText.fixedSize().hidden()
                                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerTextNaturalWidth = $0 }
                                }
                        }
                    }
                    .accessibilityLabel(details?.title ?? "")
                    .accessibilityHint(details?.bijouId == nil ? "Infos de la conversation" : "Voir le Bijou")
                    .accessibilityIdentifier("conversation.header")
                }
            }
            // The search in this conversation (#31); ⌘F stays the list's search on the Mac.
            ToolbarItem(placement: .trailingBar) {
                Button { openSearch() } label: {
                    Image(systemName: "magnifyingglass")
                        .frame(minWidth: Theme.Size.minTapTarget, minHeight: Theme.Size.minTapTarget)
                }
                // Not while a voice message is being recorded: the search takes the composer's place.
                .disabled(details == nil || recorder.phase != .idle)
                .help(MessageSearch.fieldPrompt)
                .accessibilityLabel(MessageSearch.fieldPrompt)
                .accessibilityIdentifier("conversation.search")
            }
            #if os(macOS)
            // The side panel's close button, above it. Declared here, not in the panel: an item of the
            // panel's own toolbar stayed on screen after the panel closed.
            if showingDetails {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingDetails = false } label: {
                        Label("Fermer les infos", systemImage: "xmark")
                    }
                    .help("Fermer (Échap)")
                    .accessibilityIdentifier("conversation.details.close")
                }
            }
            #endif
        }
        #if os(macOS)
        // The Mac: the details open in a side panel, the conversation stays visible.
        // Opened by a click on the name; closed by it again, the little cross, or Escape.
        .inspector(isPresented: $showingDetails) {
            // The panel takes the whole height, up to the window's top edge, with its title in the
            // toolbar's band: the conversation's bar no longer runs over it. The cross is a toolbar
            // item (see the toolbar): a plain button in that band stops getting clicks once a sheet
            // has been shown.
            VStack(spacing: 0) {
                Text("Infos").font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.l)
                    .frame(height: 52)
                Divider()
                ConversationDetailsView(conversationId: conversationId).id(detailsGeneration)
            }
            .ignoresSafeArea(.container, edges: .top)
                .inspectorColumnWidth(min: 280, ideal: 340, max: 480)
        }
        .background {
            if showingDetails {
                Button("Masquer les infos") { showingDetails = false }
                    .keyboardShortcut(.cancelAction)
                    .hidden()
            }
        }
        .onChange(of: showingDetails) { _, open in if !open { detailsGeneration += 1 } }
        // Opening a conversation puts the cursor in its composer.
        .task { composerFocusRequest += 1 }
        #else
        // The search field takes the header's place (#31).
        .toolbar(search == nil ? Visibility.automatic : .hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showingDetails) {
            ConversationDetailsView(conversationId: conversationId)
        }
        // The composer gives up the focus before the details are pushed. Kept, SwiftUI gave it back
        // during the pop: the keyboard came up but the bottom bar stayed under it.
        .onChange(of: showingDetails) { _, open in if open { composerBlurRequest += 1 } }
        // Same for a Bijou opened from its discussion's title or from a card: the keyboard came back over the bar.
        .onChange(of: openedBijou) { _, id in if id != nil { composerBlurRequest += 1 } }
        #endif
        return AnyView(view)
    }

    /// What opens from the messages: summary, viewers, menu and the sheets about one message.
    private func withMessageSheets(_ content: AnyView) -> AnyView {
        let view = content
        .sheet(item: Binding(get: { summaryCount.map(SummaryRequest.init) }, set: { summaryCount = $0?.unreadCount }),
               onDismiss: { release(.summaryClosed) }) {
            SummarySheet(conversationId: conversationId, unreadCount: $0.unreadCount).macSheet()
        }
        .coverOrSheet(item: $viewerPhoto) { photo in
            // A message's photo saved from the viewer is marked « Déjà enregistrée »; a profile photo is not.
            PhotoViewer(mediaId: photo.id, date: photo.date, image: photo.image,
                        onSaved: photo.isMessagePhoto ? { live.markSaved(mediaId: photo.id) } : nil)
        }
        .coverOrSheet(item: $viewerVideo) { video in
            VideoViewer(mediaId: video.id, baseURL: live.serverURL, token: live.tokens.token(),
                        onSaved: { live.markSaved(mediaId: video.id) })
        }
        // Presented without the system animation (the overlay animates itself), over a clear background.
        .coverOrSheet(item: $menuTarget, onDismiss: runAfterMenu) { target in
            let row = rows.first { $0.id == target.id } ?? target.row
            MessageMenuOverlay(
                target: target, isGroup: details?.isGroup == true, mentionNames: memberNames,
                reactions: row.acceptsReplies && reactionsOffered ? quickReactions(for: row) : nil,
                actions: menuActions(for: row),
                onReact: { toggle($0.emoji, on: row, isMine: $0.isMine) },
                onMoreReactions: { emojiPickerRow = row },
                onClose: closeMenu)
                .presentationBackground(.clear)
        }
        .sheet(item: $reactionsTarget) { target in
            // Read from the live rows: removing my reaction updates the list (and closes it when empty).
            let row = rows.first { $0.message.id == target.id }
            ReactionsSheet(reactions: row?.reactions ?? [], me: live.me) { emoji in
                if let row { toggle(emoji, on: row, isMine: true) }
            }
            .macSheet(width: 420, height: 420)
        }
        .sheet(item: $readersTarget) { target in
            // Read from the live rows and members: a read arriving moves its person to « Lu ».
            let row = rows.first { $0.message.id == target.id && $0.acceptsReplies }
            ReadBySheet(readBy: row.map { ReadBy.of($0.message, members: details?.members ?? [], me: live.me) },
                        me: live.me)
                .macSheet(width: 360, height: 420)
        }
        .sheet(item: $translateTarget) { target in
            TranslationLanguagesSheet(load: { try await live.translationLanguages() }) { language in
                // Read from the live rows: the message may have changed since the menu.
                guard let row = rows.first(where: { $0.message.id == target.id }), PrivateTranslations.canTranslate(row)
                else { return }
                translate(row, into: language.code)
            }
            .macSheet(width: 360, height: 420)
        }
        .sheet(item: $reportTarget, onDismiss: {
            // After the sheet: an alert asked while it is up would not show.
            if let blockError = reportBlockError {
                reportBlockError = nil
                error = blockError
            }
        }) { target in
            ReportSheet(target: target, submit: { reason, alsoBlock in
                try await live.report(messageId: target.messageId, reason: reason,
                                      alsoBlock: alsoBlock ? target.authorId : nil)
            }, onReported: { outcome in
                reportedNotice = Blocking.reportedText
                // The report went through; only « Bloquer aussi » failed: said, never sent again.
                reportBlockError = outcome.blockError
            })
            .macSheet(width: 420, height: 420)
        }
        .blockConfirmation($blockRequest) { setBlocked(true, userId: $0.userId) }
        return AnyView(view)
    }

    /// What opens from the composer, and the other screens pushed.
    private func withComposerSheets(_ content: AnyView) -> AnyView {
        let view = content
        .sheet(item: $emojiPickerRow) { row in
            EmojiPickerSheet { emoji in
                // A picker sets a reaction; it never removes one already there.
                let mine = row.reactions.first { $0.emoji == emoji }?.includesMe == true
                if !mine { toggle(emoji, on: row, isMine: false) }
            }
            .macSheet(width: 360, height: 260)
        }
        .navigationDestination(item: $openedBijou) { id in
            BijouView(bijouId: id, onOpenDiscussion: { discussion in
                // Its own discussion is this screen: back to it; another one opens from the list.
                if discussion == conversationId { openedBijou = nil } else { navigator?.pendingConversationId = discussion }
            })
            .id(id)
        }
        .sheet(item: $bijouComposer) { request in
            BijouComposerSheet(mode: .create(origin: conversationId, suggestion: request.suggestion),
                               initialTitle: request.title, initialStart: request.startsAt)
                .macSheet(width: 480, height: 720)
        }
        .sheet(isPresented: $showingPollComposer) {
            PollComposerSheet(question: pollQuestion) { poll in
                try await live.sendPoll(conversationId: conversationId, poll: poll)
            }
            .macSheet(width: 420, height: 560)
        }
        .sheet(item: $pollSheet) { request in pollSheetContent(request) }
        .sheet(isPresented: $showingGifs) {
            GifPickerView(load: gifLoader, onPick: sendGif)
                .environment(\.mediaBaseURL, mediaBaseURL)
                #if os(iOS)
                .presentationDetents([.medium, .large])
                #endif
        }
        .cameraCapture(isPresented: $showingCamera, denied: $cameraDenied,
                       onCapture: { image in Task { await stageCapturedPhoto(image) } },
                       onVideo: { url in stageVideo(owned: true) { url } })
        #if os(macOS)
        // Photos are files on the Mac: chosen (`FileAttachmentSupport`), or dropped on the conversation (one
        // message each). A screenshot's floating thumbnail has no file yet, only its image: sent as a photo.
        .onDrop(of: DroppedItems.types, isTargeted: nil) { providers in
            guard DroppedItems.canLoad(providers) else { return false }
            Task { receive(await DroppedItems.load(providers)) }
            return true
        }
        // Taken once the conversation it was dropped on is the one shown, loaded (the Mac reuses
        // the screen: it may still show the previous one).
        .onChange(of: navigator?.pendingDrop, initial: true) { takePendingDrop() }
        .onChange(of: details?.conversation.id) { takePendingDrop() }
        .messageMenuOnSelectableText()
        .onImagePaste {
            // Not from another field (the sidebar's search, the conversation's), not while editing a message.
            guard editing == nil, search == nil, composerFocused || !(NSApp.keyWindow?.firstResponder is NSText) else { return false }
            pasteImage()
            return true
        }
        #endif
        return AnyView(view)
    }

    /// Alerts and banners, and what follows the rows on screen.
    private func withNotices(_ content: AnyView) -> AnyView {
        let view = content
        .errorAlert($error)
        .microphoneDeniedAlert($microphoneDenied)
        .photoSavedBanner($photoSaved)
        .savedBanner($reminderNotice, systemImage: nil, identifier: "reminder.scheduled")
        .savedBanner($reportedNotice, identifier: "report.done")
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            if item.isVideo {
                // Copied out of the library first (`PickedMovie`), then compressed.
                stageVideo(owned: true) { try await item.loadTransferable(type: PickedMovie.self)?.url }
            } else {
                Task { await stagePhoto { try await item.loadTransferable(type: Data.self) } }
            }
        }
        #if os(macOS)
        // Upright list: keep following the conversation when its newest message was on screen
        // (the iPhone's flipped list does it by itself, its bottom is the scroll origin).
        .onChange(of: rows.first?.id) { old, new in
            guard let new, let old, newestOnScreen == old else { return }
            scrollRequest = ScrollRequest(rowId: new, anchor: .bottom)
        }
        #endif
        .onChange(of: newestOnScreen) { _, id in
            // While the list scrolls to the « non lus » bar, the newest message may leave and come back
            // several times: « ↓ » is set once the scroll is over (`decideLanding`).
            if landingInProgress { return }
            if id == nil {
                jump.newestLeftScreen(latestSeq: rows.lazy.compactMap(\.message.seq).first)
            } else {
                jump.newestCameOnScreen()
            }
        }
        // A larger page can hold the same rows (a short conversation): the size change alone decides.
        .onChange(of: rowsLimit) { decideLanding() }
        .onChange(of: rows) { old, new in
            // The message playing was deleted (here or elsewhere): its audio stops with it.
            if let playing = player.currentId,
               Voice.playbackLost(mediaId: playing, before: old.map(\.message), after: new.map(\.message)) {
                player.stop()
            }
            updateNewestOnScreen()
            decideLanding()
            fulfillJump()
            fulfillNotifiedMessage()
            closeMenuIfTargetGone()
        }
        return AnyView(view)
    }

    /// Opening, leaving, the search and the sound.
    private func withLifecycle(_ content: AnyView) -> AnyView {
        let view = content
        .environment(player)
        .environment(fileOpener)
        .environment(\.showOthersMessageStyles, showOthersStyles)
        .environment(\.pollActions, pollActions)
        .environment(\.bijouCardActions, BijouCardActions(open: { openedBijou = $0 }))
        .background(LeaveCapture(box: leave))
        .onAppear {
            live.openConversationId = conversationId
            player.configure(baseURL: live.serverURL, tokens: live.tokens)
            fileOpener.configure(baseURL: live.serverURL, tokens: live.tokens)
            updateReplySuggestion()
        }
        // Opened before the conversation reached the store (a notification tap): once a sync
        // asked for here has finished, an id the store still does not know is stale (left,
        // removed, another account): pop instead of keeping an empty screen. Offline, the next
        // successful sync decides (coalesced syncs all include this request).
        // Every observation is keyed on the id: a screen given another id never keeps showing the old one.
        .task(id: conversationId) {
            guard !conversationIsKnown() else { return }
            awaitingSync = true
            await live.syncNow()
        }
        .onChange(of: navigator?.notifiedMessage, initial: true) { takeNotifiedMessage() }
        .onChange(of: live.completedSyncs) { fulfillNotifiedMessage(giveUp: true) }
        // A new query opens the results again; a result chosen (a tap, ↑, ↓) brings its message on screen.
        .onChange(of: searchText) { _, text in
            search?.search(text)
            askAI?.update(text)
            showingSearchResults = true
        }
        .onChange(of: search?.selectionRequest) { goToSearchResult() }
        .onChange(of: search?.results.messages.map(\.id)) { readSearchElsewhere() }
        .onChange(of: live.completedSyncs) {
            guard awaitingSync else { return }
            awaitingSync = false
            if !conversationIsKnown() { close() }
        }
        .onDisappear {
            recorder.discard()
            player.stop()
            fileOpener.stop()
            if live.openConversationId == conversationId { live.openConversationId = nil }
            replySuggestions?.leave(conversationId: conversationId)   // its request under way stops (#217)
            askAI?.cancel()   // its question under way too: the server takes one at a time per person
            leftScreen()
        }
        // The Mac reuses the screen for another conversation: an unsent take, or file, stays behind.
        .onChange(of: conversationId) { left, _ in
            replySuggestions?.leave(conversationId: left)
            recorder.discard()
            player.stop()
            fileOpener.stop()
            setPendingFile(nil)
            closeSearch()
            stopHistoryLoad()
            takeNotifiedMessage()
        }
        // Recording takes the audio for itself: what plays stops, and bubbles wait.
        .onChange(of: recorder.phase) { _, phase in
            player.isBlocked = phase != .idle
            if phase != .idle { player.stop() }
        }
        .onChange(of: player.error) { _, message in
            guard let message else { return }
            error = message
            player.error = nil
        }
        #if os(iOS)
        // Backgrounded: the take is dropped (stopped, its file deleted), not recorded behind the person's back.
        .onChange(of: scenePhase) { _, phase in if phase == .background { recorder.discard() } }
        #endif
        return AnyView(view)
    }

    /// What the screen reads from the store.
    private func withObservations(_ content: AnyView) -> AnyView {
        let view = content
        .task(id: PageRequest(conversationId: conversationId, limit: limit)) {
            let me = live.me
            let id = conversationId
            let count = limit
            let observation = ValueObservation.tracking { db -> [MessageRow] in
                let page = try Queries.messagePage(db, conversationId: id, me: me, limit: count)
                // The people I blocked (#3): their group messages hidden, their reactions out.
                let isGroup = try ConversationRecord.fetchOne(db, key: id)?.isGroup ?? false
                return Blocking.masked(page, isGroup: isGroup, blocked: try Queries.blockedUserIds(db))
            }
            do {
                for try await value in observation.values(in: live.store.reader) {
                    rows = value
                    rowsLimit = count
                }
            } catch {}
        }
        .task(id: conversationId) {
            revealedIds = []
            let id = conversationId
            let observation = ValueObservation.tracking { db in try Queries.settings(db) }.removeDuplicates()
            var first = true
            do {
                for try await settings in observation.values(in: live.store.reader) {
                    blockedIds = Set(settings.blockedUserIds)
                    // My settings changed (#3): « Tu ne peux pas écrire… » goes until the next refusal.
                    if !first { live.writeRefusals.forget(id) }
                    first = false
                }
            } catch {}
        }
        .task(id: conversationId) {
            let id = conversationId
            let observation = ValueObservation.tracking { db in try Queries.quickReactions(db, conversationId: id) }
            do {
                for try await value in observation.values(in: live.store.reader) { quickReactionEmojis = value.emojis }
            } catch {}
        }
        .task(id: conversationId) {
            let id = conversationId
            let observation = ValueObservation.tracking { db in try Queries.settings(db).showsOthersStyles(in: id) }
                .removeDuplicates()
            do {
                for try await value in observation.values(in: live.store.reader) { showOthersStyles = value }
            } catch {}
        }
        .task(id: conversationId) {
            let me = live.me
            let id = conversationId
            let observation = ValueObservation.tracking { db in try Queries.conversationDetails(db, conversationId: id, me: me) }
            do {
                for try await value in observation.values(in: live.store.reader) {
                    guard let value else {
                        // Left or removed from the group. Before the conversation first reached the
                        // store (opened from a push before the sync), nil means "not yet".
                        if loadedDetails { close() }
                        continue
                    }
                    details = value
                    // The first value is read before anything is marked seen (marking needs a server
                    // round trip): it is the position the user left the conversation at.
                    if lastReadAtOpen == nil { freezePositionAtOpen(value) }
                    loadedDetails = true
                    gate.observed(unreadCount: value.unreadCount)
                    markNewestSeenIfOnScreen()
                }
            } catch {}
        }
        return AnyView(view)
    }

    // MARK: Rows

    /// Inverted list: the ScrollView is flipped vertically, so the newest message sits at the
    /// bottom and the view opens there, and each row's content is flipped back. The composer is a
    /// sibling in a VStack, not a safeAreaInset (a flipped ScrollView would put that inset at the top).
    ///
    /// Each child of a row (bubble, separators) is flipped back on its own, in reverse order. The
    /// long-press menu is not drawn in the list but over the whole screen (`MessageMenuOverlay`),
    /// from the bubble's frame on screen, so it is upright whatever the flips.
    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                let divider = UnreadDivider.placement(newestFirst: rows, lastReadSeq: lastReadAtOpen,
                                                     lastSeqAtOpen: lastSeqAtOpen)
                LazyVStack(spacing: 0) {
                    ForEach(ListFlip.inDisplayOrder(Array(zip(rows, positions))), id: \.0.id) { row, position in
                        rowView(row, position, divider: divider)
                            .id(row.id)
                            .onGeometryChange(for: Bool.self) {
                                RowVisibility.isShown($0.frame(in: .global), in: listFrame)
                            } action: { rowShown(row.id, $0) }
                            .onAppear { rowAppeared(row) }
                            .onDisappear { rowShown(row.id, false) }
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, Theme.Spacing.s)
            }
            // Positions SwiftUI writes are not kept. The bar is released when the user scrolls
            // (`ReleaseOnUserScroll`): SwiftUI also writes as row heights get measured, which must not
            // release it. Without scroll phases (iOS 17, macOS 14), any other row after the landing does.
            .scrollPosition(id: Binding(get: { heldRow }, set: { id in
                                if !ReleaseOnUserScroll.isAvailable, landingSettled, id != heldRow { heldRow = nil }
                            }),
                            anchor: Self.barAnchor)
            .modifier(ReleaseOnUserScroll { heldRow = nil })
            .flippedForList()
            .newestAtTheBottom()
            .conversationBackground()
            #if os(macOS)
            .modifier(StickToBottom {
                // Not while the « non lus » bar is held: following the bottom would undo the landing.
                guard heldRow == nil, !landingInProgress, let newest = rows.first?.id else { return }
                scrollRequest = ScrollRequest(rowId: newest, anchor: .bottom, animated: false)
            })
            #endif
            .dismissesKeyboardInteractively()
            .modifier(FlippedScrollFixes())
            .clipped()
            // Outside the flip: drawn upright at the visual bottom right.
            .overlay(alignment: .bottomTrailing) {
                if jump.isVisible {
                    JumpToLatestButton(newCount: jump.newMessageCount(in: rows)) { scrollToNewest() }
                        .padding(Theme.Spacing.m)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.default, value: jump.isVisible)
            .onChange(of: scrollRequest) { _, request in
                guard let request else { return }
                // In the flipped list the content's top is the visual bottom: `.top` shows the newest
                // message at the bottom edge; `.center` is the same either way.
                if request.animated {
                    withAnimation { proxy.scrollTo(request.rowId, anchor: request.anchor) }
                } else {
                    proxy.scrollTo(request.rowId, anchor: request.anchor)
                }
                scrollRequest = nil
            }
        }
    }

    /// One row of the flipped list. The row VStack is NOT flipped, so its first child is drawn lowest;
    /// each child is flipped back on its own.
    /// Visual order top to bottom: day, « non lus », message.
    /// On the Mac the list is upright (`ListFlip`): the children are written in visual order.
    @ViewBuilder private func rowView(_ row: MessageRow, _ position: BubblePosition,
                                      divider: UnreadDivider.Placement?) -> some View {
        // Erased: the bubble's type stays out of the screen's (see `body`). Inside the VStack, so a row is still one view.
        let message = AnyView(rowMessage(row, position))
        VStack(spacing: 0) {
            if ListFlip.isFlipped {
                message
                rowUnread(row, divider)
                rowDay(position)
            } else {
                rowDay(position)
                rowUnread(row, divider)
                message
            }
        }
    }

    @ViewBuilder private func rowMessage(_ row: MessageRow, _ position: BubblePosition) -> some View {
        if row.message.kind == "system" {
            // No menu on a system line.
            SystemMessageRow(text: row.message.body).flippedForList()
        } else if row.hiddenAsBlocked && !revealedIds.contains(row.id) {
            // Someone I blocked, in a group (#3): shown once tapped, still blocked.
            HiddenMessageRow { revealedIds.insert(row.id) }.flippedForList()
        } else {
            bubble(row, position)
        }
    }

    @ViewBuilder private func rowUnread(_ row: MessageRow, _ divider: UnreadDivider.Placement?) -> some View {
        if let divider, divider.rowId == row.id {
            UnreadSeparator(label: divider.label).flippedForList()
        }
    }

    @ViewBuilder private func rowDay(_ position: BubblePosition) -> some View {
        if let label = position.daySeparator {
            DaySeparator(label: label).flippedForList()
        }
    }

    /// The read position, last seq and unread count the screen opened with, frozen for the visit.
    private func freezePositionAtOpen(_ value: ConversationDetails) {
        lastReadAtOpen = value.me?.lastReadSeq
        lastSeqAtOpen = value.conversation.lastSeq
        unreadAtOpen = value.unreadCount
        markedUnreadAtOpen = value.me?.markedUnread ?? false
        if let lastRead = lastReadAtOpen, value.unreadCount > 0, value.unreadCount <= UnreadLanding.maxUnread {
            // Load far enough back for the bar (like a jump to a quoted message).
            limit = UnreadLanding.pageLimit(lastSeqAtOpen: value.conversation.lastSeq, lastReadSeq: lastRead,
                                            pageSize: Self.pageSize, current: limit)
        }
        decideLanding()
    }

    /// Once the read position, the unread count and a page reaching the bar are known: scroll up to
    /// the « non lus » bar (top of the screen), or stay on the newest message.
    private func decideLanding() {
        // Only on a page read with the current size: before the first read, or right after `limit`
        // grew, `rows` says nothing about the read position.
        guard landing == .wait, let rowsLimit, rowsLimit == limit else { return }
        // A notification's message waits for the read position (it may grow the page for the bar).
        if notifiedMessageId != nil {
            guard lastSeqAtOpen != nil else { return }
            if landOnNotifiedMessage() { return }
        }
        let divider = UnreadDivider.placement(newestFirst: rows, lastReadSeq: lastReadAtOpen, lastSeqAtOpen: lastSeqAtOpen)
        let oldestLoaded = rows.lazy.compactMap(\.message.seq).min()
        let covers = rows.count < rowsLimit || (oldestLoaded.map { $0 <= (lastReadAtOpen ?? 0) + 1 } ?? true)
        let decision = UnreadLanding.decide(divider: divider, lastReadSeq: lastReadAtOpen, unreadAtOpen: unreadAtOpen,
                                            pageCoversReadPosition: covers)
        switch decision {
        case .wait:
            return
        case .stayAtNewest:
            landing = decision
            markNewestSeenIfOnScreen()
        case .land(let rowId):
            landing = decision
            settle(on: rowId, anchor: Self.barAnchor, holds: true)
        }
    }

    /// Opened from a notification: lands on its message, loading older pages first if needed. False
    /// (open as usual) when the store does not have it yet; the sync after the tap may still bring it.
    /// A result of the list's message search (its seq known, #31) is on the server: the history is loaded up to it
    /// while the screen opens as usual, then it is jumped to.
    private func landOnNotifiedMessage() -> Bool {
        guard let target = notifiedMessageId else { return false }
        if let row = rows.first(where: { $0.message.id == target }) {
            notifiedMessageId = nil
            notifiedSeq = nil
            landing = .land(rowId: row.id)
            settle(on: row.id, anchor: .center, holds: false)
            flash(row.id)
            return true
        }
        if let needed = pageLimit(reaching: target) {
            guard needed > limit else { return false }
            limit = needed   // the larger page decides (`rowsLimit`)
            return true
        }
        if let seq = notifiedSeq {
            notifiedMessageId = nil
            notifiedSeq = nil
            loadHistory(reaching: target, seq: seq)
        }
        return false
    }

    /// The scroll of the landing. After the list's first layout (a position set with the first rows is
    /// lost). `holds`: from then on SwiftUI keeps the row in place while the banners and the summary pill
    /// resize the list. A scroll to a row not built yet may stop short (estimated heights): pushed again
    /// until the row is on screen, for 2 s at most.
    private func settle(on rowId: String, anchor: UnitPoint, holds: Bool) {
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            if holds { heldRow = rowId }
            for attempt in 0..<13 {
                try? await Task.sleep(for: .milliseconds(150))
                // Not held: scrolled at least once (the row may be on screen without being centred).
                if shownRows.ids.contains(rowId), holds || attempt > 0 { break }
                scrollRequest = ScrollRequest(rowId: rowId, anchor: anchor, animated: false)
            }
            landingSettled = true
            // « ↓ » from where the list ended up: below the bar, it counts from my read position.
            jump.newestCameOnScreen()
            if newestOnScreen == nil { jump.newestLeftScreen(latestSeq: lastReadAtOpen) }
            // A short conversation keeps its newest message on screen: mark it seen as usual.
            markNewestSeenIfOnScreen()
        }
    }

    /// Near the top, a little below the edge (row heights are estimated: the very edge could clip it).
    /// In the flipped list (iPhone) the content's bottom is the visual top; the Mac's list is upright.
    private static let barAnchor = UnitPoint(x: 0.5, y: ListFlip.isFlipped ? 0.92 : 0.08)

    /// The list is scrolling to the « non lus » bar at open.
    private var landingInProgress: Bool {
        if case .land = landing { return !landingSettled }
        return false
    }

    private func scrollToNewest() {
        guard let id = rows.first?.id else { return }
        heldRow = nil
        scrollRequest = ScrollRequest(rowId: id, anchor: ListFlip.newestAnchor)
    }

    private func bubble(_ row: MessageRow, _ position: BubblePosition) -> some View {
        let actions = menuActions(for: row)
        // A photo someone else sent, not saved yet: the left swipe saves it (spec 2026-10-20), « Qui a lu » stays
        // in the menu.
        let savesOnSwipe = row.acceptsReplies && row.saveOffer.swipeLeft == .save
        let savePhoto: (() -> Void)? = savesOnSwipe ? { save(photoOf: row) } : nil
        return MessageBubble(
            row: row, position: position, isGroup: details?.isGroup == true,
            isKing: details?.conversation.kingUserId == row.message.authorId,
            uploadFraction: row.message.clientId.flatMap { live.uploads.fractions[$0] },
            playsAnimation: animatedSlots.playing.contains(row.id),
            onRetry: { if let clientId = row.message.clientId { live.retry(clientId: clientId) } },
            onReply: row.acceptsReplies ? { reply(to: row) } : nil,
            onOpenImage: { viewerPhoto = ViewedPhoto(id: $0, date: row.message.createdAt, image: row.message.image, isMessagePhoto: true) },
            onOpenVideo: { openVideo($0) },
            onOpenAvatar: { viewerPhoto = ViewedPhoto(id: $0, date: nil) },
            onShowReactions: { reactionsTarget = ReactionsTarget(id: row.message.id) },
            onToggleReaction: { emoji, removes in toggle(emoji, on: row, isMine: removes, haptic: false) },
            me: live.me,
            onTapReply: row.reply.map { reply in { jump(to: reply.messageId) } },
            isHighlighted: highlightedId == row.id,
            mentionNames: memberNames,
            onLongPress: actions.isEmpty || !Self.longPressMenu ? nil : { frame in openMenu(row, position, frame: frame) },
            onDoubleTap: Self.doubleTapReacts && reactionsOffered ? QuickReactions.bubbleReaction(on: row, quick: quickReactionEmojis).map { tap in { toggleBubbleReaction(tap, on: row) } } : nil,
            isMenuTarget: menuTarget?.id == row.id,
            menuAccessibilityActions: accessibilityActions(for: row, menu: actions),
            isTranslating: live.translations.isTranslating(row.message.id))
        .onAppear { showAnimated(row) }
        .onChange(of: row.message.seq) { showAnimated(row) }
        .onChange(of: row.message.isDeleted) { showAnimated(row) }
        .onChange(of: row.message.image?.animated) { showAnimated(row) }
        .onDisappear { animatedSlots.hide(row.id) }
        // Before the flip: the reply arrow and the eye (or the download arrow) are flipped back upright with the bubble.
        .bubbleSwipe(onReply: row.acceptsReplies ? { reply(to: row) } : nil,
                     onShowReaders: row.acceptsReplies && details?.isSelf != true ? { showReaders(of: row) } : nil,
                     onSavePhoto: savePhoto)
        #if os(macOS)
        .contextMenu { macMenu(for: row, actions: actions) }
        #endif
        .flippedForList()
    }

    /// An animated, not deleted image enters the race for the 3 places when it shows (#13).
    private func showAnimated(_ row: MessageRow) {
        guard row.message.image?.animated == true, !row.message.isDeleted else {
            animatedSlots.hide(row.id)
            return
        }
        animatedSlots.show(row.id, order: AnimatedSlots.order(seq: row.message.seq, localOrder: row.message.localOrder))
    }

    // MARK: Message menu

    /// The iPhone's long press opens the full screen menu; the Mac uses a right click (`macMenu`).
    /// The double tap reaction (#131) is the iPhone's: on the Mac the bubble text is selectable
    /// (#197/#199), so a double click selects a word there, and the right click menu has the quick reactions.
    #if os(iOS)
    private static let longPressMenu = true
    private static let doubleTapReacts = true
    private static let detailsCoverTheConversation = true
    #else
    private static let longPressMenu = false
    /// No double-click reaction on the Mac: a double click selects a word of the bubble (#197/#199).
    private static let doubleTapReacts = false
    private static let detailsCoverTheConversation = false

    /// Right click on a message: the quick reactions in a row, « Autre réaction… », then the same
    /// actions as the iPhone's menu.
    @ViewBuilder private func macMenu(for row: MessageRow, actions: [MessageMenuAction]) -> some View {
        if row.acceptsReplies {
            // Not in a direct conversation with someone I blocked (#3): the bar in place of the composer says it.
            if reactionsOffered {
                ControlGroup {
                    ForEach(quickReactions(for: row)) { reaction in
                        Button { toggle(reaction.emoji, on: row, isMine: reaction.isMine) } label: {
                            Self.emojiImage(reaction.emoji)
                        }
                        .accessibilityLabel(reaction.isMine ? "Retirer \(reaction.emoji)" : reaction.emoji)
                    }
                }
                .controlGroupStyle(.palette)
                Button("Autre réaction…", systemImage: "face.smiling") { emojiPickerRow = row }
            }
            if !row.reactions.isEmpty {
                // Also a long click on a capsule (a click reacts like it).
                Button("Voir qui a réagi", systemImage: "person.2") { reactionsTarget = ReactionsTarget(id: row.message.id) }
            }
            Divider()
        }
        ForEach(actions) { action in
            Button(role: action.isDestructive ? .destructive : nil, action: action.perform) {
                Label(action.title, systemImage: action.systemImage)
            }
        }
    }

    /// A menu palette draws images only (text labels vanish): the emoji rendered as one, in colour.
    @MainActor private static func emojiImage(_ emoji: String) -> Image {
        let renderer = ImageRenderer(content: Text(emoji).font(.system(size: 18)))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        guard let image = renderer.nsImage else { return Image(systemName: "face.smiling") }
        image.isTemplate = false
        return Image(nsImage: image).renderingMode(.original)
    }
    #endif

    /// The card of the long-press menu: only the actions valid for this message.
    private func menuActions(for row: MessageRow) -> [MessageMenuAction] {
        let message = row.message
        if message.status == .failed, let clientId = message.clientId {
            return [
                MessageMenuAction(kind: .retry, title: "Réessayer", systemImage: "arrow.clockwise") {
                    live.retry(clientId: clientId)
                },
                MessageMenuAction(kind: .delete, title: "Supprimer", systemImage: "trash", isDestructive: true) {
                    live.discard(clientId: clientId)
                },
            ]
        }
        guard row.acceptsReplies else { return [] }
        var actions = [MessageMenuAction(kind: .reply, title: "Répondre", systemImage: "arrowshape.turn.up.left") {
            reply(to: row)
        }]
        if !message.body.isEmpty, message.kind != "poll" || message.poll == nil,
           message.kind != "bijou" || message.bijou == nil {
            actions.append(MessageMenuAction(kind: .copy, title: MessageMenuAction.copyTitle, systemImage: "doc.on.doc") {
                Pasteboard.copy(message.body)
            })
        }
        // « Traduire » for me alone (2026-11-07), my own messages too; translated, « Masquer la traduction ».
        if row.privateTranslation != nil {
            actions.append(MessageMenuAction(kind: .hideTranslation, title: PrivateTranslations.hideTitle,
                                             systemImage: PrivateTranslations.systemImage) {
                live.hideTranslation(messageId: message.id)
            })
        } else if PrivateTranslations.canTranslate(row), !live.translations.isTranslating(message.id) {
            actions.append(MessageMenuAction(kind: .translate, title: PrivateTranslations.translateTitle,
                                             systemImage: PrivateTranslations.systemImage) {
                translate(row, into: nil)
            })
            actions.append(MessageMenuAction(kind: .translateTo, title: PrivateTranslations.translateToTitle,
                                             systemImage: PrivateTranslations.systemImage) {
                translateTarget = TranslateTarget(id: message.id)
            })
        }
        // Not in « Toi »: nobody else to read it.
        if details?.isSelf != true {
            actions.append(MessageMenuAction(kind: .readers, title: "Qui a lu", systemImage: "eye") {
                showReaders(of: row)
            })
        }
        // Not on a photo already saved on this device (spec 2026-10-20): the viewer keeps its button.
        if row.saveOffer.menu, let mediaId = SavedPhoto.mediaId(of: message) {
            actions.append(MessageMenuAction(kind: .save, title: PhotoSaver.actionTitle, systemImage: PhotoSaver.systemImage) {
                save(photo: mediaId, date: message.createdAt, mime: message.image?.mime)
            })
        }
        if message.kind == "poll", let poll = message.poll, poll.closedAt == nil,
           row.isMine || (details?.isGroup == true && details?.amAdmin == true) {
            actions.append(MessageMenuAction(kind: .closePoll, title: "Terminer le sondage", systemImage: "checkmark.seal") {
                run(reportingTo: $error) { try await live.closePoll(messageId: message.id) }
            })
        }
        // #3: report any message of someone else; block (or unblock) its author when a person.
        if Blocking.canReport(row) {
            actions.append(MessageMenuAction(kind: .report, title: Blocking.reportTitle, systemImage: "flag") {
                openReport(row)
            })
        }
        if !row.isMine, let author = row.author, Blocking.canBlock(author, me: live.me) {
            // The account's name, not the group nickname (#3).
            let name = author.displayName
            if blockedIds.contains(author.id) {
                actions.append(MessageMenuAction(kind: .block, title: Blocking.unblockTitle(name), systemImage: "hand.raised.slash") {
                    setBlocked(false, userId: author.id)
                })
            } else {
                actions.append(MessageMenuAction(kind: .block, title: Blocking.blockTitle(name), systemImage: "hand.raised",
                                                 isDestructive: true) {
                    blockRequest = BlockRequest(userId: author.id, name: name)
                })
            }
        }
        if row.isMine {
            // Not while a voice take exists: the recording bar and the edit bar share the composer.
            if ["text", "image", "file", "video"].contains(message.kind), recorder.phase == .idle {
                actions.append(MessageMenuAction(kind: .edit, title: "Modifier", systemImage: "pencil") {
                    editing = row
                    replyTo = nil
                    draft = message.body
                })
            }
            actions.append(MessageMenuAction(kind: .delete, title: "Supprimer", systemImage: "trash", isDestructive: true) {
                run(reportingTo: $error) { try await live.delete(messageId: message.id) }
            })
        }
        return actions
    }

    /// « Signaler » on a message: « Bloquer aussi <nom> » for a person I have not blocked yet.
    private func openReport(_ row: MessageRow) {
        let authorId = row.message.authorId
        reportTarget = ReportTarget(messageId: row.message.id, authorId: authorId,
                                    authorName: row.author?.displayName ?? memberName(authorId),
                                    offersBlock: Blocking.canBlock(row.author, me: live.me) && !blockedIds.contains(authorId))
    }

    private func setBlocked(_ blocked: Bool, userId: String) {
        run(reportingTo: $error) { try await live.setBlocked(blocked, userId: userId) }
    }

    /// What takes the composer's place (#3): nothing, my block of the other person, or the server's refusal.
    private var composerState: Blocking.ComposerState {
        guard let details else { return .open }
        return Blocking.composerState(isGroup: details.isGroup, other: details.isSelf ? nil : details.directPerson,
                                      blocked: blockedIds, refused: live.writeRefusals.contains(conversationId))
    }

    /// The quick reactions (the menu's bar, the double tap): not while I block the other person of this direct
    /// conversation (#3).
    private var reactionsOffered: Bool { Blocking.offersReactions(composerState) }

    /// A write here (edit, reaction, poll vote) refused with 403 `blocked` (#3): the notice above the composer says
    /// it (or the bar of my own block), never an alert. Other errors show as usual.
    private func runWrite(_ action: @escaping @MainActor () async throws -> Void) {
        let conversation = conversationId
        run(reportingTo: $error) {
            do {
                try await action()
            } catch let failure as APIError where failure.code == "blocked" {
                live.writeRefusals.refused(conversation)
            }
        }
    }

    /// A member's name in this conversation (`Le Baron @Rob`, #261), people who left by their real name
    /// (`fallback` when unknown).
    private func memberName(_ userId: String, fallback: String = "Quelqu'un") -> String {
        if let member = details?.members.first(where: { $0.id == userId }) { return member.name.text }
        return (try? live.store.reader.read { db in try Queries.user(db, id: userId) })??.displayName ?? fallback
    }

    /// Read from the live rows: a vote or an answer arriving shows in the open sheet.
    @ViewBuilder private func pollSheetContent(_ request: PollSheetRequest) -> some View {
        let poll = rows.first { $0.message.id == request.messageId && !$0.message.isDeleted }?.message.poll
        switch request.kind {
        case .votes:
            PollVotesSheet(poll: poll, actions: pollActions).macSheet(width: 360, height: 420)
        case .add:
            PollAddOptionSheet(poll: poll) { try await live.addPollOption(messageId: request.messageId, text: $0) }
                .macSheet(width: 360, height: 200)
        }
    }

    /// Votes and added answers of the poll cards; a vote's error shows like the other actions'.
    private var pollActions: PollActions {
        PollActions(
            me: live.me,
            vote: { messageId, optionIds in
                do {
                    #if DEBUG
                    if UITestHooks.usesFixtures {
                        try await UITestHooks.votePollLocally(store: live.store, me: live.me, messageId: messageId, optionIds: optionIds)
                        return true
                    }
                    #endif
                    try await live.votePoll(messageId: messageId, optionIds: optionIds)
                    return true
                } catch let failure as APIError where failure.code == "blocked" {
                    // A direct conversation where one of us blocked the other (#3): the composer's notice says it.
                    live.writeRefusals.refused(conversationId)
                    return false
                } catch let failure {
                    error = UserFacingError.message(for: failure)
                    return false
                }
            },
            addOption: { pollSheet = PollSheetRequest(kind: .add, messageId: $0) },
            showVotes: { pollSheet = PollSheetRequest(kind: .votes, messageId: $0) },
            // A voter who left the group keeps their vote: they come from the users table.
            user: { userId in
                details?.members.first { $0.id == userId }?.user
                    ?? (try? live.store.reader.read { db in try Queries.user(db, id: userId) }) ?? nil
            },
            name: { userId in memberName(userId, fallback: "Compte supprimé") })
    }

    /// « Enregistrer la photo » (menu, left swipe): « Photo enregistrée », then « Déjà enregistrée » on the bubble.
    private func save(photo mediaId: String, date: Date, mime: String?) {
        guard let baseURL = mediaBaseURL else { return }
        let fileName = SavedPhoto.fileName(for: date, mime: mime)
        run(reportingTo: $error) {
            let outcome = try await PhotoSaver.save(mediaId: mediaId, fileName: fileName, mime: mime, baseURL: baseURL)
            if outcome != .cancelled { live.markSaved(mediaId: mediaId) }
            if outcome == .savedToPhotos { photoSaved = true }
        }
    }

    /// The left swipe on a photo someone else sent, not saved yet.
    private func save(photoOf row: MessageRow) {
        guard let mediaId = SavedPhoto.mediaId(of: row.message) else { return }
        save(photo: mediaId, date: row.message.createdAt, mime: row.message.image?.mime)
    }

    /// VoiceOver path to the menu without the overlay: « Réagir » opens the emoji sheet; « Répondre »
    /// and « Réessayer » are already actions of the bubble.
    private func accessibilityActions(for row: MessageRow, menu: [MessageMenuAction]) -> [MessageMenuAction] {
        var actions: [MessageMenuAction] = []
        if row.acceptsReplies && reactionsOffered {
            actions.append(MessageMenuAction(kind: .react, title: "Réagir", systemImage: "face.smiling") {
                emojiPickerRow = row
            })
        }
        return actions + menu.filter { $0.kind != .reply && $0.kind != .retry }
    }

    private func quickReactions(for row: MessageRow) -> [QuickReaction] {
        quickReactionEmojis.map { emoji in
            QuickReaction(emoji: emoji, isMine: row.reactions.first { $0.emoji == emoji }?.includesMe == true)
        }
    }

    /// With the keyboard up, it is dismissed first and the frames are read once the list has settled.
    private func openMenu(_ row: MessageRow, _ position: BubblePosition, frame: @escaping () -> CGRect) {
        guard menuTarget == nil, !openingMenu else { return }
        Haptics.menu()
        let hadKeyboard = Keyboard.dismiss()
        openingMenu = true
        Task { @MainActor in
            if hadKeyboard { try? await Task.sleep(for: .milliseconds(450)) }
            openingMenu = false
            let bubbleFrame = frame()
            guard bubbleFrame != .zero, listFrame != .zero, menuTarget == nil else { return }
            withoutAnimation {
                menuTarget = MessageMenuTarget(row: row, position: position, frame: bubbleFrame, content: listFrame)
            }
        }
    }

    /// The message lost its menu while it was open (deleted elsewhere, gone from the page): close it.
    private func closeMenuIfTargetGone() {
        guard let target = menuTarget else { return }
        let row = rows.first { $0.id == target.id }
        if row.map({ menuActions(for: $0).isEmpty }) ?? true { closeMenu(then: nil) }
    }

    private func closeMenu(then action: (() -> Void)?) {
        afterMenu = action
        withoutAnimation { menuTarget = nil }
    }

    private func runAfterMenu() {
        let action = afterMenu
        afterMenu = nil
        action?()
    }

    private func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    /// « Traduire » (`language` nil: the device's language) or a language of « Traduire en… »: the translation shows in
    /// the bubble, for me alone; « 🌐 Traduction… » under it meanwhile; a failure in the alert, the bubble unchanged.
    private func translate(_ row: MessageRow, into language: String?) {
        let messageId = row.message.id
        Task { @MainActor in
            do {
                try await live.translate(messageId: messageId, into: language)
            } catch let failure {
                error = PrivateTranslations.errorMessage(for: failure, languages: live.translations.languages)
            }
        }
    }

    /// « Qui a lu » (menu, swipe left): who of the message's audience read it (spec 2026-10-14-read-by-design.md).
    private func showReaders(of row: MessageRow) {
        readersTarget = ReadersTarget(id: row.message.id)
    }

    /// « Répondre » (menu, swipe, VoiceOver): the reply bar shows and the composer takes the focus.
    private func reply(to row: MessageRow) {
        replyTo = row
        editing = nil
        composerFocusRequest += 1
    }

    private func rowShown(_ id: String, _ shown: Bool) {
        if shown { shownRows.ids.insert(id) } else { shownRows.ids.remove(id) }
        updateNewestOnScreen()
    }

    /// From the rows on screen, after a scroll or a new page (a new message becomes the newest row).
    private func updateNewestOnScreen() {
        let id = rows.first.map(\.id).flatMap { shownRows.ids.contains($0) ? $0 : nil }
        guard id != newestOnScreen else { return }
        newestOnScreen = id
        markNewestSeenIfOnScreen()
    }

    private func rowAppeared(_ row: MessageRow) {
        if row.id == rows.last?.id, rows.count >= limit {
            limit += Self.pageSize                                    // oldest on screen: next 50 from GRDB
        }
    }

    /// `PUT /read` with the highest acknowledged seq, if the newest message is on screen and the
    /// summary gate allows it.
    private func markNewestSeenIfOnScreen() {
        guard landing != .wait else { return }
        guard !landingInProgress else { return }
        guard let newest = rows.first, newest.id == newestOnScreen,
              let seq = rows.lazy.compactMap(\.message.seq).first else { return }
        gate.newestShown(seq: seq)
        // The message observation can deliver a synced backlog before the details observation
        // does: give the gate the store's current count first (one small read, only when the
        // newest message comes on screen), so a backlog of 10 or more starts a hold instead of
        // being marked read.
        let id = conversationId
        let me = live.me
        if let unread = try? live.store.reader.read({ db in try Queries.unreadCount(db, conversationId: id, me: me) }) {
            gate.observed(unreadCount: unread)
        }
        guard gate.allowsMarkingSeen else { return }
        live.markSeen(conversationId: conversationId, seq: seq, unmark: markedUnreadAtOpen)
        markedUnreadAtOpen = false
    }

    /// Read straight from the store: the details observation may deliver after the sync returns.
    private func conversationIsKnown() -> Bool {
        let id = conversationId
        let me = live.me
        return ((try? live.store.reader.read { db in try Queries.conversationDetails(db, conversationId: id, me: me) }) ?? nil) != nil
    }

    private func release(_ event: SummaryGate.Event) {
        gate.handle(event)
        markNewestSeenIfOnScreen()
    }

    /// Going back is a user release (F3): the newest message shown during the visit is marked
    /// seen, whatever the order in which the rows going away cleared `newestOnScreen`.
    /// The details screen, the summary sheet, the photo and video viewers, the message menu and the reactions sheet only
    /// cover this screen.
    private func leftScreen() {
        // The iPhone's details are pushed over the conversation (not left); the Mac's are a side panel.
        guard !(showingDetails && Self.detailsCoverTheConversation), summaryCount == nil, viewerPhoto == nil,
              viewerVideo == nil, menuTarget == nil, reactionsTarget == nil else { return }
        gate.handle(.screenLeft)
        if let seq = gate.seqToMarkOnLeave { live.markSeen(conversationId: conversationId, seq: seq) }
    }

    // MARK: Bottom bar

    private var headerText: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                // A Bijou's discussion: the calendar of the conversation list, before its name.
                if details?.bijouId != nil {
                    Image(systemName: "calendar").font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Text(details?.title ?? "").font(.headline).foregroundStyle(Color.primary).lineLimit(1)
            }
            if let subtitle = headerSubtitle {
                Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            // Two accounts or more: the server's badge and short name under the title (multi-server spec).
            if let badge = serverBadge {
                ServerNameLabel(badge: badge, font: .caption2)
                    .accessibilityIdentifier("conversation.header.server")
            }
        }
    }

    private var serverBadge: ServerBadge? {
        guard let accounts, accounts.hasSeveralAccounts, let accountId else { return nil }
        return accounts.badges[accountId]
    }

    /// nil (its own width) while it fits between the back button and the screen's edge, mirrored on
    /// both sides to stay centred; that room otherwise, less the avatar.
    private var headerTextWidth: CGFloat? {
        guard listFrame.width > 0 else { return nil }
        let room = max(listFrame.width - 2 * 64 - Theme.Size.headerAvatar - Theme.Spacing.s, 80)
        return headerTextNaturalWidth > room ? room : nil
    }

    private var headerSubtitle: String? {
        guard let details else { return nil }
        if details.isGroup {
            return details.members.map(\.displayName).sorted().joined(separator: ", ")
        }
        // « Toi »: nobody else to be online.
        if details.isSelf { return nil }
        let other = details.members.first { $0.member.userId != live.me }?.member.userId
        return other.map { live.realtime.online.contains($0) } == true ? "en ligne" : nil
    }

    private var typingText: String? {
        // « Toi »: nobody else to be typing (my other devices included).
        if details?.isSelf == true { return nil }
        let ids = live.realtime.typingUsers(in: conversationId)
        let typers = ids.compactMap { id in details?.members.first { $0.member.userId == id } }
        let isBot = { (row: MemberRow) in row.user?.isBot == true }
        return MessageText.typingLine(names: typers.filter { !isBot($0) }.map(\.name.text),
                                      botNames: typers.filter(isBot).map(\.displayName))
    }

    private var headerAvatar: some View {
        AvatarView(kind: details?.isGroup == true ? .group : .person(name: details?.title ?? ""),
                   mediaId: details?.avatarMediaId, emoji: details?.avatarEmoji, size: Theme.Size.headerAvatar)
    }

    /// The header avatar's photo, opened full screen: the group's or the other person's (not the bot's), mine in
    /// « Toi ».
    private var headerPhoto: String? {
        guard let details else { return nil }
        return AvatarViewer.conversationMediaId(
            isGroup: details.isGroup, groupPhoto: details.avatarMediaId, other: details.directPerson)
    }

    /// Every member's name, me included: mentions of me are highlighted too. Their nicknames after (#261): a
    /// display name wins a tie.
    private var memberNames: [String] { Mentions.names(of: details?.members ?? []).map(\.text) }
    /// My own bubble style, for the composer's « Aperçu » (same rule as `MessageBubble`).
    private var myStyle: MessageStyle? {
        details?.members.first { $0.member.userId == live.me }?.user.flatMap(MessageStyle.init(user:))
    }

    /// The « @ » list: other members (the AI personas included) matching what follows the last « @ »;
    /// with nothing typed yet, people first and the AI personas folded under one « IA (n) » row.
    private var mentionSuggestions: [MentionComposer.Row] {
        guard details?.isGroup == true, editing == nil, commandAnchor == nil,
              let query = MentionComposer.query(in: draft) else { return [] }
        let others = Blocking.mentionable((details?.members ?? []).filter { $0.member.userId != live.me }, blocked: blockedIds)
        let menu = MentionComposer.menu(for: query, names: others.map(\.displayName), botNames: botNames,
                                        nicknames: mentionNicknames)
        return MentionComposer.rows(menu, unfolded: aiUnfolded)
    }

    /// Real name → nickname of the members who have one (#261): the « @ » list finds and shows them by it.
    private var mentionNicknames: [String: String] {
        Dictionary((details?.members ?? []).compactMap { row in
            row.member.nickname.map { (row.displayName, $0) }
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Where the « @ » being typed starts, nil when none.
    private var mentionAnchor: Int? {
        SuggestionMenuState.anchor(text: draft, query: MentionComposer.query(in: draft))
    }

    /// A key from the composer for the open « @ » list; false when the list is not shown.
    private func mentionMenuKey(_ key: SuggestionMenuKey) -> Bool {
        let rows = mentionSuggestions
        guard let anchor = mentionAnchor, mentionMenu.isOpen(anchor: anchor, count: rows.count) else { return false }
        if let index = mentionMenu.handle(key, ids: rows.map(\.id), anchor: anchor) {
            pickMention(rows[index])
        }
        return true
    }

    /// A name is completed; the « IA (n) » row folds or unfolds the personas and stays selected.
    private func pickMention(_ row: MentionComposer.Row) {
        switch row {
        case let .name(name, _):
            draft = MentionComposer.complete(draft, with: name)
        case .fold:
            aiUnfolded.toggle()
            let ids = mentionSuggestions.map(\.id)
            mentionMenu.select(ids.firstIndex(of: row.id) ?? 0, in: ids)
        }
    }

    /// The « : » list (#160): emojis matching what follows the « : » being typed, everywhere (private
    /// conversations, groups, editing). The iPhone shows 3 rows, so the keyboard leaves the conversation in sight; the Mac 8.
    private var emojiSuggestions: [EmojiSuggestion] {
        guard commandAnchor == nil, let query = EmojiComposer.query(in: draft) else { return [] }
        let found = EmojiComposer.suggestions(for: query, usage: EmojiUsage().counts)
        #if os(iOS)
        return Array(found.prefix(3))
        #else
        return found
        #endif
    }

    /// Where the « : » being typed starts, nil when none.
    private var emojiAnchor: Int? {
        SuggestionMenuState.anchor(text: draft, query: EmojiComposer.query(in: draft))
    }

    /// The « : » list shows unless the « @ » list does (it wins if both could).
    private func emojiMenuOpen(_ emojis: [EmojiSuggestion], mentions: [MentionComposer.Row]) -> Bool {
        !mentionMenu.isOpen(anchor: mentionAnchor, count: mentions.count)
            && emojiMenu.isOpen(anchor: emojiAnchor, count: emojis.count)
    }

    /// A key from the composer for the open « : » list; false when the list is not shown.
    private func emojiMenuKey(_ key: SuggestionMenuKey) -> Bool {
        let emojis = emojiSuggestions
        guard let anchor = emojiAnchor, emojiMenuOpen(emojis, mentions: mentionSuggestions) else { return false }
        if let index = emojiMenu.handle(key, ids: emojis.map(\.emoji), anchor: anchor) {
            pickEmoji(emojis[index])
        }
        return true
    }

    /// Completes the « : » being typed with the emoji, and counts the choice on this device.
    private func pickEmoji(_ suggestion: EmojiSuggestion) {
        draft = EmojiComposer.complete(draft, with: suggestion.emoji)
        EmojiUsage().record(suggestion.emoji)
    }

    /// The « / » list (#267, #319): the commands whose name starts with what follows the « / » of the word being
    /// typed (the reminders at the start of the text only). Never while editing: an edit runs no command.
    private var commandSuggestions: [SlashCommand] {
        guard editing == nil else { return [] }
        return SlashCommands.menu(draft, commands: live.slash.shown)
    }

    /// Where the « / » being typed starts (the text's start or after a blank, #319), nil when none. The « @ »
    /// and « : » lists stay closed meanwhile.
    private var commandAnchor: Int? {
        guard editing == nil else { return nil }
        return SuggestionMenuState.anchor(text: draft, query: SlashCommands.query(in: draft)?.query)
    }

    /// A key from the composer for the open « / » list; false when the list is not shown.
    private func commandMenuKey(_ key: SuggestionMenuKey) -> Bool {
        let commands = commandSuggestions
        guard let anchor = commandAnchor, commandMenu.isOpen(anchor: anchor, count: commands.count) else { return false }
        if let index = commandMenu.handle(key, ids: commands.map(\.name), anchor: anchor) {
            pickCommand(commands[index])
        }
        return true
    }

    /// « /name » and a space in place of the word being typed: the menu closes, the argument follows.
    private func pickCommand(_ command: SlashCommand) {
        draft = SlashCommands.complete(draft, with: command)
    }

    /// The AI personas of this group, shown with ✨ in the « @ » list.
    private var botNames: [String] {
        (details?.members ?? []).filter { $0.user?.isBot == true }.map(\.displayName)
    }

    /// « Modifier le message », or « Réponse à Le Baron @Rob » (#261).
    private func contextBarTitle(_ context: MessageRow) -> String {
        if editing != nil { return "Modifier le message" }
        return "Réponse à " + (context.isMine ? "toi" : context.authorName.text)
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            // Searching (#31): no composer; once a result is shown, the bar that moves between the results.
            if let search {
                if !showingSearchResults, let position = search.positionText {
                    MessageSearchNavigationBar(position: position, canGoOlder: search.canGoOlder && !loadingHistory,
                                               canGoNewer: search.canGoNewer && !loadingHistory,
                                               onOlder: { search.older() }, onNewer: { search.newer() },
                                               onResults: { showingSearchResults = true })
                }
            } else {
                switch composerState {
                case .blockedByMe(let userId, let name):
                    BlockedComposerBar(name: name) { setBlocked(false, userId: userId) }
                case .cannotWrite:
                    CannotWriteNotice()
                    AnyView(composerArea)
                case .open:
                    AnyView(composerArea)
                }
            }
        }
        .composerBarBackground()
        // A closed « @ » opens again once it is gone and another one is typed.
        .onChange(of: mentionAnchor) { _, anchor in mentionMenu.textChanged(anchor: anchor) }
        .onChange(of: MentionComposer.query(in: draft)) { _, query in if query != "" { aiUnfolded = false } }
        .onChange(of: emojiAnchor) { _, anchor in emojiMenu.textChanged(anchor: anchor) }
        .onChange(of: commandAnchor) { _, anchor in commandMenu.textChanged(anchor: anchor) }
        #if DEBUG
        .onAppear {
            if let text = UITestHooks.draftFixture {
                UITestHooks.draftFixture = nil
                draft = text
            }
        }
        #endif
        // A command the server refused as incomplete (#267): its text back in the field, and why.
        .onChange(of: live.slash.rejected, initial: true) { takeRejectedCommand() }
        .onChange(of: rows, initial: true) { updateReplySuggestion() }
        .onChange(of: draft.isEmpty) { updateReplySuggestion() }
        .onChange(of: replyTo?.id) { updateReplySuggestion() }
        .onChange(of: editing?.id) { updateReplySuggestion() }
        .onChange(of: details?.title) { updateReplySuggestion() }
        .onChange(of: replySuggestionsEnabled) { updateReplySuggestion() }
        .onChange(of: pendingPhoto == nil) { updateReplySuggestion() }
        .onChange(of: pendingFile == nil) { updateReplySuggestion() }
        .onChange(of: pendingVideo == nil) { updateReplySuggestion() }
        .modifier(FileAttachmentSupport(showingPicker: $showingFilePicker, mode: filePickerMode, opener: fileOpener,
                                        onPickFile: stageFile, onPickImages: pickMedia, onError: { error = $0 }))
    }

    /// The typing line, the summary pill, the bars above the field (reply or edit, Bijou suggestion, the « / », « @ »
    /// and « : » lists) and the composer.
    @ViewBuilder private var composerArea: some View {
        if let typingText { TypingIndicator(text: typingText) }
        if let unread = gate.pillUnreadCount {
            HStack(spacing: Theme.Spacing.xs) {
                PillButton(title: "Résumer ce que j'ai raté", systemImage: "sparkles") { summaryCount = unread }
                    .accessibilityIdentifier("conversation.summary")
                    .accessibilityHint("\(unread) messages non lus")
                Button { release(.pillDismissed) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Theme.Palette.onBrand, Theme.Palette.primary)
                        .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Masquer le résumé")
                .accessibilityIdentifier("conversation.summary.dismiss")
            }
            .padding(.vertical, Theme.Spacing.xs)
        }
        if let context = replyTo ?? editing {
            ComposerContextBar(
                title: contextBarTitle(context),
                text: Queries.previewText(kind: context.message.kind, body: context.message.body,
                                          deleted: context.message.isDeleted,
                                          voiceDurationMs: context.message.voice?.durationMs,
                                          fileName: context.message.file?.name,
                                          animated: context.message.image?.animated == true,
                                          videoDurationMs: context.message.video?.durationMs)) {
                if editing != nil { draft = "" }
                replyTo = nil
                editing = nil
            }
        }
        if let suggestion = live.suggestions.first(where: { $0.conversationId == conversationId }), editing == nil {
            BijouSuggestionBar(suggestion: suggestion, names: suggestion.yesUserIds.map { memberName($0) },
                               onCreate: { bijouComposer = BijouComposerRequest(suggestion: suggestion) },
                               onDismiss: { run(reportingTo: $error) { try await live.dismissSuggestion(suggestion) } })
        }
        let commands = commandSuggestions
        if commandMenu.isOpen(anchor: commandAnchor, count: commands.count) {
            CommandSuggestions(commands: commands, selected: commandMenu.selectedIndex(in: commands.map(\.name)),
                               onSelect: { commandMenu.select($0, in: commands.map(\.name)) },
                               onPick: pickCommand)
        }
        let mentions = mentionSuggestions
        if mentionMenu.isOpen(anchor: mentionAnchor, count: mentions.count) {
            MentionSuggestions(rows: mentions, nicknames: mentionNicknames,
                               selected: mentionMenu.selectedIndex(in: mentions.map(\.id)),
                               onSelect: { mentionMenu.select($0, in: mentions.map(\.id)) },
                               onPick: pickMention)
        }
        let emojis = emojiSuggestions
        if emojiMenuOpen(emojis, mentions: mentions) {
            EmojiSuggestions(suggestions: emojis, selected: emojiMenu.selectedIndex(in: emojis.map(\.emoji)),
                             onSelect: { emojiMenu.select($0, in: emojis.map(\.emoji)) },
                             onPick: pickEmoji)
        }
        ComposerView(text: $draft, photoItem: $photoItem, isEditing: editing != nil,
                     pendingPhoto: editing == nil ? pendingPhoto?.preview : nil,
                     onRemovePhoto: { pendingPhoto = nil },
                     pendingFile: editing == nil ? pendingFile?.file : nil,
                     onRemoveFile: { setPendingFile(nil) },
                     pendingVideo: editing == nil ? pendingVideo?.preview : nil,
                     onRemoveVideo: { clearPendingVideo() },
                     focusRequest: composerFocusRequest,
                     blurRequest: composerBlurRequest,
                     myStyle: myStyle, mentionNames: memberNames,
                     onTakePhoto: CameraPicker.isAvailable ? takePhoto : nil,
                     onChooseImageFile: Self.photoFiles ? { openFilePicker(.images) } : nil,
                     onPasteImage: Self.photoFiles ? { pasteImage() } : nil,
                     onAttachFile: { openFilePicker(.file) },
                     onCreatePoll: { openPollComposer(question: "") },
                     onCreateBijou: { bijouComposer = BijouComposerRequest(suggestion: nil) },
                     onChooseGif: { showingGifs = true },
                     onPasteImageData: Self.photoFiles ? nil : { data in pasteImage(data) },
                     onFocusChange: { composerFocused = $0 },
                     recorder: recorder,
                     onStartVoice: editing == nil ? { startVoice() } : nil,
                     onSendVoice: sendVoice,
                     onMenuKey: { commandMenuKey($0) || mentionMenuKey($0) || emojiMenuKey($0) },
                     suggestion: replySuggestionAllowed ? replySuggestions?.text(for: conversationId) : nil,
                     onDismissSuggestion: { replySuggestions?.dismiss(conversationId: conversationId) },
                     onTyping: { live.userIsTyping(in: conversationId) },
                     onSend: send)
            // Nothing can be sent to a conversation the store does not know yet.
            .disabled(details == nil)
    }

    // MARK: Search (#31)

    /// The results over the messages, from 2 characters, until one is chosen.
    @ViewBuilder private var searchResults: some View {
        if let search, showingSearchResults, search.phase != .idle {
            ConversationSearchResults(search: search, ask: askAI, authorName: searchAuthorName,
                                      onSelect: { index in
                                          let message = search.results.messages[index]
                                          // From a Bijou's discussion: that discussion opens on it.
                                          guard message.conversationId == conversationId else {
                                              openSearchResultElsewhere(message)
                                              return
                                          }
                                          showingSearchResults = false
                                          searchFocused = false
                                          search.select(index)
                                      },
                                      onSource: { message in
                                          // A source of the AI's answer: out of the search, to the message.
                                          closeSearch()
                                          jump(to: message.id, seq: message.seq)
                                      })
        }
    }

    /// The magnifier: the field takes the header's place, with the focus (the keyboard on the iPhone).
    private func openSearch() {
        if search == nil {
            search = MessageSearchModel(availability: live.searchAvailability, conversationId: conversationId,
                                        load: searchLoader)
            askAI = AskAIModel(availability: live.searchAvailability, load: askLoader)
            searchText = ""
            showingSearchResults = true
        }
        composerBlurRequest += 1
        // The composer leaves the screen before it can say it lost the focus: a pasted picture must not be sent.
        composerFocused = false
        // Once the field is on screen.
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            searchFocused = true
        }
    }

    /// « Fermer » (Escape on the Mac): the header and the composer come back, the conversation stays where it is.
    private func closeSearch() {
        searchFocused = false
        search = nil
        // The question under way stops with its request: the server takes one question at a time per person.
        askAI?.cancel()
        askAI = nil
        searchText = ""
        searchElsewhere = SearchElsewhere()
        showingSearchResults = true
    }

    /// A result from the discussion of a Bijou born here (spec 2026-11-20-conversation-bijoux-design.md): the search
    /// closes and that discussion opens on the message, highlighted, as a result of the list's search does.
    private func openSearchResultElsewhere(_ message: MessageDTO) {
        closeSearch()
        guard let navigator else { return }
        navigator.notifiedMessage = NotifiedMessage(conversationId: message.conversationId, messageId: message.id,
                                                    seq: message.seq)
        navigator.pendingAccountId = accountId
        navigator.pendingConversationId = message.conversationId
    }

    /// The titles and the authors' names of the results from elsewhere (the Bijoux' discussions).
    private func readSearchElsewhere() {
        let others = (search?.results.messages ?? []).filter { $0.conversationId != conversationId }
        guard !others.isEmpty else {
            searchElsewhere = SearchElsewhere()
            return
        }
        let me = live.me
        searchElsewhere = (try? live.store.reader.read { db in
            SearchElsewhere(titles: try Queries.searchConversationTitles(db, for: others, me: me),
                            names: try Queries.searchAuthorNames(db, for: others))
        }) ?? SearchElsewhere()
    }

    /// A result chosen (a tap, ↑, ↓): the conversation goes to it and flashes it, loading the history if needed.
    private func goToSearchResult() {
        guard let message = search?.selectedMessage else { return }
        jump(to: message.id, seq: message.seq)
    }

    /// The server's search in this conversation, or nothing found with the test data (no server there).
    private var searchLoader: MessageSearchLoader {
        #if DEBUG
        if UITestHooks.usesFixtures { return { _, _ in SearchPageDTO(messages: []) } }
        #endif
        let live = live
        let id = conversationId
        return { query, before in
            try await live.searchMessages(query: query, conversationId: id, includeBijoux: true, before: before)
        }
    }

    /// « Demander à l'IA » about this conversation, or a harmless answer with the test data (no server there).
    private var askLoader: AskAILoader {
        #if DEBUG
        if UITestHooks.usesFixtures { return { question in AskAnswerDTO(answer: AskAI.nothingFound, queries: [question]) } }
        #endif
        let live = live
        let id = conversationId
        return { question in try await live.askAI(question: question, conversationId: id) }
    }

    /// « Toi » for mine, else the name this conversation shows (nickname included, #261), « Quelqu'un » for someone the
    /// app does not know. From a Bijou's discussion: « 💎 Pique-nique · Toi », the name that discussion shows; nil (the
    /// result is left out) for a discussion the app does not know.
    private func searchAuthorName(_ message: MessageDTO) -> String? {
        let mine = message.authorId == live.me
        guard message.conversationId != conversationId else {
            return mine ? MessageSearch.me : memberName(message.authorId, fallback: MessageSearch.someone)
        }
        guard let title = searchElsewhere.titles[message.conversationId] else { return nil }
        let author = mine ? MessageSearch.me
            : searchElsewhere.names[message.conversationId]?[message.authorId] ?? MessageSearch.someone
        return MessageSearch.bijouResultAuthor(discussion: title, author: author)
    }

    // MARK: Actions

    /// Hands the loaded messages to the reply suggestion (#217); the center asks the model when it is due.
    private func updateReplySuggestion() {
        if replySuggestions == nil, replySuggestionsEnabled { replySuggestions = LocalReplyModel.sharedCenter() }
        guard let replySuggestions else { return }
        let me = live.me
        replySuggestions.update(conversationId: conversationId, title: details?.title ?? "",
                                lines: rows.reversed().map { ReplySuggestion.Line(row: $0, me: me) },
                                quoted: replyTo.map { ReplySuggestion.Line(row: $0, me: me) },
                                draftIsEmpty: draft.isEmpty && replySuggestionAllowed, enabled: replySuggestionsEnabled)
    }

    /// No suggestion while a message is edited or a photo, file or video waits above the field: Tab would put it in
    /// the edit or the caption.
    private var replySuggestionAllowed: Bool {
        editing == nil && pendingPhoto == nil && pendingFile == nil && pendingVideo == nil
    }

    /// Tap on a quote, a search result, a notification's message: load older pages from the cache until it is in
    /// `rows`, scroll to it and flash it. A message older than the cache: the history is loaded from the server up to
    /// it first (#31); `seq` (a search result's) stops that load once past it.
    private func jump(to messageId: String, seq: Int64? = nil) {
        guard let needed = pageLimit(reaching: messageId) else {
            loadHistory(reaching: messageId, seq: seq)
            return
        }
        // In the store: this jump wins over a load still under way for another message.
        historyTarget = nil
        if needed > limit { limit = needed }
        jumpTarget = messageId
        fulfillJump()
    }

    /// A message the history is loaded for.
    private struct HistoryTarget: Equatable {
        let messageId: String
        let seq: Int64?
    }

    /// « Chargement du message… » while the history comes, 30 pages of 100 at most; then the jump. Beyond, or on an
    /// error: « Ce message est trop ancien pour être affiché. ». One load at a time: a jump asked meanwhile replaces
    /// the target, and the load goes on for it (the latest request wins).
    private func loadHistory(reaching messageId: String, seq: Int64?) {
        historyTarget = HistoryTarget(messageId: messageId, seq: seq)
        guard !loadingHistory else { return }
        loadingHistory = true
        historyGeneration += 1
        let generation = historyGeneration
        let id = conversationId
        historyTask = Task {
            while generation == historyGeneration, let target = historyTarget {
                let found = (try? await live.loadHistory(conversationId: id, reaching: target.messageId, seq: target.seq)) ?? false
                // Another conversation meanwhile (the Mac, `stopHistoryLoad`): the screen's state is not this load's any
                // more. The generation, a @State, is read live; `conversationId` here would be the captured, older one.
                guard generation == historyGeneration, !Task.isCancelled else { return }
                // Another jump came meanwhile: load for it next, or stop when it was within the store.
                guard historyTarget == target else { continue }
                historyTarget = nil
                guard found, let needed = pageLimit(reaching: target.messageId) else {
                    error = MessageSearch.tooOld
                    break
                }
                if needed > limit { limit = needed }
                jumpTarget = target.messageId
                fulfillJump()
            }
            // Stopped before it ran: a newer load may be under way, its state is not this one's.
            guard generation == historyGeneration else { return }
            loadingHistory = false
            historyTask = nil
        }
    }

    /// Another conversation on the same screen (the Mac): the load under way for the previous one stops, its banner
    /// goes, and its end does nothing here.
    private func stopHistoryLoad() {
        historyTask?.cancel()
        historyTask = nil
        historyGeneration += 1
        historyTarget = nil
        loadingHistory = false
    }

    /// The page size that holds this message, nil when the store does not have it.
    private func pageLimit(reaching messageId: String) -> Int? {
        let id = conversationId
        let index = (try? live.store.reader.read { db in
            try Queries.newestFirstIndex(db, conversationId: id, messageId: messageId)
        }) ?? nil
        return index.map { ($0 / Self.pageSize + 1) * Self.pageSize }
    }

    /// A notification tapped for this conversation (#50). Before the landing it decides where the screen
    /// opens; after (already open, the Mac's other conversation) it is a jump like a quote's.
    private func takeNotifiedMessage() {
        guard let target = navigator?.notifiedMessage, target.conversationId == conversationId else { return }
        navigator?.notifiedMessage = nil
        notifiedMessageId = target.messageId
        notifiedSeq = target.seq
        if landing == .wait { decideLanding() } else { fulfillNotifiedMessage() }
    }

    /// After the landing: the notification's message once the store has it (the sync after the tap).
    /// `giveUp`: a sync is over and it is still missing (older than the cache, or deleted): the history is loaded up
    /// to it (#31). A search result's (its seq known) is loaded at once.
    private func fulfillNotifiedMessage(giveUp: Bool = false) {
        guard landing != .wait, let target = notifiedMessageId else { return }
        let seq = notifiedSeq
        guard pageLimit(reaching: target) != nil || giveUp || seq != nil else { return }
        notifiedMessageId = nil
        notifiedSeq = nil
        jump(to: target, seq: seq)
    }

    private func fulfillJump() {
        guard let target = jumpTarget, let row = rows.first(where: { $0.message.id == target }) else { return }
        jumpTarget = nil
        heldRow = nil
        scrollRequest = ScrollRequest(rowId: row.id, anchor: .center)
        flash(row.id)
    }

    /// The row flashes for 1.5 s (« Message cité » for VoiceOver).
    private func flash(_ rowId: String) {
        highlightedId = rowId
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if highlightedId == rowId { highlightedId = nil }
        }
    }

    private func send() {
        // A new try: a `blocked` refusal before says nothing about this one (#3).
        live.writeRefusals.forget(conversationId)
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let editing {
            // A caption (photo, file, video) may be emptied; a text may not.
            guard !text.isEmpty || ["image", "file", "video"].contains(editing.message.kind) else { return }
            self.editing = nil
            draft = ""
            runWrite { try await live.edit(messageId: editing.message.id, body: text) }
            return
        }
        if let photo = pendingPhoto {
            pendingPhoto = nil
            Task { await sendPhoto { photo.data } }
            return
        }
        if let file = pendingFile {
            guard let target = displayedConversationId() else { return }
            do {
                // The draft is its caption.
                try live.sendFile(file, caption: text, in: target, replyTo: replyTo?.message.id)
            } catch {
                self.error = UserFacingError.message(for: error)
                return
            }
            pendingFile = nil
            draft = ""
            replyTo = nil
            Haptics.send()
            release(.messageSent)
            return
        }
        if let video = pendingVideo {
            // « Envoyer » waits for the compression.
            guard let staged = video.staged, let target = displayedConversationId() else { return }
            do {
                // The draft is its caption.
                try live.sendVideo(staged, caption: text, in: target, replyTo: replyTo?.message.id)
            } catch {
                self.error = UserFacingError.message(for: error)
                return
            }
            pendingVideo = nil
            videoPreparation = nil
            draft = ""
            replyTo = nil
            Haptics.send()
            release(.messageSent)
            return
        }
        guard !text.isEmpty, let target = displayedConversationId() else { return }
        // The first command of the text (#319): « /sondage » and « /bijou » anywhere send nothing, their form opens
        // filled with the rest; « /rappel » and « /rappelperso » at the start go to the server's reminders (#285).
        // Any other command goes as a message, run by the server.
        if let command = live.slash.parse(text) {
            if command.name == "sondage" {
                draft = ""
                openPollComposer(question: command.arg)
                return
            }
            if command.name == "bijou" {
                draft = ""
                openBijouComposer(text: text, title: command.arg)
                return
            }
            if SlashCommands.reminderRoutes.contains(command.name) {
                scheduleReminder(text: text, in: target)
                return
            }
        }
        live.sendText(text, in: target, replyTo: replyTo?.message.id)
        Haptics.send()
        draft = ""
        replyTo = nil
        release(.messageSent)
    }

    private func openPollComposer(question: String) {
        pollQuestion = question
        showingPollComposer = true
    }

    /// « /bijou » (#319): the server reads a name and a start from the whole text; without an answer, the name is
    /// what surrounds the command and the start the usual one.
    private func openBijouComposer(text: String, title: String) {
        guard !title.isEmpty else {
            bijouComposer = BijouComposerRequest(suggestion: nil)
            return
        }
        Task {
            let found = await live.bijouDraft(for: text)
            bijouComposer = BijouComposerRequest(suggestion: nil, title: found?.title ?? title, startsAt: found?.startsAt)
        }
    }

    /// « /rappel » or « /rappelperso » (#285): set on the server, nothing shows in the conversation. Once set, the
    /// field and the quote are emptied and a discreet line says when it comes; otherwise the text stays, with why.
    private func scheduleReminder(text: String, in target: String) {
        guard !schedulingReminder else { return }
        schedulingReminder = true
        let reply = replyTo?.message.id
        let commands = live.slash.commands
        Task {
            defer { schedulingReminder = false }
            do {
                let reminder = try await live.scheduleReminder(text: text, in: target, replyTo: reply)
                if draft.trimmingCharacters(in: .whitespacesAndNewlines) == text { draft = "" }
                if replyTo?.message.id == reply { replyTo = nil }
                Haptics.send()
                reminderNotice = SlashCommands.reminderScheduled(reminder.dueAt)
            } catch {
                self.error = SlashCommands.reminderError(error, text: text, commands: commands)
            }
        }
    }

    /// The refused command of this conversation goes back into an empty field, its failed bubble dropped, with the
    /// message it answered when that one is loaded (a `/traduire` in reply translates it); over a new draft, the
    /// bubble stays failed. Either way the alert says why (« Commande incomplète : … »).
    private func takeRejectedCommand() {
        guard let rejected = live.takeRejectedCommand(in: conversationId) else { return }
        if draft.isEmpty {
            draft = rejected.text
            if let reply = rejected.replyToId,
               let row = rows.first(where: { $0.message.id == reply && $0.acceptsReplies }) {
                replyTo = row
                editing = nil
            }
            live.putBack(rejected)
        }
        error = rejected.message
    }

    /// Left, removed or unknown: back to the list (iPhone) or no conversation selected (Mac).
    private func close() {
        leave.action()
    }

    /// « Appareil photo »: the camera (a photo or a video), once allowed (asked on first use, explained once refused).
    private func takePhoto() {
        CameraPicker.requestOpen(open: { showingCamera = true }, explainDenied: { cameraDenied = true })
    }

    /// The microphone: asked on first use, explained once refused (like the camera).
    private func startVoice() {
        switch CameraAccess.step(for: VoiceRecorder.access) {
        case .open:
            beginRecording()
        case .ask:
            let asked = conversationId
            Task {
                // Granted after the person left (or switched) the conversation: nothing starts there.
                if await VoiceRecorder.requestAccess(), asked == conversationId, live.openConversationId == asked {
                    beginRecording()
                }
            }
        case .explainDenied:
            microphoneDenied = true
        }
    }

    private func beginRecording() {
        // Playback gives the audio session back first: the recorder sets up its own right after.
        player.stop()
        player.isBlocked = true
        do {
            try recorder.start()
        } catch {
            player.isBlocked = false
            self.error = "Impossible de lancer l'enregistrement."
        }
    }

    /// « Envoyer » of the recording bar. Under a second the take is dropped without a word.
    private func sendVoice() {
        guard let take = recorder.finish() else { return }
        // The take is handed over: with nowhere to send it, its file goes too.
        guard let target = displayedConversationId() else {
            try? FileManager.default.removeItem(at: take.url)
            return
        }
        let reply = replyTo?.message.id
        replyTo = nil
        Task {
            // The file is read off the main actor: five minutes of audio is a few MB.
            let data = await Task.detached { try? Data(contentsOf: take.url) }.value
            try? FileManager.default.removeItem(at: take.url)
            guard let data, !data.isEmpty else { error = "Impossible de lire ce vocal."; return }
            do {
                try live.sendVoice(data, durationMs: take.durationMs, in: target, replyTo: reply)
                Haptics.send()
                release(.messageSent)
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }

    #if os(macOS)
    private static let photoFiles = true

    /// One message per file, in order; the draft is the first one's caption (`sendPhoto` empties it).
    private func sendPhotoFiles(_ urls: [URL]) {
        guard !urls.isEmpty, photoAllowedNow() else { return }
        Task {
            for url in urls {
                await sendPhoto {
                    // Chosen or dropped files are outside the sandbox: access is granted per file.
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try Data(contentsOf: url)
                }
            }
        }
    }

    /// Images go as photos, as before; an MP4 or a MOV waits above the field as a video; any other file waits like a
    /// chosen one.
    private func receive(_ dropped: DroppedItems) {
        sendPhotoFiles(dropped.files.filter(FileType.isImage))
        if let video = dropped.files.first(where: FileType.isVideo) {
            stageVideo(owned: false) { video }
        } else if let file = dropped.files.first(where: { !FileType.isImage($0) }) {
            stageFile(file)
        }
        sendPhotoData(dropped.images)
    }

    /// « Choisir une photo ou une vidéo… »: the photos one message each; an MP4 or a MOV waits above the field as a
    /// video, any other film as a file.
    private func pickMedia(_ urls: [URL]) {
        sendPhotoFiles(urls.filter(FileType.isImage))
        if let video = urls.first(where: FileType.isVideo) {
            stageVideo(owned: false) { video }
        } else if let other = urls.first(where: { !FileType.isImage($0) }) {
            stageFile(other)
        }
    }

    /// What was dropped on this conversation's row in the sidebar.
    private func takePendingDrop() {
        guard let drop = navigator?.pendingDrop else { return }
        if drop.isStale() {
            navigator?.pendingDrop = nil
            return
        }
        guard drop.conversationId == conversationId, details?.conversation.id == conversationId else { return }
        navigator?.pendingDrop = nil
        receive(drop.items)
    }

    /// Dropped images without a file (a screenshot's thumbnail): one photo message each.
    private func sendPhotoData(_ images: [Data]) {
        guard !images.isEmpty, photoAllowedNow() else { return }
        Task {
            for data in images { await sendPhoto { data } }
        }
    }

    /// « Coller l'image » and ⌘V: image files copied in the Finder, or an image copied elsewhere (a screenshot).
    private func pasteImage() {
        guard photoAllowedNow() else { return }
        let pasteboard = NSPasteboard.general
        let files = ClipboardImage.files(pasteboard)
        if !files.isEmpty {
            sendPhotoFiles(files)
            return
        }
        // A copied GIF or WebP stays animated: its own bytes, before the NSImage/TIFF fallback (#13).
        for type in [NSPasteboard.PasteboardType("com.compuserve.gif"), NSPasteboard.PasteboardType("org.webmproject.webp")] {
            if let data = pasteboard.data(forType: type), AnimatedImageSniffer.sniff(data) != nil {
                Task { await sendPhoto { data } }
                return
            }
        }
        guard let image = NSImage(pasteboard: pasteboard), let data = image.tiffRepresentation else {
            error = "Le presse-papiers ne contient pas d'image."
            return
        }
        Task { await sendPhoto { data } }
    }
    #else
    private static let photoFiles = false
    private func pasteImage() {}
    /// Never asked for: the iPhone's photos come from the library, the camera or « Coller ».
    private func sendPhotoFiles(_ urls: [URL]) {}
    private func pickMedia(_ urls: [URL]) {}
    #endif

    /// The iPhone's « Coller » with an image on the clipboard (#51): staged like a library photo.
    private func pasteImage(_ data: Data?) {
        guard photoAllowedNow() else { return }
        Task { await stagePhoto { data } }
    }

    /// While a message is being edited the photo button is hidden: a dropped or pasted photo would
    /// take the edited text as its caption.
    private func photoAllowedNow() -> Bool {
        guard editing == nil else {
            error = "Termine la modification du message avant d'envoyer une photo."
            return false
        }
        return true
    }

    /// Staged like a library photo (then sent with the draft as caption); encoded off the main thread.
    private func stageCapturedPhoto(_ image: PlatformImage) async {
        await stagePhoto { await Task.detached(priority: .userInitiated) { image.jpegData(compressionQuality: 0.95) }.value }
    }

    /// A chosen photo waits above the field: « Envoyer » sends it, its ✕ drops it.
    /// No data or no preview (an unreadable library item): the error alert, never silence.
    private func stagePhoto(loading load: () async throws -> Data?) async {
        do {
            guard let data = try await load() else { throw ImagePreparationError.unreadable }
            // An over-limit animated image is refused now, while the draft and the reply are still there (#13).
            if let animated = AnimatedImageSniffer.sniff(data) { try AnimatedImageSniffer.check(data, animated) }
            // Decoded lazily (UIImage): the thumbnail only reads what it draws.
            guard let preview = PlatformImage(data: data) else { throw ImagePreparationError.unreadable }
            pendingPhoto = PendingPhoto(data: data, preview: preview)
            setPendingFile(nil)
            clearPendingVideo()
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }

    /// The picker's search: the server, or the test data's answers (#13).
    private var gifLoader: GifLoader {
        #if DEBUG
        if UITestHooks.usesFixtures, UITestHooks.gifFixtures { return UITestHooks.gifLoader }
        #endif
        let live = live
        return { query, page in try await live.gifs(query: query, page: page) }
    }

    /// A GIF touched in the picker leaves at once with the reply under way; the draft stays (#13).
    private func sendGif(_ item: GifItem) {
        guard editing == nil, let target = displayedConversationId() else { return }
        let reply = replyTo?.message.id
        do {
            try live.sendGif(item, in: target, replyTo: reply)
        } catch {
            self.error = UserFacingError.message(for: error)
            return
        }
        replyTo = nil
        Haptics.send()
        release(.messageSent)
    }

    /// No data (an unreadable library item, a photo that cannot be encoded): the error alert, never silence.
    private func sendPhoto(loading load: () async throws -> Data?) async {
        do {
            guard let data = try await load() else {
                throw ImagePreparationError.unreadable
            }
            // Over-limit animated image: refused before the draft and the reply are taken (#13).
            if let animated = AnimatedImageSniffer.sniff(data) { try AnimatedImageSniffer.check(data, animated) }
            guard let target = displayedConversationId() else { return }
            let caption = draft
            draft = ""
            let reply = replyTo?.message.id
            replyTo = nil
            try await live.sendPhoto(data, caption: caption, in: target, replyTo: reply)
            Haptics.send()
            release(.messageSent)
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }

    struct PendingPhoto {
        let data: Data
        let preview: PlatformImage
    }

    /// The video waiting above the field: its first picture and length once read, its compressed copy once ready.
    struct PendingVideo {
        let id: UUID
        var poster: PlatformImage?
        var durationMs: Int
        var staged: StagedVideo?

        var preview: PendingVideoPreview {
            PendingVideoPreview(poster: poster, durationMs: durationMs, isPreparing: staged == nil)
        }
    }

    private func openFilePicker(_ mode: FilePickerMode) {
        filePickerMode = mode
        showingFilePicker = true
    }

    /// A chosen or dropped file waits above the field like a photo. It is copied at once into the app's
    /// container (access to the original does not last), off the main thread: up to 25 MB. Too large, empty
    /// or unreadable: the error alert.
    private func stageFile(_ url: URL) {
        guard editing == nil else {
            error = "Termine la modification du message avant de joindre un fichier."
            return
        }
        // In this server's folder: its logout deletes only its own staged files (multi-server rule 13).
        let directory = StagedFile.directory(for: live.serverURL)
        Task {
            do {
                let staged = try await Task.detached(priority: .userInitiated) { () throws -> StagedFile in
                    // A picked or dropped file is outside the sandbox: access is granted for this file.
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try StagedFile.stage(copying: url, mime: FileType.mime(of: url), directory: directory)
                }.value
                setPendingFile(staged)
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }

    /// The file waiting above the field; a new one drops the previous copy, and the pending photo or video.
    private func setPendingFile(_ file: StagedFile?) {
        if let old = pendingFile, old != file { old.discard() }
        pendingFile = file
        if file != nil {
            pendingPhoto = nil
            clearPendingVideo()
        }
    }

    /// A video tapped in a bubble plays full screen; a voice message playing stops.
    private func openVideo(_ mediaId: String) {
        player.stop()
        viewerVideo = ViewedVideo(id: mediaId)
    }

    /// A chosen video waits above the field at once, « Préparation… » over it, while it is read (refused at once when
    /// longer than 5 minutes or unreadable), its first picture made, then compressed (spec
    /// 2026-11-12-video-messages-design.md). `load`: its file; `owned`: a copy of this app's (library, camera), deleted
    /// once read, else a file chosen or dropped on the Mac, read under its security scope. It replaces the photo, file
    /// or video waiting.
    private func stageVideo(owned: Bool, loading load: @escaping @MainActor () async throws -> URL?) {
        guard editing == nil else {
            error = "Termine la modification du message avant d'envoyer une vidéo."
            return
        }
        clearPendingVideo()
        pendingPhoto = nil
        setPendingFile(nil)
        let id = UUID()
        pendingVideo = PendingVideo(id: id, poster: nil, durationMs: 0, staged: nil)
        videoPreparation = Task {
            do {
                guard let url = try await load() else { throw VideoMessageError.unreadable }
                let staged = try await prepareVideo(url, owned: owned, id: id)
                guard !Task.isCancelled, pendingVideo?.id == id else {
                    staged.discard()
                    return
                }
                pendingVideo?.staged = staged
            } catch {
                // Removed or replaced meanwhile: nothing to say.
                guard !Task.isCancelled, pendingVideo?.id == id else { return }
                pendingVideo = nil
                self.error = UserFacingError.message(for: (error as? VideoMessageError) ?? VideoMessageError.unreadable)
            }
        }
    }

    /// Reads `url` (its length, its first picture, shown at once), then compresses it into the app's container.
    private func prepareVideo(_ url: URL, owned: Bool, id: UUID) async throws -> StagedVideo {
        let scoped = !owned && url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            if owned { Self.removeOwnedVideo(url) }
        }
        let source = try await VideoPreparer.inspect(url)
        let poster = await VideoPreparer.poster(of: source)
        try Task.checkCancellation()
        if pendingVideo?.id == id {
            pendingVideo?.poster = poster.flatMap { PlatformImage(data: $0) }
            pendingVideo?.durationMs = source.durationMs
        }
        return try await VideoPreparer.prepare(source, poster: poster)
    }

    /// The copy of a library video (in its own folder of `PickedVideos`) or of a film from the camera.
    private static func removeOwnedVideo(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        let folder = url.deletingLastPathComponent()
        if folder.deletingLastPathComponent().lastPathComponent == "PickedVideos" {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// The ✕ on the video waiting, or another item chosen: its compression stops and its copy goes.
    private func clearPendingVideo() {
        videoPreparation?.cancel()
        videoPreparation = nil
        pendingVideo?.staged?.discard()
        pendingVideo = nil
    }

    /// The conversation a send goes to: the one whose details are on screen, and only if it is
    /// this screen's conversation. A mismatch is never sent (it would land in another conversation).
    private func displayedConversationId() -> String? {
        guard let shown = details?.conversation.id else { return nil }
        guard shown == conversationId else {
            Self.log.fault("send refused: screen shows \(shown, privacy: .public), screen id is \(conversationId, privacy: .public)")
            return nil
        }
        return shown
    }

    /// A double tap on a bubble (#131): my first quick reaction, put on or taken off. Returns the
    /// emoji to pop on the bubble when it was put on.
    private func toggleBubbleReaction(_ tap: QuickReactions.DoubleTap, on row: MessageRow) -> String? {
        Haptics.bubbleReactionToggled()
        toggle(tap.emoji, on: row, isMine: tap.removes, haptic: false)
        return tap.removes ? nil : tap.emoji
    }

    private func toggle(_ emoji: String, on row: MessageRow, isMine: Bool, haptic: Bool = true) {
        #if DEBUG
        if UITestHooks.usesFixtures {
            let (store, me) = (live.store, live.me)
            run(reportingTo: $error) {
                try await UITestHooks.toggleReactionLocally(store: store, me: me, messageId: row.message.id,
                                                            emoji: emoji, isMine: isMine)
            }
            return
        }
        #endif
        runWrite {
            try await live.toggleReaction(messageId: row.message.id, emoji: emoji, isMine: isMine)
            if haptic { Haptics.reaction() }
        }
    }
}

/// iOS 26+ draws a blurred "scroll edge effect" under bars; on a flipped ScrollView it lands on
/// the wrong edge and blurs the messages, so it is turned off there.
private struct FlippedScrollFixes: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, macOS 26, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}

/// A one-shot programmatic scroll of the message list.
/// The user touched the list (drag, trackpad, wheel): the « non lus » bar is no longer held.
private struct ReleaseOnUserScroll: ViewModifier {
    let release: () -> Void

    static var isAvailable: Bool {
        if #available(iOS 18, macOS 15, *) { return true }
        return false
    }

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content.onScrollPhaseChange { _, phase in
                // `.animating` is a scroll the code asked for; the other moving phases are the user's.
                if phase == .tracking || phase == .interacting || phase == .decelerating { release() }
            }
        } else {
            content
        }
    }
}

/// See `shownRows`: a reference, so inserting an id does not redraw the screen.
private final class ShownRows {
    var ids: Set<String> = []
}

private struct ScrollRequest: Equatable {
    let rowId: String
    let anchor: UnitPoint
    /// Following the bottom while photos load is instant, and so is the scroll at open to the « non lus »
    /// bar; a tap on « dernier message » animates.
    var animated = true
    /// Two identical requests in a row must both scroll.
    let nonce = UUID()
}

/// What the screen's one file picker is open for.
private enum FilePickerMode {
    /// « Choisir un fichier »: one file of any type, sent as is.
    case file
    /// The Mac's « Choisir une photo ou une vidéo… »: photos, one message each, or a video.
    case images
}

/// The screen's file picker (any file, or the Mac's photos), Quick Look on a downloaded file, and the opener's
/// errors in the screen's alert.
private struct FileAttachmentSupport: ViewModifier {
    @Binding var showingPicker: Bool
    let mode: FilePickerMode
    @Bindable var opener: FileOpener
    let onPickFile: (URL) -> Void
    let onPickImages: ([URL]) -> Void
    let onError: (String) -> Void

    func body(content: Content) -> some View {
        content
            // `.data`: any file, never a folder (a package such as a `.pages` document is one).
            .fileImporter(isPresented: $showingPicker, allowedContentTypes: mode == .file ? [.data] : [.image, .movie],
                          allowsMultipleSelection: mode == .images) { result in
                switch (mode, result) {
                case (.file, .success(let urls)):
                    if let url = urls.first { onPickFile(url) }
                case (.images, .success(let urls)):
                    onPickImages(urls)
                case (.file, .failure):
                    onError(UserFacingError.message(for: FileAttachmentError.unreadable))
                case (.images, .failure):
                    break
                }
            }
            .quickLookPreview($opener.previewURL)
            .onChange(of: opener.error) { _, message in
                guard let message else { return }
                onError(message)
                opener.error = nil
            }
    }
}

/// The photo open full screen; `date`: its message's, nil for an avatar (named after the saving moment).
private struct ViewedPhoto: Identifiable {
    let id: String
    let date: Date?
    /// A GIF plays in the viewer and is saved as is (#13); nil for a photo or an avatar.
    var image: ImageDTO? = nil
    /// A message's photo (not a profile photo): saving it marks it « Déjà enregistrée ».
    var isMessagePhoto = false
}

/// The video open full screen, by its media id.
private struct ViewedVideo: Identifiable {
    let id: String
}

/// The message whose « Réactions » sheet is open.
private struct ReactionsTarget: Identifiable {
    let id: String
}

/// The message whose « Qui a lu » sheet is open.
private struct ReadersTarget: Identifiable {
    let id: String
}

/// The message whose « Traduire en… » list is open.
private struct TranslateTarget: Identifiable {
    let id: String
}

/// The message page observation restarts when either changes.
private struct PageRequest: Hashable {
    let conversationId: String
    let limit: Int
}

/// The summary sheet is shown for the unread count frozen when the pill was tapped.
private struct SummaryRequest: Identifiable {
    let unreadCount: Int64
    var id: Int64 { unreadCount }
}

#Preview("Conversation") {
    NavigationStack { ConversationView(conversationId: "famille") }
        .environment(PreviewData.session())
}

#if os(macOS)
/// The Mac's upright list sticks to its bottom (`BottomFollow`): photos take their height only once
/// loaded (the server sends no dimensions), which would leave the list short of its newest message.
private struct StickToBottom: ViewModifier {
    let scrollToBottom: () -> Void
    /// Not observed: only the action reads it.
    @State private var pending = PendingFollow()

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollGeometryChange(for: BottomGeometry.self) { geometry in
                BottomGeometry(contentHeight: geometry.contentSize.height,
                               distanceFromBottom: geometry.contentSize.height - geometry.visibleRect.maxY)
            } action: { old, new in
                guard BottomFollow.followsGrowth(oldContentHeight: old.contentHeight, newContentHeight: new.contentHeight,
                                                 oldDistanceFromBottom: old.distanceFromBottom) else { return }
                // Once the burst of row measurements is over (#263): following each of them (four in 70 ms
                // when a conversation opens) made the lazy list measure other rows and its height swing.
                pending.task?.cancel()
                pending.task = Task { @MainActor in
                    try? await Task.sleep(for: BottomFollow.settleDelay)
                    guard !Task.isCancelled else { return }
                    scrollToBottom()
                }
            }
        } else {
            content
        }
    }
}

private final class PendingFollow {
    var task: Task<Void, Never>?
}

private struct BottomGeometry: Equatable {
    let contentHeight: CGFloat
    let distanceFromBottom: CGFloat
}
#endif

/// The Bijou form to show over a conversation: from the « + » menu, or filled from a suggestion.
private struct BijouComposerRequest: Identifiable {
    let suggestion: BijouSuggestionDTO?
    /// What surrounded « /bijou » (#267), or the server's draft of it (#319), and the start it found.
    var title = ""
    var startsAt: Date?
    let id = UUID()
}

/// How `ConversationView` leaves: no conversation selected (Mac) or back to the list (iPhone).
private final class LeaveBox {
    var action: () -> Void = {}
}

/// Reads `dismiss` and `closeConversation` for `ConversationView`, so that its `body` does not (#249). Read
/// by the screen, each new `dismiss` ran its `body` again; opening a Bijou once the app was back in front,
/// that never ended (thousands of passes a second): the Mac's window laid out without end until AppKit
/// stopped the app.
private struct LeaveCapture: View {
    let box: LeaveBox
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeConversation) private var closeConversation

    var body: some View {
        let (dismiss, closeConversation) = (dismiss, closeConversation)
        box.action = { if let closeConversation { closeConversation() } else { dismiss() } }
        return Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

/// A conversation's search: the results from the discussions of the Bijoux born there (spec
/// 2026-11-20-conversation-bijoux-design.md), their titles by conversation id and their authors' names there.
private struct SearchElsewhere: Equatable {
    var titles: [String: String] = [:]
    var names: [String: [String: String]] = [:]
}

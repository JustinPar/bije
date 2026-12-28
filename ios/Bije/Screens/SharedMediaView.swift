import BijeKit
import GRDB
import QuickLook
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// « Médias, liens et fichiers » of a conversation (spec 2026-10-20-media-links-files-design.md): three tabs read from
/// the server (`LiveSession.sharedPage`, the app keeps only part of the history), newest first, 50 more each time the
/// end of the list shows. A tap opens the item: the photo viewer, the link, Quick Look. « Sélectionner » picks several
/// to save (photos to Photos, files to Fichiers; on the Mac both to one folder) or, for links, to copy.
struct SharedMediaView: View {
    let conversationId: String
    @Environment(LiveSession.self) private var live
    @Environment(\.mediaBaseURL) private var mediaBaseURL
    @Environment(\.openURL) private var openURL
    @State private var tab: SharedTab = .media
    /// Each tab as loaded so far; a tab loads when first shown.
    @State private var lists: [SharedTab: SharedMedia.List] = [:]
    /// The authors' names, from the local store.
    @State private var names: [String: String] = [:]
    /// The media saved on this device: « Déjà enregistrée ».
    @State private var savedIds: Set<String> = []
    @State private var selecting = false
    /// Message ids of the current tab.
    @State private var selection: Set<String> = []
    /// « Enregistrer » is under way.
    @State private var busy = false
    /// What « Enregistrer » or « Copier » just did: a banner on the iPhone, the bar's text on the Mac.
    @State private var feedback: String?
    @State private var error: String?
    @State private var viewerPhoto: SharedPhoto?
    /// The video playing full screen, by its media id.
    @State private var viewerVideo: SharedVideo?
    /// Opens the files of « Fichiers »: download, then Quick Look (as in the conversation).
    @State private var fileOpener = FileOpener()
    #if os(iOS)
    /// The selected files, downloaded, waiting for « Enregistrer dans Fichiers ».
    @State private var export: FileExport?
    #endif

    #if os(macOS)
    private static let mediaColumns = 4
    #else
    private static let mediaColumns = 3
    #endif

    var body: some View {
        VStack(spacing: 0) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting { selectionBar }
        }
        .navigationTitle(SharedMedia.rowTitle)
        .inlineNavigationTitle()
        #if os(iOS)
        // The Mac's side panel keeps the button next to the tabs: an item of the panel's own toolbar stays on screen
        // after the panel closes (ConversationView).
        .toolbar {
            ToolbarItem(placement: .trailingBar) { selectButton }
        }
        .savedBanner($feedback)
        .sheet(item: $export) { export in
            FileExportPicker(urls: export.urls) { exported in finishExport(export, exported: exported) }
                .ignoresSafeArea()
        }
        #endif
        .coverOrSheet(item: $viewerPhoto) { photo in
            PhotoViewer(mediaId: photo.id, date: photo.date, image: photo.image,
                        onSaved: { live.markSaved(mediaId: photo.id) })
        }
        .coverOrSheet(item: $viewerVideo) { video in
            VideoViewer(mediaId: video.id, baseURL: live.serverURL, token: live.tokens.token(),
                        onSaved: { live.markSaved(mediaId: video.id) })
        }
        .modifier(SharedFileOpening(opener: fileOpener, onError: { error = $0 }))
        .errorAlert($error)
        .onAppear { fileOpener.configure(baseURL: live.serverURL, tokens: live.tokens) }
        .onChange(of: tab, initial: true) { _, shown in
            selection = []
            feedback = nil
            if lists[shown] == nil { load(shown) }
        }
        .task {
            let observation = ValueObservation.tracking { db in try Queries.savedMediaIds(db) }
            do {
                for try await value in observation.values(in: live.store.reader) { savedIds = value }
            } catch {}
        }
    }

    // MARK: Layout

    private var header: some View {
        HStack(spacing: Theme.Spacing.s) {
            Picker("Onglet", selection: $tab) {
                ForEach(SharedTab.allCases, id: \.self) { tab in
                    Text(SharedMedia.title(of: tab)).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("shared.tabs")
            #if os(macOS)
            selectButton
            #endif
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.s)
    }

    /// « Sélectionner » / « Annuler ».
    private var selectButton: some View {
        Button(selecting ? "Annuler" : "Sélectionner") {
            selecting.toggle()
            selection = []
            feedback = nil
        }
        .disabled(busy || (!selecting && (lists[tab]?.messages.isEmpty ?? true)))
        .accessibilityIdentifier("shared.select")
    }

    @ViewBuilder private var content: some View {
        let list = lists[tab] ?? SharedMedia.List()
        if !list.messages.isEmpty {
            switch tab {
            case .media: mediaGrid(list)
            case .links, .files: rows(list)
            }
        } else if let message = list.error {
            failure(message)
        } else if list.isEmpty {
            ContentUnavailableView(SharedMedia.emptyText(of: tab), systemImage: Self.emptyImage(tab))
                .accessibilityIdentifier("shared.empty")
        } else {
            ProgressView()
        }
    }

    private static func emptyImage(_ tab: SharedTab) -> String {
        switch tab {
        case .media: "photo.on.rectangle"
        case .links: "link"
        case .files: "doc"
        }
    }

    /// Offline or a server error: the message and « Réessayer ».
    private func failure(_ message: String) -> some View {
        VStack(spacing: Theme.Spacing.s) {
            Text(verbatim: message)
                .foregroundStyle(Theme.Palette.secondaryText)
                .multilineTextAlignment(.center)
            Button("Réessayer") { retry() }
                .accessibilityIdentifier("shared.retry")
        }
        .padding(Theme.Spacing.l)
        .frame(maxWidth: .infinity)
    }

    /// Below the items: the next page loading, or why it did not.
    @ViewBuilder private func footer(_ list: SharedMedia.List) -> some View {
        if let message = list.error {
            failure(message)
        } else if list.isLoading {
            ProgressView().frame(maxWidth: .infinity).padding(Theme.Spacing.l)
        }
    }

    // MARK: Médias

    private func mediaGrid(_ list: SharedMedia.List) -> some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: Self.mediaColumns), spacing: 2) {
                ForEach(list.messages, id: \.id) { message in
                    mediaCell(message)
                        .onAppear { reached(message) }
                }
            }
            footer(list)
        }
    }

    /// A square thumbnail: « GIF » bottom left, « Déjà enregistrée » top right, the selection's check bottom right. A
    /// video: its poster (dark grey without one), a small ▶︎ and its length bottom left.
    private func mediaCell(_ message: MessageDTO) -> some View {
        let selected = selection.contains(message.id)
        let animated = message.image?.animated == true
        let video = message.kind == "video" ? message.video : nil
        let saved = message.mediaId.map { savedIds.contains($0) } ?? false
        return Button { tapped(message) } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let mediaId = message.mediaId, video.map(\.poster) ?? true {
                        MediaImage(mediaId: mediaId, contentMode: .fill)
                    } else if video != nil {
                        VideoMessageView.noPoster
                    } else {
                        Theme.Palette.placeholder
                    }
                }
                .clipped()
                .overlay { if video != nil { VideoPlayBadge(size: 28) } }
                .overlay { if selected { Color.white.opacity(0.25) } }
                .overlay(alignment: .bottomLeading) {
                    if animated {
                        GifBadge().padding(4)
                    } else if let video {
                        VideoDurationPill(text: VideoMessage.duration(ms: video.durationMs)).padding(4)
                    }
                }
                .overlay(alignment: .topTrailing) { if saved { SavedBadge().padding(4) } }
                .overlay(alignment: .bottomTrailing) {
                    if selecting { SelectionMark(isSelected: selected, onPhoto: true).padding(4) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(Self.mediaLabel(message, video: video, animated: animated)), \(byline(message))")
        .accessibilityValue(saved ? SavePhotos.savedPhotoLabel : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("shared.media")
    }

    // MARK: Liens, Fichiers

    private func rows(_ list: SharedMedia.List) -> some View {
        List {
            ForEach(list.messages, id: \.id) { message in
                Group {
                    if tab == .links { linkRow(message) } else { fileRow(message) }
                }
                .onAppear { reached(message) }
            }
            footer(list)
        }
        .listStyle(.plain)
    }

    /// The card's image (else a link icon), the card's title (else the site), the link, « Auteur · date ».
    private func linkRow(_ message: MessageDTO) -> some View {
        let selected = selection.contains(message.id)
        let url = SharedMedia.link(of: message)
        return Button { tapped(message) } label: {
            HStack(spacing: Theme.Spacing.m) {
                if selecting { SelectionMark(isSelected: selected, onPhoto: false) }
                linkThumbnail(message)
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text(verbatim: url.map { SharedMedia.linkTitle(of: message, url: $0) }
                         ?? MarkdownDocument.cached(message.body).plainText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                    if let url {
                        Text(verbatim: url.absoluteString)
                            .font(.caption)
                            .foregroundStyle(Theme.Palette.accent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(verbatim: byline(message))
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: Theme.Size.minTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .linkCursor()
        .accessibilityAddTraits(selecting ? (selected ? .isSelected : []) : .isLink)
        .accessibilityIdentifier("shared.link")
    }

    private func linkThumbnail(_ message: MessageDTO) -> some View {
        Group {
            if let imageId = message.linkPreview?.imageMediaId {
                MediaImage(mediaId: imageId, contentMode: .fill)
            } else {
                Image(systemName: "link")
                    .font(.title3)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.Palette.placeholder)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityHidden(true)
    }

    /// A document icon (an activity indicator while it downloads), the name, « PDF · 1,2 Mo », « Auteur · date »,
    /// « Déjà enregistré » at the end.
    private func fileRow(_ message: MessageDTO) -> some View {
        let selected = selection.contains(message.id)
        let name = message.file?.name ?? FileAttachment.defaultName
        let saved = message.mediaId.map { savedIds.contains($0) } ?? false
        let downloading = message.mediaId != nil && fileOpener.loadingId == message.mediaId
        return Button { tapped(message) } label: {
            HStack(spacing: Theme.Spacing.m) {
                if selecting { SelectionMark(isSelected: selected, onPhoto: false) }
                Group {
                    if downloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "doc.fill").font(.title2).foregroundStyle(Theme.Palette.accent)
                    }
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text(verbatim: name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    if let file = message.file {
                        Text(verbatim: FileAttachment.detail(name: file.name, size: file.size))
                            .font(.caption)
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                    Text(verbatim: byline(message))
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                Spacer(minLength: 0)
                if saved { SavedBadge(label: SavePhotos.savedFileLabel) }
            }
            .frame(minHeight: Theme.Size.minTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .linkCursor()
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("shared.file")
    }

    /// « Léa · Hier », « Toi · 28/09/2026 ».
    private func byline(_ message: MessageDTO) -> String {
        let author = message.authorId == live.me ? "Toi" : names[message.authorId] ?? "?"
        return SharedMedia.byline(author: author, date: message.createdAt)
    }

    /// VoiceOver: « Photo », « GIF », « Vidéo, 0:42 ».
    private static func mediaLabel(_ message: MessageDTO, video: VideoDTO?, animated: Bool) -> String {
        if let video { return "Vidéo, \(VideoMessage.duration(ms: video.durationMs))" }
        if message.kind == "video" { return "Vidéo" }
        return animated ? GifText.badge : "Photo"
    }

    // MARK: Selection

    private var selectionBar: some View {
        HStack(spacing: Theme.Spacing.m) {
            Text(verbatim: barText)
                .font(.subheadline)
                .foregroundStyle(Theme.Palette.secondaryText)
                .accessibilityIdentifier("shared.selectionText")
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            Button(tab == .links ? "Copier" : "Enregistrer") { act() }
                .disabled(selection.isEmpty || busy)
                .accessibilityIdentifier(tab == .links ? "shared.copy" : "shared.save")
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.s)
        .frame(minHeight: Theme.Size.minTapTarget)
        .background(.bar)
    }

    /// « n sélectionné(s) »; on the Mac, what « Enregistrer » or « Copier » just did, until the next tap.
    private var barText: String {
        #if os(macOS)
        if let feedback { return feedback }
        #endif
        return SharedMedia.selectionText(selection.count)
    }

    private func tapped(_ message: MessageDTO) {
        if selecting {
            if selection.contains(message.id) { selection.remove(message.id) } else { selection.insert(message.id) }
            feedback = nil
            return
        }
        switch tab {
        case .media:
            guard let mediaId = message.mediaId else { return }
            if message.kind == "video" {
                viewerVideo = SharedVideo(id: mediaId)
            } else {
                viewerPhoto = SharedPhoto(id: mediaId, date: message.createdAt, image: message.image)
            }
        case .links:
            if let url = SharedMedia.link(of: message) { openURL(url) }
        case .files:
            guard let mediaId = message.mediaId else { return }
            fileOpener.open(mediaId: mediaId, name: message.file?.name ?? FileAttachment.defaultName)
        }
    }

    /// « Enregistrer » (photos, files) or « Copier » (links), in the list's order.
    private func act() {
        let chosen = (lists[tab]?.messages ?? []).filter { selection.contains($0.id) }
        guard !chosen.isEmpty else { return }
        switch tab {
        case .links: copyLinks(chosen)
        case .media: Task { await savePhotos(chosen) }
        case .files: Task { await saveFiles(chosen) }
        }
    }

    /// The selection is cleared and the result said: a banner on the iPhone, which leaves the selection; the bar's
    /// text on the Mac, until the next tap.
    private func finish(_ text: String) {
        selection = []
        feedback = text
        #if os(iOS)
        selecting = false
        #endif
    }

    /// The addresses, one per line.
    private func copyLinks(_ messages: [MessageDTO]) {
        let urls = messages.compactMap { SharedMedia.link(of: $0)?.absoluteString }
        guard !urls.isEmpty else { return }
        Pasteboard.copy(urls.joined(separator: "\n"))
        finish(SharedMedia.copiedText(urls.count))
    }

    /// The iPhone: to Photos, one after another, after one permission request. The Mac: one folder chosen once.
    /// Each photo saved is marked « Déjà enregistrée ». Videos go the same way (downloaded to a file first).
    private func savePhotos(_ messages: [MessageDTO]) async {
        guard let baseURL = mediaBaseURL else { return }
        let photos = messages.filter { $0.mediaId != nil }
        busy = true
        defer { busy = false }
        #if os(iOS)
        guard await PhotoSaver.requestAddAccess() else {
            error = UserFacingError.message(for: SavedPhotoError.photosAccessDenied)
            return
        }
        var saved = 0
        for message in photos {
            guard let mediaId = message.mediaId else { continue }
            let mime = message.image?.mime
            do {
                if message.kind == "video" {
                    try await VideoSaver.saveToPhotos(mediaId: mediaId, baseURL: baseURL, token: live.tokens.token())
                } else {
                    try await PhotoSaver.saveToPhotos(mediaId: mediaId,
                                                      fileName: SavedPhoto.fileName(for: message.createdAt, mime: mime),
                                                      mime: mime, baseURL: baseURL)
                }
                live.markSaved(mediaId: mediaId)
                saved += 1
            } catch {}
        }
        finish(SharedMedia.savedText(.media, saved: saved, total: photos.count,
                                     videos: photos.filter { $0.kind == "video" }.count))
        #else
        guard let folder = await Self.chooseFolder() else { return }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        var saved = 0
        for message in photos {
            guard let mediaId = message.mediaId else { continue }
            do {
                if message.kind == "video" {
                    let file = try await VideoSaver.download(mediaId: mediaId, baseURL: baseURL, token: live.tokens.token())
                    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                    // Off the main thread: up to 100 MB copied when the folder is on another volume (#357).
                    try await VideoSaver.place(file, in: folder, named: VideoSaver.fileName)
                } else {
                    let data = try await PhotoSaver.data(mediaId: mediaId, baseURL: baseURL)
                    try Self.write(named: SavedPhoto.fileName(for: message.createdAt, mime: message.image?.mime), in: folder) {
                        try data.write(to: $0, options: .withoutOverwriting)
                    }
                }
                live.markSaved(mediaId: mediaId)
                saved += 1
            } catch {}
        }
        finish(SharedMedia.savedText(.media, saved: saved, total: photos.count,
                                     videos: photos.filter { $0.kind == "video" }.count))
        #endif
    }

    /// Downloaded like the bubble's files (cached), then: the iPhone's « Enregistrer dans Fichiers » for all of them,
    /// the Mac's folder chosen once, under their own names. Each file saved is marked « Déjà enregistré ».
    private func saveFiles(_ messages: [MessageDTO]) async {
        let files = messages.filter { $0.mediaId != nil }
        let baseURL = live.serverURL
        let token = live.tokens.token()
        busy = true
        defer { busy = false }
        #if os(iOS)
        var mediaIds: [String] = []
        var urls: [URL] = []
        for message in files {
            guard let mediaId = message.mediaId else { continue }
            if let url = try? await FileDownload.load(mediaId: mediaId, name: message.file?.name ?? FileAttachment.defaultName,
                                                      baseURL: baseURL, token: token, cache: FileDownload.cache(for: baseURL)) {
                mediaIds.append(mediaId)
                urls.append(url)
            }
        }
        guard !urls.isEmpty else {
            error = "Impossible de récupérer les fichiers. Vérifie ta connexion."
            return
        }
        export = FileExport(mediaIds: mediaIds, urls: urls, total: files.count)
        #else
        guard let folder = await Self.chooseFolder() else { return }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        var saved = 0
        for message in files {
            guard let mediaId = message.mediaId else { continue }
            do {
                let file = try await FileDownload.load(mediaId: mediaId, name: message.file?.name ?? FileAttachment.defaultName,
                                                       baseURL: baseURL, token: token, cache: FileDownload.cache(for: baseURL))
                try Self.write(named: file.lastPathComponent, in: folder) {
                    try FileManager.default.copyItem(at: file, to: $0)
                }
                live.markSaved(mediaId: mediaId)
                saved += 1
            } catch {}
        }
        finish(SharedMedia.savedText(.files, saved: saved, total: files.count))
        #endif
    }

    #if os(iOS)
    /// « Enregistrer dans Fichiers » closed: the files that went somewhere are marked; cancelled, nothing is said.
    private func finishExport(_ export: FileExport, exported: Bool) {
        self.export = nil
        guard exported else { return }
        for mediaId in export.mediaIds { live.markSaved(mediaId: mediaId) }
        finish(SharedMedia.savedText(.files, saved: export.urls.count, total: export.total))
    }
    #else
    /// The folder for the whole selection; nil when cancelled.
    @MainActor private static func chooseFolder() async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Enregistrer"
        panel.message = "Choisis le dossier où enregistrer la sélection."
        guard await panel.begin() == .OK else { return nil }
        return panel.url
    }

    /// Writes into `folder` under `name`, or `name-2`, `name-3`… when a file already has it (several photos of the
    /// same second, two files of one name).
    private static func write(named name: String, in folder: URL, _ write: (URL) throws -> Void) throws {
        let unique = SharedMedia.uniqueFileName(name) { candidate in
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path)
        }
        try write(folder.appendingPathComponent(unique))
    }
    #endif

    // MARK: Loading

    /// The end of the list shows: the next page.
    private func reached(_ message: MessageDTO) {
        guard message.id == lists[tab]?.messages.last?.id else { return }
        load(tab)
    }

    private func retry() {
        lists[tab]?.retry()
        load(tab)
    }

    /// The next page of `tab`, unless one is under way or the end was reached. Not tied to the tab being shown: a
    /// page asked for keeps coming when another tab is chosen.
    private func load(_ tab: SharedTab) {
        var list = lists[tab] ?? SharedMedia.List()
        guard list.canLoadMore else { return }
        list.startLoading()
        lists[tab] = list
        let before = list.nextBefore
        Task {
            do {
                let page = try await live.sharedPage(conversationId: conversationId, tab: tab, before: before)
                await addNames(of: page.messages)
                lists[tab, default: SharedMedia.List()].append(page)
                // A page of « Liens » cut short by the server (`next_before` but fewer messages): its end may already
                // show, and nothing would ask again. The next one at once.
                if page.nextBefore != nil, page.messages.count < SharedMedia.pageSize { load(tab) }
            } catch {
                lists[tab, default: SharedMedia.List()].fail(UserFacingError.message(for: error))
            }
        }
    }

    /// The authors' names from the local store; someone who left the group keeps theirs.
    private func addNames(of page: [MessageDTO]) async {
        let ids = Array(Set(page.map(\.authorId)).subtracting(names.keys))
        guard !ids.isEmpty else { return }
        let users = (try? await live.store.reader.read { db in try UserRecord.fetchAll(db, keys: ids) }) ?? []
        for user in users { names[user.id] = user.displayName }
    }
}

/// The video open in the player.
private struct SharedVideo: Identifiable {
    let id: String
}

/// The photo open in the viewer.
private struct SharedPhoto: Identifiable {
    let id: String
    let date: Date
    /// A GIF plays in the viewer and is saved as is (#13).
    let image: ImageDTO?
}

/// The selection's check: a filled circle when selected, an empty ring otherwise. On a thumbnail, drawn white over a
/// dark disc so it reads on any photo.
private struct SelectionMark: View {
    let isSelected: Bool
    let onPhoto: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 22))
            .foregroundStyle(isSelected ? Theme.Palette.primary : (onPhoto ? Color.white : Theme.Palette.secondaryText))
            .background {
                if onPhoto { Circle().fill(isSelected ? Color.white : Color.black.opacity(0.25)).padding(2) }
            }
            .accessibilityHidden(true)
    }
}

/// Quick Look on a downloaded file, and the opener's errors in the screen's alert (as in the conversation).
private struct SharedFileOpening: ViewModifier {
    @Bindable var opener: FileOpener
    let onError: (String) -> Void

    func body(content: Content) -> some View {
        content
            .quickLookPreview($opener.previewURL)
            .onChange(of: opener.error) { _, message in
                guard let message else { return }
                onError(message)
                opener.error = nil
            }
    }
}

#if os(iOS)
/// The selected files, downloaded, waiting for « Enregistrer dans Fichiers ».
private struct FileExport: Identifiable {
    let id = UUID()
    let mediaIds: [String]
    let urls: [URL]
    /// Files selected, some of which may not have downloaded.
    let total: Int
}

/// « Enregistrer dans Fichiers » for several files at once: the system's exporter, which copies them (the downloads
/// stay in the caches).
private struct FileExportPicker: UIViewControllerRepresentable {
    let urls: [URL]
    /// true once the files went somewhere, false when cancelled.
    let onDone: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onDone: (Bool) -> Void

        init(onDone: @escaping (Bool) -> Void) { self.onDone = onDone }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onDone(true)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onDone(false)
        }
    }
}
#endif

#Preview("Médias, liens et fichiers") {
    NavigationStack { SharedMediaView(conversationId: "famille") }.environment(PreviewData.session())
}

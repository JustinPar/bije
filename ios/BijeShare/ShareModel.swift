import BijeKit
import Foundation
import Observation

/// The sheet « Envoyer à… » of the share extension (spec `2026-10-16-share-to-bije-design.md`).
@MainActor
@Observable
final class ShareModel {
    enum Phase: Equatable {
        case loading
        /// No token in the Keychain, or no list left by the app: « Connecte-toi dans Bije pour partager. »
        case signedOut
        case ready
    }

    private(set) var phase: Phase = .loading
    private(set) var content = SharedContent()
    private(set) var targets: ShareTargets?
    var text = ""
    var query = ""
    var selected: String?
    private(set) var sending = false
    /// Upload fraction of the attachment being sent, nil between uploads (and while a video is compressed).
    private(set) var progress: Double?
    /// Why the last send stopped; cleared by the next one.
    private(set) var error: String?
    /// A send stopped part way (or its last answer was lost): the conversation and the text are kept as
    /// they were, so « Envoyer » resumes the same share there, and the rest never leaves elsewhere.
    private(set) var resumesOnly = false

    let tokens: TokenStore
    private let context: () -> NSExtensionContext?
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Shared-\(UUID().uuidString)", isDirectory: true)
    /// Kept across attempts: it knows what already left.
    private var sender: ShareSender?

    init(context: @escaping () -> NSExtensionContext?) {
        self.context = context
        #if DEBUG && os(macOS)
        // Where a Debug Mac app keeps it (AppServices); without the App Group, no session.
        tokens = ShareTargets.containerURL.map { DevFileTokenStore(directory: $0) as TokenStore } ?? InMemoryTokenStore()
        #else
        tokens = KeychainTokenStore(accessGroup: Bundle.main.object(forInfoDictionaryKey: "BijeKeychainGroup") as? String)
        #endif
    }

    func load() {
        guard phase == .loading else { return }
        let items = context()?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task {
            let read = await ShareIntake.read(items, into: folder)
            content = read
            text = ShareText.initial(texts: read.texts, urls: read.urls)
            let targets = ShareTargets.defaultURL.flatMap(ShareTargets.read(from:))
            self.targets = targets
            phase = targets != nil && tokens.token() != nil ? .ready : .signedOut
        }
    }

    /// Most recent first; filtered by name, case and accents ignored.
    var conversations: [ShareTargets.Conversation] {
        let all = targets?.conversations ?? []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? all : all.filter { ConversationSearch.matches($0.title, query: trimmed) }
    }

    var refusal: String? { SharePlan.refusal(text: text, attachments: content.items.map(\.attachment)) }

    /// The error of the last send, else the refusal, else the note about unreadable attachments.
    var message: (text: String, isProblem: Bool)? {
        if let problem = error ?? refusal { return (text: problem, isProblem: true) }
        return ShareIntake.skippedNote(content.skipped).map { (text: $0, isProblem: false) }
    }

    var canSend: Bool {
        phase == .ready && !sending && selected != nil && refusal == nil
            && !SharePlan.messages(text: text, attachmentCount: content.items.count).isEmpty
    }

    /// The chosen conversation's name, for « Envoyer à Léa ».
    var selectedTitle: String? {
        targets?.conversations.first { $0.id == selected }?.title
    }

    func toggle(_ conversationId: String) {
        guard !resumesOnly else { return }
        selected = selected == conversationId ? nil : conversationId
    }

    func send() {
        guard canSend, let conversationId = selected, let targets else { return }
        sending = true
        error = nil
        // A shared video is compressed in the sheet's folder: whatever happens, it goes with it (`cleanUp`).
        let sender = sender ?? ShareSender(api: HTTPAPIClient(baseURL: targets.serverURL, tokens: tokens),
                                           videoDirectory: folder.appendingPathComponent("Videos", isDirectory: true))
        self.sender = sender
        let text = text
        let items = content.items
        Task {
            do {
                try await sender.send(text: text, items: items, to: conversationId) { fraction in
                    Task { @MainActor in self.progress = fraction < 1 ? fraction : nil }
                }
                finish()
            } catch {
                self.error = UserFacingError.message(for: error)
                resumesOnly = true
                progress = nil
                sending = false
            }
        }
    }

    func cancel() {
        cleanUp()
        context()?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }

    private func finish() {
        cleanUp()
        context()?.completeRequest(returningItems: nil)
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }
}

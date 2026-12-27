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
    /// Every account's conversations, in one list (multi-server spec): the account follows the conversation chosen.
    private(set) var rows: [Row] = []
    /// With two accounts or more, each row shows its server's badge.
    private(set) var several = false
    var text = ""
    var query = ""
    /// The chosen row's `id` (account and conversation).
    var selected: String?
    private(set) var sending = false
    /// Upload fraction of the attachment being sent, nil between uploads (and while a video is compressed).
    private(set) var progress: Double?
    /// Why the last send stopped; cleared by the next one.
    private(set) var error: String?
    /// A send stopped part way (or its last answer was lost): the conversation and the text are kept as
    /// they were, so « Envoyer » resumes the same share there, and the rest never leaves elsewhere.
    private(set) var resumesOnly = false

    /// A conversation of one account.
    struct Row: Identifiable {
        let accountId: String
        let conversation: ShareTargets.Conversation
        let serverURL: URL
        let tokens: TokenStore
        let badge: ServerBadge?
        var id: String { accountId + "\u{1F}" + conversation.id }
    }

    private let context: () -> NSExtensionContext?
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Shared-\(UUID().uuidString)", isDirectory: true)
    /// Kept across attempts: it knows what already left (one account's, the one of the conversation chosen).
    private var sender: ShareSender?

    init(context: @escaping () -> NSExtensionContext?) {
        self.context = context
    }

    /// An account's token, where the app keeps it (`AppServices`).
    private static func tokens(for accountId: String) -> TokenStore {
        #if DEBUG && os(macOS)
        // Where a Debug Mac app keeps it; without the App Group, no session.
        return ShareTargets.containerURL.map {
            DevFileTokenStore(directory: $0, fileName: DevFileTokenStore.fileName(for: accountId)) as TokenStore
        } ?? InMemoryTokenStore()
        #else
        return KeychainTokenStore(account: Account.tokenKey(for: accountId),
                                  accessGroup: Bundle.main.object(forInfoDictionaryKey: "BijeKeychainGroup") as? String)
        #endif
    }

    func load() {
        guard phase == .loading else { return }
        let items = context()?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task {
            let read = await ShareIntake.read(items, into: folder)
            content = read
            text = ShareText.initial(texts: read.texts, urls: read.urls)
            rows = Self.readRows()
            phase = rows.isEmpty && !Self.hasAnySession() ? .signedOut : .ready
            #if os(iOS)
            await applySuggestion()
            #endif
        }
    }

    #if os(iOS)
    /// « Léa » tapped in the system's share sheet: the sheet opens with her conversation chosen, first in the list. The
    /// iPhone only: macOS offers no conversation in its share menu.
    private func applySuggestion() async {
        let suggested = ShareSuggestions.conversationId(of: context())
        let opening = ShareSuggestions.opening(rows, on: suggested, conversationId: { $0.conversation.id })
        rows = opening.rows
        selected = opening.selected?.id
        // Logged out or left since: iOS must not offer it any more.
        if phase == .signedOut {
            await ShareSuggestions.forgetAll()
        } else if let suggested, opening.selected == nil {
            await ShareSuggestions.forget([suggested])
        }
    }
    #endif

    /// The accounts the app listed (`Accounts.json`), else the single account of an older app; each with the list it
    /// left and its token. Merged by activity, like the app's list.
    private static func readRows() -> [Row] {
        let accounts = ShareTargets.containerURL.flatMap { AccountsStore(directory: $0).load()?.accounts }
            ?? [Account(id: Account.mainId, serverURL: URL(string: "https://bije.invalid")!, userId: "")]
        let badges = ServerBadges.resolve(accounts)
        var all: [(order: Int, row: Row)] = []
        for account in accounts {
            let accountTokens = Self.tokens(for: account.id)
            guard accountTokens.token() != nil, let url = ShareTargets.url(for: account.id),
                  let targets = ShareTargets.read(from: url) else { continue }
            for conversation in targets.conversations {
                let row = Row(accountId: account.id, conversation: conversation, serverURL: targets.serverURL,
                              tokens: accountTokens, badge: accounts.count >= 2 ? badges[account.id] : nil)
                all.append((order: all.count, row: row))
            }
        }
        return all.sorted { lhs, rhs in
            let left = lhs.row.conversation.lastActivity ?? .distantPast
            let right = rhs.row.conversation.lastActivity ?? .distantPast
            return left != right ? left > right : lhs.order < rhs.order
        }.map { $0.row }
    }

    private static func hasAnySession() -> Bool {
        let accounts = ShareTargets.containerURL.flatMap { AccountsStore(directory: $0).load()?.accounts } ?? []
        return accounts.contains { Self.tokens(for: $0.id).token() != nil }
    }

    /// Most recent first, after the one tapped in the system's share sheet; filtered by name, case and accents ignored.
    var conversations: [Row] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? rows : rows.filter { ConversationSearch.matches($0.conversation.title, query: trimmed) }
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
        rows.first { $0.id == selected }?.conversation.title
    }

    func toggle(_ rowId: String) {
        guard !resumesOnly else { return }
        selected = selected == rowId ? nil : rowId
    }

    func send() {
        guard canSend, let row = rows.first(where: { $0.id == selected }) else { return }
        let conversationId = row.conversation.id
        sending = true
        error = nil
        // A shared video is compressed in the sheet's folder: whatever happens, it goes with it (`cleanUp`).
        let sender = sender ?? ShareSender(api: HTTPAPIClient(baseURL: row.serverURL, tokens: row.tokens),
                                           videoDirectory: folder.appendingPathComponent("Videos", isDirectory: true))
        self.sender = sender
        let text = text
        let items = content.items
        #if os(iOS)
        let (conversation, serverURL, tokens) = (row.conversation, row.serverURL, row.tokens)
        #endif
        Task {
            do {
                #if os(iOS)
                // Fetched during the send: the sheet does not wait for it after.
                async let image = ShareSuggestions.image(for: conversation, serverURL: serverURL, tokens: tokens)
                #endif
                try await sender.send(text: text, items: items, to: conversationId) { fraction in
                    Task { @MainActor in self.progress = fraction < 1 ? fraction : nil }
                }
                #if os(iOS)
                // Before the sheet closes: iOS may stop the extension right after.
                await ShareSuggestions.donate(conversation, image: await image)
                #endif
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

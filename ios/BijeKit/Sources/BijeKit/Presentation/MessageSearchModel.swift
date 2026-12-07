import Foundation
import Observation

/// A page of results: the query (already `MessageSearch.query`), and the previous page's `next_before` (nil first).
public typealias MessageSearchLoader = @Sendable (_ query: String, _ before: String?) async throws -> SearchPageDTO

/// What the server answers in the search, remembered for the rest of the session (`LiveSession.searchAvailability`):
/// a 404 from `GET /search/messages` or from `POST /search/ask` is not asked again at each key, and the « Demander à
/// l'IA » row does not come back.
@Observable
public final class SearchAvailability {
    /// `GET /search/messages` (#31).
    public private(set) var messagesSupported = true
    /// `POST /search/ask`.
    public private(set) var askAISupported = true

    public init() {}

    public func markMessagesUnsupported() {
        messagesSupported = false
    }

    public func markAskAIUnsupported() {
        askAISupported = false
    }
}

/// One message search (#31): the conversation list's (every conversation) or one conversation's. From 2 characters, a
/// request 300 ms after the last key; a newer query drops the answer under way. The next page when the list reaches its
/// end. In a conversation, the result shown and the ↑ ↓ that move to the next one, loading a page when needed; with
/// its Bijoux' discussions searched too (spec 2026-11-20-conversation-bijoux-design.md), ↑ ↓ and « 3 sur 12 » skip
/// their results.
@MainActor
@Observable
public final class MessageSearchModel {
    /// What is searched (`MessageSearch.query`), "" below 2 characters.
    public private(set) var query = ""
    public private(set) var results = MessageSearch.Results()
    /// The result the conversation went to, an index of `results.messages` (0 = the newest).
    public private(set) var selected: Int?
    /// Bumped each time a result is chosen (a tap, ↑, ↓), even the same one again: the conversation goes to it.
    public private(set) var selectionRequest = 0

    private let debounce: Duration
    /// The conversation searched, when the results may come from elsewhere too (its Bijoux' discussions): ↑ ↓ and the
    /// position count only its own. nil: every result counts.
    private let conversationId: String?
    /// A 404 seen once (here or elsewhere in the session): nothing is asked any more, the search is `unavailable` at once.
    private let availability: SearchAvailability?
    private let load: MessageSearchLoader
    private var generation = 0
    private var task: Task<Void, Never>?
    private var moreTask: Task<Void, Never>?
    /// ↑ on the last result loaded: the first result of the next page once it is there.
    private var olderPending = false

    public init(debounce: Duration = MessageSearch.debounce, availability: SearchAvailability? = nil,
                conversationId: String? = nil, load: @escaping MessageSearchLoader) {
        self.debounce = debounce
        self.conversationId = conversationId
        self.availability = availability
        self.load = load
    }

    public var phase: MessageSearch.Phase { query.isEmpty ? .idle : results.phase }

    public var selectedMessage: MessageDTO? {
        guard let selected, results.messages.indices.contains(selected) else { return nil }
        return results.messages[selected]
    }

    /// A key typed in the field. The same query once trimmed asks nothing again.
    public func search(_ text: String) {
        let normalized = MessageSearch.query(text) ?? ""
        guard normalized != query else { return }
        restart(query: normalized, wait: true)
    }

    /// The list reached its end: the next page, if there is one and nothing is under way.
    public func loadMore() {
        guard !query.isEmpty, !results.messages.isEmpty, results.canLoadMore else { return }
        results.startLoading()
        let mine = generation
        let query = query
        let before = results.nextBefore
        let load = load
        moreTask = Task { [weak self] in
            let result: Result<SearchPageDTO, Error>
            do { result = .success(try await load(query, before)) } catch { result = .failure(error) }
            guard !Task.isCancelled, let self, mine == self.generation else { return }
            switch result {
            case .success(let page):
                self.results.append(page)
                self.continueOlder()
            case .failure(let error):
                self.fail(error)
                self.olderPending = false
            }
        }
    }

    /// « Réessayer »: the first page at once, or the next one.
    public func retry() {
        guard !query.isEmpty, results.failure != nil else { return }
        if results.messages.isEmpty {
            restart(query: query, wait: false)
        } else {
            results.retry()
            loadMore()
        }
    }

    // MARK: In a conversation

    /// A result touched in the list.
    public func select(_ index: Int) {
        guard results.messages.indices.contains(index) else { return }
        olderPending = false
        selected = index
        selectionRequest += 1
    }

    /// ↑ « Plus ancien »: there is an older result, loaded or still to load.
    public var canGoOlder: Bool {
        guard let selected, !olderPending else { return false }
        return olderIndex(than: selected) != nil || (results.hasMore && !results.isLoading)
    }

    /// ↓ « Plus récent ».
    public var canGoNewer: Bool {
        guard let selected else { return false }
        return newerIndex(than: selected) != nil
    }

    /// The next result of the list, its page loaded first when needed (then shown once it is there).
    public func older() {
        guard let selected, canGoOlder else { return }
        if let next = olderIndex(than: selected) {
            select(next)
            return
        }
        olderPending = true
        if results.failure != nil { results.retry() }
        loadMore()
    }

    public func newer() {
        guard let selected, let previous = newerIndex(than: selected) else { return }
        select(previous)
    }

    /// « 3 sur 12 », « 3 sur 12+ » while pages remain, counting the conversation's own results only; nil before a
    /// result is chosen.
    public var positionText: String? {
        guard let selected else { return nil }
        return MessageSearch.position(of: selected, in: results.messages, conversationId: conversationId,
                                      more: results.hasMore)
    }

    private func olderIndex(than index: Int) -> Int? {
        MessageSearch.older(than: index, in: results.messages, conversationId: conversationId)
    }

    private func newerIndex(than index: Int) -> Int? {
        MessageSearch.newer(than: index, in: results.messages, conversationId: conversationId)
    }

    /// Waits for the requests under way, and for any that replaced them meanwhile (tests).
    public func settle() async {
        var seen = -1
        while seen != generation || results.isLoading {
            seen = generation
            await task?.value
            await moreTask?.value
            if results.isLoading, task == nil, moreTask == nil { return }
        }
    }

    // MARK: Requests

    /// A 404 is remembered for the session.
    private func fail(_ error: Error) {
        let failure = MessageSearch.failure(for: error)
        if failure == .unavailable { availability?.markMessagesUnsupported() }
        results.fail(failure)
    }

    private func continueOlder() {
        guard olderPending, let selected else { return }
        if let next = olderIndex(than: selected) {
            select(next)
        } else if results.canLoadMore {
            loadMore()
        } else {
            olderPending = false
        }
    }

    private func restart(query: String, wait: Bool) {
        task?.cancel()
        moreTask?.cancel()
        task = nil
        moreTask = nil
        generation += 1
        self.query = query
        results = MessageSearch.Results()
        selected = nil
        olderPending = false
        guard !query.isEmpty else { return }
        if availability?.messagesSupported == false {
            results.fail(.unavailable)
            return
        }
        results.startLoading()
        let mine = generation
        let debounce = debounce
        let load = load
        task = Task { [weak self] in
            if wait {
                do { try await Task.sleep(for: debounce) } catch { return }
            }
            let result: Result<SearchPageDTO, Error>
            do { result = .success(try await load(query, nil)) } catch { result = .failure(error) }
            guard !Task.isCancelled, let self, mine == self.generation else { return }
            switch result {
            case .success(let page): self.results.append(page)
            case .failure(let error): self.fail(error)
            }
        }
    }
}

import Foundation
import Observation

/// The on-device model behind reply suggestions: the instructions and the prompt in, the raw reply out.
public protocol ReplySuggester: Sendable {
    func suggest(instructions: String, prompt: String) async throws -> String
}

/// Rules of the local reply suggestion: which message to answer, the prompt, and the cleaning of the reply.
public enum ReplySuggestion {
    /// The context lines before the message to answer: few, because the 3B on-device model loses track of the
    /// message to answer in a long context and copies earlier lines (observed 2026-10-19).
    public static let maxContextLines = 7
    public static let maxReplyLength = 120
    public static let maxBodyLength = 500

    /// One message as the rules see it.
    public struct Line: Equatable, Sendable {
        public var id: String
        public var authorName: String
        public var authorKind: String
        public var isMine: Bool
        public var kind: String
        public var body: String
        public var isDeleted: Bool

        public init(id: String, authorName: String, authorKind: String, isMine: Bool, kind: String, body: String,
                    isDeleted: Bool) {
            self.id = id
            self.authorName = authorName
            self.authorKind = authorKind
            self.isMine = isMine
            self.kind = kind
            self.body = body
            self.isDeleted = isDeleted
        }

        public init(row: MessageRow, me: String) {
            self.init(id: row.id, authorName: row.author == nil ? "" : row.authorName.text, authorKind: row.author?.kind ?? "",
                      isMine: row.isMine || row.message.authorId == me, kind: row.message.kind,
                      body: row.message.body, isDeleted: row.message.isDeleted)
        }

        /// The message kinds the model may read: a poll, a voice message or any unknown kind is skipped.
        static let eligibleKinds: Set<String> = ["text", "image", "file", "video"]

        /// A line the model may read: a human or bot text, image, file or video (its caption), not deleted, not empty.
        var isEligible: Bool {
            ["human", "bot"].contains(authorKind) && Self.eligibleKinds.contains(kind) && !isDeleted
                && !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        fileprivate var rendered: String {
            let text = String(body.split(whereSeparator: \.isNewline).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines).prefix(ReplySuggestion.maxBodyLength))
            return "\(isMine ? "Moi" : authorName) : \(text)"
        }
    }

    /// The message to answer: the quoted one, else the last line when someone else wrote it. Nil when none.
    public static func anchor(lines: [Line], quoted: Line?) -> Line? {
        if let quoted { return quoted.isEligible ? quoted : nil }
        guard let last = lines.last, last.isEligible, !last.isMine else { return nil }
        return last
    }

    /// The model's instructions, given apart from the prompt.
    public static let instructions = """
        Tu aides « Moi » à répondre dans une messagerie. On te donne le contexte récent, puis le message auquel \
        répondre. Écris la réponse de « Moi » à CE message : une seule phrase courte (\(maxReplyLength) caractères \
        au plus), naturelle, dans la langue de la conversation, sans guillemets ni préfixe. Ne répète jamais un \
        message déjà écrit par « Moi ».
        """

    /// The message the prompt answers: the quoted one, else the last eligible line.
    private static func target(lines: [Line], quoted: Line?) -> Line? {
        quoted ?? lines.last(where: \.isEligible)
    }

    /// The last eligible lines before the message to answer, that message left out.
    public static func context(lines: [Line], quoted: Line?) -> [Line] {
        let target = target(lines: lines, quoted: quoted)
        return Array(lines.filter { $0.isEligible && $0.id != target?.id }.suffix(maxContextLines))
    }

    public static func prompt(title: String, lines: [Line], quoted: Line?) -> String {
        var text = ""
        let context = context(lines: lines, quoted: quoted)
        if !context.isEmpty {
            text = "Contexte (conversation « \(title) ») :\n"
                + context.map(\.rendered).joined(separator: "\n") + "\n\n"
        }
        text += "Message auquel répondre :"
        if let target = target(lines: lines, quoted: quoted) { text += "\n\(target.rendered)" }
        return text
    }

    /// The reply ready to show, or nil when empty, too long, a copy of the message it answers, or a copy of one
    /// of the `mine` bodies (the lines of « Moi » in the context).
    public static func clean(_ raw: String, last: Line, mine: [String]) -> String? {
        let edges = CharacterSet(charactersIn: "«»\"“”'")
        let blank = CharacterSet.whitespacesAndNewlines
        guard let first = raw.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: blank) }).first(where: { !$0.isEmpty }) else { return nil }
        var text = first
        for prefix in ["Moi :", "Moi\u{00A0}:", "Moi:"] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        text = text.trimmingCharacters(in: blank).trimmingCharacters(in: edges).trimmingCharacters(in: blank)
        guard !text.isEmpty, text.count <= maxReplyLength else { return nil }
        let normalized = { (s: String) in s.trimmingCharacters(in: blank).lowercased() }
        let reply = normalized(text)
        return ([last.body] + mine).contains { normalized($0) == reply } ? nil : text
    }
}

/// Holds the suggestion of each conversation (#217). One request per anchor message; a newer anchor, a typed
/// draft, or a dismissal drops the answer. Nothing is shown unless the draft is empty.
@MainActor
@Observable
public final class ReplySuggestionCenter {
    /// How long the model may take before the request is dropped silently.
    public nonisolated static let defaultTimeout = Duration.seconds(10)

    private struct State {
        var anchorId: String
        var text: String?
        var dismissed = false
        var asked = false
    }

    private let suggester: ReplySuggester
    private let timeout: Duration
    private var noAnchor: Set<String> = []
    private var states: [String: State] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var draftIsEmpty: [String: Bool] = [:]

    public init(suggester: ReplySuggester, timeout: Duration = ReplySuggestionCenter.defaultTimeout) {
        self.suggester = suggester
        self.timeout = timeout
    }

    public func update(conversationId: String, title: String, lines: [ReplySuggestion.Line],
                       quoted: ReplySuggestion.Line?, draftIsEmpty: Bool, enabled: Bool) {
        self.draftIsEmpty[conversationId] = draftIsEmpty
        guard enabled else {
            cancel(conversationId)
            states[conversationId] = nil
            noAnchor.remove(conversationId)
            return
        }
        guard let anchor = ReplySuggestion.anchor(lines: lines, quoted: quoted) else {
            // Rows may be briefly empty: keep the state (a dismissal stays), hide, and drop the pending request.
            if tasks[conversationId] != nil, var state = states[conversationId], state.text == nil {
                state.asked = false
                states[conversationId] = state
            }
            cancel(conversationId)
            noAnchor.insert(conversationId)
            return
        }
        noAnchor.remove(conversationId)
        if states[conversationId]?.anchorId != anchor.id {
            cancel(conversationId)
            states[conversationId] = State(anchorId: anchor.id)
        }
        guard var state = states[conversationId], !state.asked, !state.dismissed, draftIsEmpty else { return }
        state.asked = true
        states[conversationId] = state
        let prompt = ReplySuggestion.prompt(title: title, lines: lines, quoted: quoted)
        let mine = ReplySuggestion.context(lines: lines, quoted: quoted).filter(\.isMine).map(\.body)
        let suggester = suggester, timeout = timeout
        tasks[conversationId] = Task { [weak self] in
            let raw = try? await Self.ask(suggester, prompt: prompt, timeout: timeout)
            // Not cancelled: still this conversation's current request, done now.
            guard let self, !Task.isCancelled else { return }
            self.tasks[conversationId] = nil
            if let raw { self.finish(conversationId, anchor: anchor, mine: mine, raw: raw) }
        }
    }

    /// The conversation is left: its request under way is dropped, and asked again on return. A suggestion
    /// already shown and a dismissal stay.
    public func leave(conversationId: String) {
        if tasks[conversationId] != nil, var state = states[conversationId], state.text == nil {
            state.asked = false
            states[conversationId] = state
        }
        cancel(conversationId)
    }

    public func dismiss(conversationId: String) {
        guard var state = states[conversationId], !(state.dismissed && state.text == nil) else { return }
        state.dismissed = true
        state.text = nil
        states[conversationId] = state
    }

    public func text(for conversationId: String) -> String? {
        guard let state = states[conversationId], !state.dismissed, !noAnchor.contains(conversationId) else { return nil }
        return state.text
    }

    /// Waits for the requests under way (tests).
    public func settle() async {
        while let task = tasks.values.first(where: { !$0.isCancelled }) {
            await task.value
            tasks = tasks.filter { $0.value != task }
        }
    }

    private func cancel(_ conversationId: String) {
        tasks[conversationId]?.cancel()
        tasks[conversationId] = nil
    }

    private func finish(_ conversationId: String, anchor: ReplySuggestion.Line, mine: [String], raw: String) {
        // Only on the same anchor, with an empty draft.
        guard var state = states[conversationId], state.anchorId == anchor.id, draftIsEmpty[conversationId] == true,
              let text = ReplySuggestion.clean(raw, last: anchor, mine: mine) else { return }
        state.text = text
        states[conversationId] = state
    }

    /// Races the model against the timeout without waiting for the loser (a model may ignore cancellation).
    private nonisolated static func ask(_ suggester: ReplySuggester, prompt: String,
                                        timeout: Duration) async throws -> String {
        let race = Race()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                race.start(continuation)
                race.adopt(Task {
                    do { race.finish(.success(try await suggester.suggest(
                        instructions: ReplySuggestion.instructions, prompt: prompt))) } catch { race.finish(.failure(error)) }
                }, Task {
                    try? await Task.sleep(for: timeout)
                    race.finish(.failure(CancellationError()))
                })
            }
        } onCancel: {
            race.finish(.failure(CancellationError()))
        }
    }

    /// Resumes its continuation once, with the first outcome, and cancels both contenders.
    private final class Race: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<String, Error>?
        private var tasks: [Task<Void, Never>] = []
        private var done: Result<String, Error>?

        func start(_ continuation: CheckedContinuation<String, Error>) {
            lock.lock()
            if let done { lock.unlock(); continuation.resume(with: done); return }
            self.continuation = continuation
            lock.unlock()
        }

        func adopt(_ a: Task<Void, Never>, _ b: Task<Void, Never>) {
            lock.lock()
            let finished = done != nil
            tasks = [a, b]
            lock.unlock()
            if finished { a.cancel(); b.cancel() }
        }

        func finish(_ result: Result<String, Error>) {
            lock.lock()
            guard done == nil else { lock.unlock(); return }
            done = result
            let continuation = continuation
            self.continuation = nil
            let tasks = tasks
            lock.unlock()
            tasks.forEach { $0.cancel() }
            continuation?.resume(with: result)
        }
    }
}

import Foundation
import Observation

/// The answer to a question (`AskAI.question`), from every conversation or one: `LiveSession.askAI`.
public typealias AskAILoader = @Sendable (_ question: String) async throws -> AskAnswerDTO

/// « Demander à l'IA » of one search (the conversation list's or a conversation's): the row for the search's text, the
/// question asked when it is touched, then the card. A new text brings the row back; an answer awaited for the old
/// one is dropped. Nothing is asked on its own: only a touch asks.
@MainActor
@Observable
public final class AskAIModel {
    /// What the row would ask (`AskAI.question`), nil below 2 characters.
    public private(set) var question: String?
    public private(set) var card: AskAI.Card = .row

    private let availability: SearchAvailability
    private let load: AskAILoader
    private var generation = 0
    // Outside observation and isolation: `deinit` (nonisolated) cancels it.
    @ObservationIgnored nonisolated(unsafe) private var task: Task<Void, Never>?

    public init(availability: SearchAvailability, load: @escaping AskAILoader) {
        self.availability = availability
        self.load = load
    }

    /// The model dropped (the screen gone) with a question under way: its request stops too.
    deinit {
        task?.cancel()
    }

    /// The search's text changed: another question (once trimmed) brings the row back; emptied, the card is forgotten.
    public func update(_ text: String) {
        let question = AskAI.question(text)
        guard question != self.question else { return }
        self.question = question
        task?.cancel()
        task = nil
        generation += 1
        card = .row
    }

    /// The search closed, or the screen left: the question under way stops, its request too (the server takes one
    /// question at a time per person, a forgotten one would hold the next). A wait stopped brings the row back, to ask
    /// again on return.
    public func cancel() {
        task?.cancel()
        task = nil
        generation += 1
        if card == .loading { card = .row }
    }

    /// The row touched, or « Réessayer ».
    public func ask() {
        guard let question else { return }
        switch card {
        case .loading, .answer: return
        case .failed(let failure) where !failure.canRetry: return
        case .row, .failed: break
        }
        generation += 1
        card = .loading
        let mine = generation
        let load = load
        task = Task { [weak self] in
            let result: Result<AskAnswerDTO, Error>
            do { result = .success(try await load(question)) } catch { result = .failure(error) }
            guard let self, mine == self.generation else { return }
            switch result {
            case .success(let answer):
                self.card = .answer(answer)
            case .failure(let error):
                let failure = AskAI.failure(for: error)
                if failure == .notSupported { self.availability.markAskAIUnsupported() }
                self.card = .failed(failure)
            }
        }
    }

    /// The row from 2 characters, unless the server has no message search or no AI in it (a 404 of either, for the
    /// rest of the session). Once touched, the card stays until the text changes.
    public var isShown: Bool {
        guard question != nil else { return false }
        if card != .row { return true }
        return availability.askAISupported && availability.messagesSupported
    }

    /// The answer's sources, none before it.
    public var sources: [MessageDTO] {
        if case .answer(let answer) = card { return answer.sources }
        return []
    }

    /// Waits for the question under way (tests).
    public func settle() async {
        await task?.value
    }
}

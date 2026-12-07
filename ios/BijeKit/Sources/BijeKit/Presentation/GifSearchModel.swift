import Foundation
import Observation

/// The text sent to `GET /gifs/search` (#13): trimmed, at most 100 characters counted as the server counts
/// them (Unicode scalars, like the web's code points and Android's), so it never answers 400.
public enum GifQuery {
    public static let maxLength = 100

    public static func normalized(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: trimmed.unicodeScalars.prefix(maxLength))
        return String(scalars)
    }
}

public typealias GifLoader = @Sendable (_ query: String, _ page: Int) async throws -> GifPage

public enum GifSearchPhase: Equatable, Sendable {
    case loading, results, empty, unavailable
}

/// State of the GIF picker (#13). Trends without text; a search 400 ms after the last key; any newer request
/// cancels the one under way, and an outdated answer is dropped. Pages follow near the end of the grid.
@MainActor
@Observable
public final class GifSearchModel {
    public static let lastPage = 20
    /// The next page is asked for when one of the last `prefetch` items shows.
    public static let prefetch = 6

    public private(set) var items: [GifItem] = []
    public private(set) var phase: GifSearchPhase = .loading
    public private(set) var hasNext = false
    public private(set) var query = ""

    private let debounce: Duration
    private let load: GifLoader
    private var page = 0
    private var generation = 0
    private var task: Task<Void, Never>?
    private var moreTask: Task<Void, Never>?
    private var loadingMore = false

    public init(debounce: Duration = .milliseconds(400), load: @escaping GifLoader) {
        self.debounce = debounce
        self.load = load
    }

    /// The trends, at once (the sheet just opened).
    public func start() {
        restart(query: "", wait: false)
    }

    /// A key typed in the field.
    public func search(_ text: String) {
        let normalized = GifQuery.normalized(text)
        guard normalized != query else { return }
        restart(query: normalized, wait: true)
    }

    public func loadMore(after item: GifItem) {
        guard phase == .results, hasNext, !loadingMore, page < Self.lastPage,
              let index = items.firstIndex(of: item), index >= items.count - Self.prefetch else { return }
        loadingMore = true
        let mine = generation
        let next = page + 1
        let query = query
        let load = load
        moreTask = Task { [weak self] in
            let result: Result<GifPage, Error>
            do { result = .success(try await load(query, next)) } catch { result = .failure(error) }
            guard let self, mine == self.generation else { return }
            self.loadingMore = false
            switch result {
            case .success(let more):
                self.items += Self.unique(more.items, excluding: Set(self.items.map(\.id)))
                self.page = next
                self.hasNext = more.hasNext
            case .failure:
                self.hasNext = false
            }
        }
    }

    /// The server may repeat a GIF across pages (or within one): each id shows once, in order (the grid's ids are unique).
    private static func unique(_ items: [GifItem], excluding known: Set<String>) -> [GifItem] {
        var seen = known
        return items.filter { seen.insert($0.id).inserted }
    }

    /// Waits for the request under way, and for any that replaced it meanwhile (tests).
    public func settle() async {
        var seen = -1
        while seen != generation || loadingMore {
            seen = generation
            await task?.value
            await moreTask?.value
        }
    }

    private func restart(query: String, wait: Bool) {
        task?.cancel()
        moreTask?.cancel()
        generation += 1
        loadingMore = false
        hasNext = false
        self.query = query
        phase = .loading
        let mine = generation
        let debounce = debounce
        let load = load
        task = Task { [weak self] in
            if wait {
                do { try await Task.sleep(for: debounce) } catch { return }
            }
            let result: Result<GifPage, Error>
            do { result = .success(try await load(query, 1)) } catch { result = .failure(error) }
            guard !Task.isCancelled, let self, mine == self.generation else { return }
            switch result {
            case .success(let first):
                self.items = Self.unique(first.items, excluding: [])
                self.page = 1
                self.hasNext = first.hasNext
                self.phase = self.items.isEmpty ? .empty : .results
            case .failure:
                self.items = []
                self.hasNext = false
                self.phase = .unavailable
            }
        }
    }
}

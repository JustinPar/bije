import Foundation

/// Runs `work` against a deadline and calls `completion` exactly once: with the work's result,
/// or with `fallback` when `timeout` passes first (the work is then cancelled and its late
/// result ignored). Used for the silent-push handler, which iOS gives about 30 s.
///
/// Two unstructured tasks rather than a task group: a group only returns once every child has
/// ended, so a sync that ignores cancellation would still hold the completion past the deadline.
@MainActor
public enum Deadline {
    public static func race<T>(timeout: Duration, fallback: T,
                               work: @escaping @MainActor () async -> T,
                               completion: @escaping @MainActor (T) -> Void) {
        let once = Once(completion)
        let worker = Task { @MainActor in once.finish(await work()) }
        let timer = Task { @MainActor in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            worker.cancel()
            once.finish(fallback)
        }
        once.onFinish = { timer.cancel() }
    }

    @MainActor
    private final class Once<T> {
        private var completion: ((T) -> Void)?
        var onFinish: () -> Void = {}

        init(_ completion: @escaping (T) -> Void) {
            self.completion = completion
        }

        func finish(_ value: T) {
            guard let completion else { return }
            self.completion = nil
            completion(value)
            onFinish()
        }
    }
}

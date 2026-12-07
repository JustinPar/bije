import BijeKit
import XCTest

@MainActor
final class DeadlineTests: XCTestCase {
    func testWorkFinishingFirstCompletesOnceWithItsResult() async {
        var results: [String] = []
        Deadline.race(timeout: .milliseconds(300), fallback: "timeout", work: { "done" }) { results.append($0) }
        await waitUntil("work result") { results == ["done"] }
        try? await Task.sleep(for: .milliseconds(400))   // past the deadline: no second call
        XCTAssertEqual(results, ["done"])
    }

    func testDeadlineFiresFirstAndTheLateWorkIsIgnored() async {
        var results: [String] = []
        var workCancelled = false
        Deadline.race(timeout: .milliseconds(50), fallback: "timeout", work: {
            try? await Task.sleep(for: .milliseconds(300))
            workCancelled = Task.isCancelled
            return "late"
        }) { results.append($0) }
        await waitUntil("fallback") { results == ["timeout"] }
        await waitUntil("work ends") { workCancelled }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(results, ["timeout"])
    }
}

import Foundation
import XCTest

/// Polls `condition` on the main actor until true or `timeout` (for fire-and-forget Tasks).
@MainActor
func waitUntil(timeout: TimeInterval = 2, _ message: String = "condition",
               file: StaticString = #filePath, line: UInt = #line,
               _ condition: @MainActor () throws -> Bool) async rethrows {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if try condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("timed out waiting for \(message)", file: file, line: line)
}

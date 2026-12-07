import Foundation
import XCTest
@testable import BijeKit

/// JSON examples of the server API, shared by the server and every app: `contract/fixtures/` at the repo root.
/// The server checks it still produces these shapes (`server/tests/contract_test.rs`); here we check we can read them.
enum Fixture {
    /// `<repo>/contract/fixtures`, found from this file's path (`ios/BijeKit/Tests/BijeKitTests/Support/`),
    /// so it works whatever the working directory.
    static let directory: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("contract/fixtures", isDirectory: true)
    }()

    static func data(_ name: String) throws -> Data {
        let url = directory.appendingPathComponent("\(name).json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            XCTFail("missing fixture \(url.path)")
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try BijeJSON.decoder().decode(T.self, from: data(name))
    }
}

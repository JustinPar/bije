import XCTest
@testable import BijeKit

final class TokenStoreTests: XCTestCase {
    func testInMemoryRoundTrip() throws {
        let store = InMemoryTokenStore()
        XCTAssertNil(store.token())
        try store.save("a")
        XCTAssertEqual(store.token(), "a")
        store.clear()
        XCTAssertNil(store.token())
    }

    func testKeychainRoundTripAndOverwrite() throws {
        let store = KeychainTokenStore(service: "com.riento.bije.tests.\(UUID().uuidString)")
        defer { store.clear() }
        do {
            try store.save("one")
        } catch let error as KeychainError {
            throw XCTSkip("Keychain not usable from this test host (OSStatus \(error.status))")
        }
        XCTAssertEqual(store.token(), "one")
        try store.save("two")
        XCTAssertEqual(store.token(), "two")
        store.clear()
        XCTAssertNil(store.token())
    }
}

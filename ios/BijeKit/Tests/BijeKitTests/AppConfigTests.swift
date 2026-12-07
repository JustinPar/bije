import XCTest
@testable import BijeKit

final class AppConfigTests: XCTestCase {
    func testDefaultServerURLComesFromInfoPlist() {
        let url = AppConfig.defaultServerURL(info: ["BijeServerURL": "https://bije.pariente.org"])
        XCTAssertEqual(url.absoluteString, "https://bije.pariente.org")
    }

    func testMissingOrUnexpandedSettingFallsBackToLocalhost() {
        XCTAssertEqual(AppConfig.defaultServerURL(info: nil).absoluteString, "http://localhost:8080")
        XCTAssertEqual(AppConfig.defaultServerURL(info: ["BijeServerURL": "$(BIJE_SERVER_URL)"]).absoluteString,
                       "http://localhost:8080")
    }

    func testNormalizationAddsHTTPSAndDropsTrailingSlash() {
        XCTAssertEqual(AppConfig.normalizedServerURL(" bije.pariente.org/ ")?.absoluteString, "https://bije.pariente.org")
        XCTAssertEqual(AppConfig.normalizedServerURL("http://localhost:8080/")?.absoluteString, "http://localhost:8080")
        XCTAssertNil(AppConfig.normalizedServerURL(""))
        XCTAssertNil(AppConfig.normalizedServerURL("ftp://example.com"))
    }

    func testWebSocketURL() {
        XCTAssertEqual(AppConfig.webSocketURL(for: URL(string: "https://bije.pariente.org")!).absoluteString,
                       "wss://bije.pariente.org/ws")
        XCTAssertEqual(AppConfig.webSocketURL(for: URL(string: "http://localhost:8080")!).absoluteString,
                       "ws://localhost:8080/ws")
    }
}

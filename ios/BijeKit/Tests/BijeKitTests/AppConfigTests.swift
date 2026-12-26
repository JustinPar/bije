import XCTest
@testable import BijeKit

final class AppConfigTests: XCTestCase {
    /// No server is built in (#5): before one is known, the legal pages are the showcase site's.
    func testLegalPagesGoToTheShowcaseSiteBeforeAServerIsKnown() {
        XCTAssertEqual(AppConfig.showcaseURL.absoluteString, "https://justinpar.github.io/bije/")
        XCTAssertEqual(AppConfig.privacyURL(for: nil).absoluteString,
                       "https://justinpar.github.io/bije/confidentialite.html")
        XCTAssertEqual(AppConfig.supportURL(for: nil).absoluteString, "https://justinpar.github.io/bije/support.html")
        XCTAssertEqual(AppConfig.termsURL(for: nil).absoluteString, "https://justinpar.github.io/bije/conditions.html")
    }

    func testLegalPagesAreTheServersOnceItIsKnown() {
        let server = URL(string: "https://bije.example.org")!
        XCTAssertEqual(AppConfig.privacyURL(for: server).absoluteString, "https://bije.example.org/confidentialite.html")
        XCTAssertEqual(AppConfig.supportURL(for: server).absoluteString, "https://bije.example.org/support.html")
        XCTAssertEqual(AppConfig.termsURL(for: server).absoluteString, "https://bije.example.org/conditions.html")
    }

    func testNormalizationAddsHTTPSAndDropsTrailingSlash() {
        XCTAssertEqual(AppConfig.normalizedServerURL(" bije.example.org/ ")?.absoluteString, "https://bije.example.org")
        XCTAssertEqual(AppConfig.normalizedServerURL("http://localhost:8080/")?.absoluteString, "http://localhost:8080")
        XCTAssertNil(AppConfig.normalizedServerURL(""))
        XCTAssertNil(AppConfig.normalizedServerURL("ftp://example.com"))
    }

    func testWebSocketURL() {
        XCTAssertEqual(AppConfig.webSocketURL(for: URL(string: "https://bije.example.org")!).absoluteString,
                       "wss://bije.example.org/ws")
        XCTAssertEqual(AppConfig.webSocketURL(for: URL(string: "http://localhost:8080")!).absoluteString,
                       "ws://localhost:8080/ws")
    }
}

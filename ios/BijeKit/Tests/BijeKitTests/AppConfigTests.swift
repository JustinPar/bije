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

    /// The canonical address (#5): `scheme://host[:port]` rebuilt, scheme and host lowercased.
    func testNormalizationRebuildsACanonicalAddress() {
        XCTAssertEqual(AppConfig.normalizedServerURL("HTTPS://Bije.Exemple.FR/")?.absoluteString, "https://bije.exemple.fr")
        XCTAssertEqual(AppConfig.normalizedServerURL("bije.exemple.fr:8443")?.absoluteString, "https://bije.exemple.fr:8443")
        XCTAssertEqual(AppConfig.normalizedServerURL("https://bije.exemple.fr")?.absoluteString, "https://bije.exemple.fr")
    }

    /// Credentials, a path, a query or a fragment would hide the real server: refused, never sent a password.
    func testNormalizationRefusesAddressesThatHideTheServer() {
        XCTAssertNil(AppConfig.normalizedServerURL("https://a.b@evil.example/"))
        XCTAssertNil(AppConfig.normalizedServerURL("https://bije.exemple.fr@evil.example"))
        XCTAssertNil(AppConfig.normalizedServerURL("https://user:pass@bije.exemple.fr"))
        XCTAssertNil(AppConfig.normalizedServerURL("https://evil.example/https://bije.exemple.fr"))
        XCTAssertNil(AppConfig.normalizedServerURL("https://bije.exemple.fr/bije"))
        XCTAssertNil(AppConfig.normalizedServerURL("https://bije.exemple.fr//"))
        XCTAssertNil(AppConfig.normalizedServerURL("https://bije.exemple.fr/?x=1"))
        XCTAssertNil(AppConfig.normalizedServerURL("https://bije.exemple.fr#x"))
        XCTAssertNil(AppConfig.normalizedServerURL("bije exemple fr"))
    }

    func testWebSocketURL() {
        XCTAssertEqual(AppConfig.webSocketURL(for: URL(string: "https://bije.example.org")!).absoluteString,
                       "wss://bije.example.org/ws")
        XCTAssertEqual(AppConfig.webSocketURL(for: URL(string: "http://localhost:8080")!).absoluteString,
                       "ws://localhost:8080/ws")
    }
}

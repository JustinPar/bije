import XCTest
@testable import BijeKit

/// A Bijou's link opens the app: the shared cases (`contract/cases/app_links.json`).
final class AppLinkTests: XCTestCase {
    private struct Cases: Decodable {
        struct Link: Decodable { let server: String; let url: String; let bijou: String? }
        let links: [Link]
    }

    func testLinksMatchTheSharedCases() throws {
        let file = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/app_links.json")
        let links = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: file)).links
        XCTAssertFalse(links.isEmpty)
        for link in links {
            let url = try XCTUnwrap(URL(string: link.url), link.url)
            let server = try XCTUnwrap(URL(string: link.server), link.server)
            XCTAssertEqual(AppLink(url: url, server: server), link.bijou.map(AppLink.bijou), "\(link.server) \(link.url)")
        }
    }
}

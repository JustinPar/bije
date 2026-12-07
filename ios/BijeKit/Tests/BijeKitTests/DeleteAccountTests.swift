import XCTest
@testable import BijeKit

/// #86 (account deletion) and #88 (privacy and help pages).
final class DeleteAccountTests: XCTestCase {
    func testDeletedDefaultsToFalseFromAnOlderServer() throws {
        let old = try BijeJSON.decoder().decode(UserDTO.self, from: Data(#"{"id":"u","display_name":"Léa","avatar_media_id":null,"kind":"human"}"#.utf8))
        XCTAssertFalse(old.deleted)
        let gone = try BijeJSON.decoder().decode(UserDTO.self, from: Data(#"{"id":"u","display_name":"Compte supprimé","avatar_media_id":null,"kind":"human","deleted":true}"#.utf8))
        XCTAssertTrue(gone.deleted)
        XCTAssertTrue(UserRecord(gone).deleted)
    }

    func testTheDirectoryNeverOffersADeletedAccount() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.users.append(UserDTO(id: "gone", displayName: "Compte supprimé", deleted: true))
        try store.applySnapshot(snapshot, cursor: 5)
        let directory = try store.reader.read { db in try Queries.directory(db, me: Make.me) }
        XCTAssertEqual(directory.map(\.id), [BotUser.id, "tom"])
        let kept = try store.reader.read { db in try Queries.user(db, id: "gone") }
        XCTAssertEqual(kept?.displayName, "Compte supprimé", "still the author of past messages")
    }

    func testDeleteAccountSendsThePassword() async throws {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in .init(status: 204, body: Data()) }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        try await client.deleteAccount(password: "correct horse")
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/users/me")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self), #"{"password":"correct horse"}"#)
    }

    func testMessages() {
        let wrong = APIError.http(status: 401, code: "invalid_credentials", message: "invalid password")
        XCTAssertEqual(UserFacingError.deleteAccountMessage(for: wrong), "Mot de passe incorrect.")
        let old = APIError.http(status: 405, code: "bad_request", message: "method not allowed")
        XCTAssertEqual(UserFacingError.deleteAccountMessage(for: old),
                       "Ton serveur ne permet pas encore de supprimer un compte. Réessaie après sa mise à jour.")
    }

    func testPrivacyAndSupportPagesAreOnTheServer() {
        let server = URL(string: "https://bije.pariente.org")!
        XCTAssertEqual(AppConfig.privacyURL(for: server).absoluteString, "https://bije.pariente.org/confidentialite.html")
        XCTAssertEqual(AppConfig.supportURL(for: server).absoluteString, "https://bije.pariente.org/support.html")
    }
}

import XCTest
@testable import BijeKit

/// The audio of a voice message (#14): `GET /media/{id}` with the token, kept in a cache, 410 = expired.
final class VoiceAudioTests: XCTestCase {
    private let base = URL(string: "http://localhost:8080")!
    private var cache: URL!

    override func setUp() {
        StubURLProtocol.reset()
        cache = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: cache)
    }

    private func load() async throws -> URL {
        try await VoiceAudio.load(mediaId: "a1", baseURL: base, token: "tok", cache: cache, session: StubURLProtocol.session())
    }

    func testDownloadsWithTheTokenThenServesTheCache() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: Data([1, 2, 3])) }
        let file = try await load()
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/media/a1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        StubURLProtocol.handler = nil
        let again = try await load()
        XCTAssertEqual(again, file, "a second listen does not download again")
        XCTAssertEqual(StubURLProtocol.captured.count, 1)
    }

    func testClearCacheRemovesTheFiles() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: Data([1])) }
        let file = try await load()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        VoiceAudio.clearCache(cache)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testUnsafeMediaIdsAreRefusedWithoutARequest() async {
        for id in ["../x", "a/b", "a b", "", "é", "a?b"] {
            do {
                _ = try await VoiceAudio.load(mediaId: id, baseURL: base, token: "tok", cache: cache, session: StubURLProtocol.session())
                XCTFail("expected an error for \(id)")
            } catch {
                XCTAssertEqual(error as? VoiceAudioError, .download)
            }
        }
        XCTAssertTrue(StubURLProtocol.captured.isEmpty)
    }

    func testExpiredAnswerIsReported() async {
        StubURLProtocol.handler = { _ in .init(status: 410, body: Data(#"{"error":{"code":"gone","message":""}}"#.utf8)) }
        do {
            _ = try await load()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? VoiceAudioError, .expired)
        }
    }

    func testOtherFailuresAreDownloadErrors() async {
        StubURLProtocol.handler = { _ in .init(status: 500, body: Data()) }
        do {
            _ = try await load()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? VoiceAudioError, .download)
        }
        StubURLProtocol.handler = nil   // no network
        do {
            _ = try await load()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? VoiceAudioError, .download)
        }
    }
}

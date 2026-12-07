import XCTest
@testable import BijeKit

final class SocketFrameTests: XCTestCase {
    func testServerFrames() {
        XCTAssertEqual(ServerFrame.decode(#"{"type":"poke"}"#), .poke)
        XCTAssertEqual(ServerFrame.decode(#"{"type":"typing","conversation_id":"g","user_id":"tom"}"#),
                       .typing(conversationId: "g", userId: "tom"))
        XCTAssertEqual(ServerFrame.decode(#"{"type":"presence","user_id":"tom","online":false}"#),
                       .presence(userId: "tom", online: false))
        XCTAssertNil(ServerFrame.decode(#"{"type":"pong"}"#))
        XCTAssertNil(ServerFrame.decode(#"{"type":"typing"}"#))
        XCTAssertNil(ServerFrame.decode("not json"))
    }

    func testClientFrames() throws {
        XCTAssertEqual(ClientFrame.ping, #"{"type":"ping"}"#)
        let typing = try JSONSerialization.jsonObject(with: Data(ClientFrame.typing(conversationId: "g").utf8)) as? [String: String]
        XCTAssertEqual(typing, ["type": "typing", "conversation_id": "g"])
    }

    func testBackoffDoublesFromOneToSixtySecondsThenResets() {
        var backoff = Backoff()
        XCTAssertEqual((0..<9).map { _ in backoff.next() }, [1, 2, 4, 8, 16, 32, 60, 60, 60])
        backoff.reset()
        XCTAssertEqual(backoff.next(), 1)
    }
}

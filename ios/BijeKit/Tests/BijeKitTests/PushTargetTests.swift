import XCTest
@testable import BijeKit

/// Tapped notifications: the payloads the server really sends (`server/src/push/apns.rs`, contract §7).
final class PushTargetTests: XCTestCase {
    func testBijouNoticeOverApnsHasNoType() {
        let apns: [AnyHashable: Any] = ["aps": ["alert": ["title": "💎 Léa t'invite : Les 30 ans de Rob"]], "bijou_id": "b1"]
        XCTAssertEqual(PushTarget(userInfo: apns), .bijou("b1"))
        XCTAssertEqual(PushTarget(userInfo: ["type": "bijou", "bijou_id": "b1"]), .bijou("b1"), "the Android shape too")
    }

    func testMessagesAndSuggestionsOpenTheirConversation() {
        XCTAssertEqual(PushTarget(userInfo: ["conversation_id": "c1", "message_id": "m1", "seq": 4]),
                       .conversation("c1", messageId: "m1"))
        XCTAssertEqual(PushTarget(userInfo: ["conversation_id": "c1"]), .conversation("c1", messageId: nil),
                       "a « Qui est chaud ? » suggestion")
        XCTAssertNil(PushTarget(userInfo: ["aps": [:]]))
    }
}

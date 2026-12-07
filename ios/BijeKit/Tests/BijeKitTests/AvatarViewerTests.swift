import XCTest
@testable import BijeKit

final class AvatarViewerTests: XCTestCase {
    func testOnlyARealPhotoOpensFullScreen() {
        XCTAssertEqual(AvatarViewer.mediaId(for: UserRecord(UserDTO(id: "lea", displayName: "Léa", avatarMediaId: "p1"))), "p1")
        XCTAssertNil(AvatarViewer.mediaId(for: UserRecord(UserDTO(id: "tom", displayName: "Tom"))), "initials: nothing")
        XCTAssertNil(AvatarViewer.mediaId(for: UserRecord(UserDTO(id: "ia", displayName: "ia", avatarMediaId: "p2", kind: "bot"))),
                     "the bot is drawn with its icon, never its photo")
        XCTAssertNil(AvatarViewer.mediaId(for: nil))
    }

    func testConversationPhotoIsTheGroupsOrTheOtherPersons() {
        let lea = UserRecord(UserDTO(id: "lea", displayName: "Léa", avatarMediaId: "p1"))
        let bot = UserRecord(UserDTO(id: "ia", displayName: "ia", avatarMediaId: "p2", kind: "bot"))
        XCTAssertEqual(AvatarViewer.conversationMediaId(isGroup: true, groupPhoto: "g", other: nil), "g")
        XCTAssertNil(AvatarViewer.conversationMediaId(isGroup: true, groupPhoto: nil, other: lea))
        XCTAssertEqual(AvatarViewer.conversationMediaId(isGroup: false, groupPhoto: nil, other: lea), "p1")
        XCTAssertNil(AvatarViewer.conversationMediaId(isGroup: false, groupPhoto: nil, other: bot), "the bot: its icon")
    }

    /// A group's emoji (2026-10-30) is drawn in place of a photo and never opened.
    func testConversationEmojiIsAGroupsWithoutPhoto() {
        XCTAssertEqual(AvatarViewer.conversationEmoji(isGroup: true, groupPhoto: nil, groupEmoji: "🏡"), "🏡")
        XCTAssertNil(AvatarViewer.conversationEmoji(isGroup: true, groupPhoto: "g", groupEmoji: "🏡"), "the photo wins")
        XCTAssertNil(AvatarViewer.conversationEmoji(isGroup: false, groupPhoto: nil, groupEmoji: "🏡"),
                     "a direct conversation shows the other person's avatar")
        XCTAssertNil(AvatarViewer.conversationEmoji(isGroup: true, groupPhoto: nil, groupEmoji: nil), "the group symbol")
        XCTAssertNil(AvatarViewer.conversationMediaId(isGroup: true, groupPhoto: nil, other: nil),
                     "an emoji is not a photo: touching it opens nothing")
    }
}

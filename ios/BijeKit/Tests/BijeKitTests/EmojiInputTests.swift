import XCTest
@testable import BijeKit

final class EmojiInputTests: XCTestCase {
    func testLastEmojiPicksTheLastGraphicEmoji() {
        XCTAssertEqual(EmojiInput.lastEmoji(in: "🙂"), "🙂")
        XCTAssertEqual(EmojiInput.lastEmoji(in: "ab🙂c"), "🙂")
        XCTAssertEqual(EmojiInput.lastEmoji(in: "🙂🎉"), "🎉")
        XCTAssertEqual(EmojiInput.lastEmoji(in: "\u{2764}\u{FE0F}"), "\u{2764}\u{FE0F}")              // ❤️
        XCTAssertEqual(EmojiInput.lastEmoji(in: "1\u{FE0F}\u{20E3}"), "1\u{FE0F}\u{20E3}")            // keycap
        XCTAssertEqual(EmojiInput.lastEmoji(in: "\u{1F1EB}\u{1F1F7}"), "\u{1F1EB}\u{1F1F7}")          // flag
        let kiss = "\u{1F469}\u{1F3FB}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F48B}\u{200D}\u{1F468}\u{1F3FC}"
        XCTAssertEqual(EmojiInput.lastEmoji(in: kiss), kiss)
    }

    func testTextWithoutEmojiGivesNothing() {
        for text in ["", "abc", "1", "#", "©", "  "] {
            XCTAssertNil(EmojiInput.lastEmoji(in: text), text)
        }
    }

    /// The server refuses more than 16 scalars (Task 1).
    func testSequencesLongerThanTheServerLimitAreRefused() {
        let tooLong = String(repeating: "\u{1F468}\u{200D}", count: 8) + "\u{1F468}"   // 17 scalars, one character
        XCTAssertEqual(tooLong.count, 1)
        XCTAssertGreaterThan(tooLong.unicodeScalars.count, EmojiInput.maxScalars)
        XCTAssertNil(EmojiInput.lastEmoji(in: tooLong))
    }
}

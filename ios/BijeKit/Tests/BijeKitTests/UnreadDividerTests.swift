import XCTest
@testable import BijeKit

final class UnreadDividerTests: XCTestCase {
    private func rows(_ seqs: ClosedRange<Int64>) -> [MessageRow] {
        seqs.reversed().map { Make.row($0) }
    }

    func testNothingBeforeTheReadPositionIsKnown() {
        XCTAssertNil(UnreadDivider.placement(newestFirst: rows(1...5), lastReadSeq: nil))
    }

    func testSitsAboveTheOldestUnreadMessage() {
        let placement = UnreadDivider.placement(newestFirst: rows(1...5), lastReadSeq: 3)
        XCTAssertEqual(placement?.rowId, "m4")
        XCTAssertEqual(placement?.count, 2)
        XCTAssertEqual(placement?.label, "2 messages non lus")
        XCTAssertEqual(UnreadDivider.placement(newestFirst: rows(1...5), lastReadSeq: 4)?.label, "1 message non lu")
    }

    func testNothingWhenEverythingIsRead() {
        XCTAssertNil(UnreadDivider.placement(newestFirst: rows(1...5), lastReadSeq: 5))
    }

    /// Review Focus 3.
    func testMyOwnMessagesAreNeverUnread() {
        let mineOnly = [Make.row(5, mine: true), Make.row(4, mine: true), Make.row(3)]
        XCTAssertNil(UnreadDivider.placement(newestFirst: mineOnly, lastReadSeq: 3))
        let interleaved = [Make.row(nil, mine: true), Make.row(6), Make.row(5, mine: true), Make.row(4), Make.row(3)]
        let placement = UnreadDivider.placement(newestFirst: interleaved, lastReadSeq: 3)
        XCTAssertEqual(placement?.rowId, "m4")
        XCTAssertEqual(placement?.count, 2)
    }

    /// Review Focus 3: with more unread than the loaded page, the bar would sit too high.
    func testNoSeparatorUntilEveryUnreadMessageIsLoaded() {
        XCTAssertNil(UnreadDivider.placement(newestFirst: rows(6...10), lastReadSeq: 2))
        XCTAssertEqual(UnreadDivider.placement(newestFirst: rows(3...10), lastReadSeq: 2)?.rowId, "m3")
        // My message right after the read position still proves the page reaches it.
        let page = [Make.row(5), Make.row(4, mine: true)]
        XCTAssertEqual(UnreadDivider.placement(newestFirst: page, lastReadSeq: 3)?.rowId, "m5")
    }

    /// The bar is frozen for the visit: arrivals after the screen opened never join it.
    func testMessagesArrivingDuringTheVisitAreIgnored() {
        // Fully read at open (last seq 5), then a live message 6: no bar.
        XCTAssertNil(UnreadDivider.placement(newestFirst: rows(1...6), lastReadSeq: 5, lastSeqAtOpen: 5))
        // 3 unread at open (3...5 after read 2), then live 6 and 7: still 3, same anchor.
        let placement = UnreadDivider.placement(newestFirst: rows(1...7), lastReadSeq: 2, lastSeqAtOpen: 5)
        XCTAssertEqual(placement?.rowId, "m3")
        XCTAssertEqual(placement?.count, 3)
    }
}

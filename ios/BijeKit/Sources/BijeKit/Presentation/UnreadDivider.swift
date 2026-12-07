import Foundation

/// The « n messages non lus » bar of the conversation screen (like WhatsApp): above the oldest
/// message from someone else with `seq > lastReadSeq`, where `lastReadSeq` is my read position when
/// the screen opened (the screen freezes it for the visit). Shown only when the loaded page reaches
/// `lastReadSeq + 1`, and ignoring messages past `lastSeqAtOpen` (the conversation's last seq when the screen opened), so the bar is never drawn above a partial set of unread messages.
public enum UnreadDivider {
    public struct Placement: Equatable, Sendable {
        /// `MessageRow.id` of the row the bar sits above.
        public var rowId: String
        public var count: Int

        public var label: String { count == 1 ? "1 message non lu" : "\(count) messages non lus" }
    }

    public static func placement(newestFirst rows: [MessageRow], lastReadSeq: Int64?,
                                 lastSeqAtOpen: Int64? = nil) -> Placement? {
        guard let lastReadSeq else { return nil }
        // Frozen for the visit: messages that arrived after the screen opened are never counted.
        let cap = lastSeqAtOpen ?? .max
        let unread = rows.filter { !$0.isMine && ($0.message.seq ?? 0) > lastReadSeq && ($0.message.seq ?? 0) <= cap }
        guard let oldest = unread.last,
              let oldestLoaded = rows.compactMap(\.message.seq).min(), oldestLoaded <= lastReadSeq + 1 else { return nil }
        return Placement(rowId: oldest.id, count: unread.count)
    }
}

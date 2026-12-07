import Foundation

/// Where the conversation screen opens (like WhatsApp): on the « n messages non lus » bar when
/// others wrote since my read position, so reading starts at the first unread message; on the
/// newest message otherwise. Decided once per visit.
public enum UnreadLanding {
    public enum Decision: Equatable, Sendable {
        /// The read position, the unread count or the page holding the bar is not known yet.
        case wait
        case stayAtNewest
        /// Scroll once to this row (`MessageRow.id`), the one the bar sits above.
        case land(rowId: String)
    }

    /// Beyond this backlog the screen opens on the newest message (the summary pill is the way in).
    public static let maxUnread: Int64 = 500

    /// `pageCoversReadPosition`: the loaded page reaches `lastReadSeq + 1` (or holds the whole
    /// conversation), so a missing bar means no unread message from others.
    public static func decide(divider: UnreadDivider.Placement?, lastReadSeq: Int64?, unreadAtOpen: Int64?,
                              pageCoversReadPosition: Bool) -> Decision {
        guard lastReadSeq != nil, let unread = unreadAtOpen else { return .wait }
        if unread == 0 || unread > maxUnread { return .stayAtNewest }
        if let divider { return .land(rowId: divider.rowId) }
        return pageCoversReadPosition ? .stayAtNewest : .wait
    }

    /// Rows to load so the page reaches the read position (whole pages; never less than `current`).
    public static func pageLimit(lastSeqAtOpen: Int64, lastReadSeq: Int64, pageSize: Int, current: Int) -> Int {
        let gap = Int(max(0, lastSeqAtOpen - lastReadSeq))
        return max(current, (gap / pageSize + 1) * pageSize)
    }
}

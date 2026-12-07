import CoreGraphics

/// Whether a message row is on screen, from its frame and the message list's (same coordinate
/// space). The lazy list builds a few rows past its edges: being built is not being seen.
public enum RowVisibility {
    /// At least half of the row, or 44 points of a tall one, inside the list.
    public static func isShown(_ row: CGRect, in list: CGRect) -> Bool {
        guard !row.isEmpty, !list.isEmpty else { return false }
        let overlap = row.intersection(list)
        guard !overlap.isNull else { return false }
        return overlap.height >= min(row.height / 2, 44)
    }
}

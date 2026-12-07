/// The keys of a menu the composer opens above itself while a « trigger » is typed at the end of the
/// text: `@` for a mention (#159), and next `:` for an emoji (#160). Same rules as the web's
/// `suggestionMenu.ts`. Spec: docs/superpowers/specs/2026-10-15-composer-autocomplete-design.md.
public enum SuggestionMenuKey: Equatable, Sendable {
    /// Arrow down.
    case next
    /// Arrow up.
    case previous
    /// Tab, or Return without Shift or Option.
    case complete
    /// Escape.
    case dismiss
}

/// The menu's state: the selected row and a dismissed trigger. Rows are named by an id each (the name,
/// the emoji): a list with other ids selects its first row again. A trigger is named by its anchor,
/// where it starts in the text (see `anchor(text:query:)`).
public struct SuggestionMenuState: Equatable, Sendable {
    /// The ids of the list the selection was made in.
    private var ids: [String] = []
    private var index = 0
    /// The trigger Escape closed: the menu stays closed until another trigger.
    private var dismissedAt: Int?

    public init() {}

    /// Where the trigger being typed starts (offset in Characters of its `@` or `:`), nil when none:
    /// the query runs to the end of the text, right after its one-character trigger.
    public static func anchor(text: String, query: String?) -> Int? {
        query.map { text.count - $0.count - 1 }
    }

    /// Whether the menu shows: rows to offer, for a trigger Escape did not close.
    public func isOpen(anchor: Int?, count: Int) -> Bool {
        anchor != nil && count > 0 && anchor != dismissedAt
    }

    /// The selected row of `ids`: the first one whenever the list changed.
    public func selectedIndex(in ids: [String]) -> Int {
        ids == self.ids && index < ids.count ? index : 0
    }

    /// The text changed: a dismissal is forgotten once its trigger is gone (or another one is typed).
    public mutating func textChanged(anchor: Int?) {
        if dismissedAt != nil, anchor != dismissedAt { dismissedAt = nil }
    }

    /// The row under the pointer, or the one an arrow lands on.
    public mutating func select(_ index: Int, in ids: [String]) {
        self.ids = ids
        self.index = max(0, min(index, ids.count - 1))
    }

    /// Arrow down (`+1`) or up (`-1`), in a loop.
    public mutating func move(by step: Int, in ids: [String]) {
        guard !ids.isEmpty else { return }
        let next = (selectedIndex(in: ids) + step) % ids.count
        select((next + ids.count) % ids.count, in: ids)
    }

    /// A key for the open menu of the trigger at `anchor`; returns the row to complete with (Tab,
    /// Return), nil otherwise. Escape closes the menu for this trigger.
    public mutating func handle(_ key: SuggestionMenuKey, ids: [String], anchor: Int) -> Int? {
        switch key {
        case .next: move(by: 1, in: ids)
        case .previous: move(by: -1, in: ids)
        case .complete: return ids.isEmpty ? nil : selectedIndex(in: ids)
        case .dismiss: dismissedAt = anchor
        }
        return nil
    }
}

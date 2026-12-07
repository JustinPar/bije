import Foundation

/// The Bijoux born in a conversation (spec docs/superpowers/specs/2026-11-20-conversation-bijoux-design.md): the
/// « Bijoux » section of its Infos, just after « Médias, liens et fichiers », and the page « Voir les N Bijoux » opens.
/// The section is hidden until the server answered, when the list is empty, on an error (offline included) and on a
/// 404 (an older server): no loading state, no error message. Foundation only.
public enum ConversationBijoux {
    /// The section's title and the page's.
    public static let title = "Bijoux"
    /// The rows the section shows; past them, « Voir les N Bijoux ».
    public static let shownCount = 3

    /// What the section shows: the first rows, in the server's order, and the last line when more follow.
    public struct Section: Equatable, Sendable {
        public var rows: [BijouDTO]
        /// « Voir les 7 Bijoux » when there are more than `shownCount`; nil otherwise.
        public var seeAll: String?

        public init(rows: [BijouDTO], seeAll: String?) {
            self.rows = rows
            self.seeAll = seeAll
        }
    }

    /// nil: the section is hidden (nothing received yet, or nothing at all).
    public static func section(_ bijoux: [BijouDTO]?) -> Section? {
        guard let bijoux, !bijoux.isEmpty else { return nil }
        return Section(rows: Array(bijoux.prefix(shownCount)),
                       seeAll: bijoux.count > shownCount ? seeAllLabel(bijoux.count) : nil)
    }

    /// « Voir les 7 Bijoux ».
    public static func seeAllLabel(_ count: Int) -> String {
        "Voir les \(count) Bijoux"
    }

    /// A `bijou.changed` came for a Bijou the section shows (`LiveSession.bijouRevisions` moved for it): the section
    /// reloads. A change of a Bijou not shown reloads nothing.
    public static func shownChanged(_ shown: [BijouDTO], from old: [String: Int], to new: [String: Int]) -> Bool {
        shown.contains { old[$0.id, default: 0] != new[$0.id, default: 0] }
    }
}

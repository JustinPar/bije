import Foundation

/// The conversation with oneself, « Toi » (spec docs/superpowers/specs/2026-10-24-self-conversation-design.md): a
/// direct conversation whose only member is me, for my notes and where my `/rappelperso` arrive. Titled « Toi », with
/// my own avatar, no presence nor typing line in its header; « Nouvelle conversation » offers it first among the people.
public enum SelfConversation {
    public static let title = "Toi"
    /// Under « Toi » in « Nouvelle conversation ».
    public static let newConversationSubtitle = "Notes et rappels perso"

    /// A direct conversation (`kind` of the server) whose members are me alone; never a group, even where I am alone.
    public static func isSelf(kind: String, memberIds: [String], me: String) -> Bool {
        kind == "direct" && memberIds == [me]
    }
}

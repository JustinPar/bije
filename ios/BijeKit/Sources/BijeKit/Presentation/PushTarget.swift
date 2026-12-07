import Foundation

/// Where a tapped notification goes (contract §7 and §8). A Bijou notice (invitation, reminders, change,
/// cancellation) carries `bijou_id`, and on Android `type: "bijou"` too, but no `type` over APNs: it opens the
/// Bijou. Every other push opens its conversation (`conversation_id`), on its message when it names one; a « Qui est
/// chaud ? » suggestion has `conversation_id` only.
public enum PushTarget: Equatable, Sendable {
    case bijou(String)
    case conversation(String, messageId: String?)

    public init?(userInfo: [AnyHashable: Any]) {
        if let bijouId = userInfo["bijou_id"] as? String, !bijouId.isEmpty {
            self = .bijou(bijouId)
        } else if let conversationId = userInfo["conversation_id"] as? String {
            self = .conversation(conversationId, messageId: userInfo["message_id"] as? String)
        } else {
            return nil
        }
    }
}

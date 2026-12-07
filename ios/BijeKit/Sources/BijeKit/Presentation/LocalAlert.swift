import Foundation

/// The Mac's own notification for a message that came over the live socket while Bije was not the
/// frontmost app: the server pushes nothing to a device it sees online, so without it a visible but
/// unfocused window would never alert. Same text and the same mute rule as the push
/// (`server/src/push/fanout.rs`): a muted conversation stays silent unless the message mentions me.
public enum LocalAlert {
    public struct Content: Equatable, Sendable {
        public let messageId: String
        public let conversationId: String
        /// The message's place in the conversation: the notification goes once read up to it (#82).
        public let seq: Int64
        public let title: String
        public let body: String
    }

    /// The push's `BODY_MAX_CHARS`.
    public static let bodyMaxChars = 180
    /// Older messages came with a catch-up sync: they were pushed already, or are stale.
    public static let maxAge: TimeInterval = 120

    public struct Conversation: Sendable {
        public let kind: String
        public let title: String?
        public let mutedUntil: Date?

        public init(kind: String, title: String?, mutedUntil: Date?) {
            self.kind = kind
            self.title = title
            self.mutedUntil = mutedUntil
        }
    }

    /// nil: no notification (mine, a system line, too old, or muted without a mention of me).
    /// `memberNames`: the conversation's people, so that « @Marie Claire » does not count as « @Marie ».
    /// `mentionNames`: the members' names and nicknames (#261); when given, a mention of me by either counts.
    public static func content(for message: MessageDTO, me: String, myName: String?, memberNames: [String],
                               mentionNames: [Mentions.Name]? = nil, authorName: String, authorIsHuman: Bool, conversation: Conversation,
                               now: Date = Date()) -> Content? {
        guard message.authorId != me, message.kind != "system", message.deletedAt == nil,
              now.timeIntervalSince(message.createdAt) <= maxAge else { return nil }
        // A poll is read by its question, not by the fallback body written for older apps (as the push).
        let text = message.kind == "poll" ? PollRules.question(of: message.poll, body: message.body) : message.body
        // Only a person's message mentions (as on the server: the bot's never do).
        let mentioned = authorIsHuman && (mentionNames.map { Mentions.mentioned(in: text, names: $0).contains(me) } ?? myName.map { name in
            Mentions.ranges(in: text, names: memberNames + [name]).contains {
                text[$0].dropFirst().caseInsensitiveCompare(name) == .orderedSame
            }
        } == true)
        let muted = conversation.mutedUntil.map { $0 > now } ?? false
        if muted && !mentioned { return nil }

        // « Martin (via son IA) » when the author's agent wrote it, as the push says (`agent_author`).
        let authorName = message.viaAgent == true ? "\(authorName) (via son IA)" : authorName
        let groupTitle = conversation.kind == "group" ? conversation.title : nil
        let title: String
        switch (mentioned, groupTitle) {
        case (true, let group?): title = "\(authorName) te mentionne dans \(group)"
        case (true, nil): title = "\(authorName) te mentionne"
        case (false, let group?): title = "\(authorName) dans \(group)"
        case (false, nil): title = authorName
        }
        let body: String
        if message.kind == "image" {
            body = message.image?.animated == true ? GifText.preview : "📷 Photo"
        } else if message.kind == "voice" {
            body = Voice.preview(durationMs: message.voice?.durationMs)
        } else {
            // A file shows its name, a video its caption (or its length), shortened like a text.
            let shown = switch message.kind {
            case "file": FileAttachment.preview(name: message.file?.name)
            case "video": VideoMessage.preview(body: message.body, durationMs: message.video?.durationMs)
            case "poll": "📊 " + text
            default: message.body
            }
            body = shown.count > bodyMaxChars ? String(shown.prefix(bodyMaxChars)) + "…" : shown
        }
        return Content(messageId: message.id, conversationId: message.conversationId, seq: message.seq,
                       title: title, body: body)
    }
}

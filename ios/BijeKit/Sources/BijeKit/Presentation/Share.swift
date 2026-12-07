import Foundation

/// Sharing to Bije from another app (spec `2026-10-16-share-to-bije-design.md`): the text the sheet starts with,
/// what each shared item is, and the messages a share sends. Shared cases: `contract/cases/share.json`.
public enum ShareText {
    /// The field's text: the texts (trimmed, blanks and exact repeats dropped), then the links not already given
    /// nor contained in one of those texts, one per line.
    public static func initial(texts: [String], urls: [String]) -> String {
        var kept: [String] = []
        for text in texts.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !text.isEmpty && !kept.contains(text) {
            kept.append(text)
        }
        var links: [String] = []
        for url in urls.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) {
            if url.isEmpty || links.contains(url) || kept.contains(where: { $0.contains(url) }) { continue }
            links.append(url)
        }
        return (kept + links).joined(separator: "\n")
    }
}

/// A photo follows the photo path (JPEG ≤ 2048 px, or an animation as is); an MP4, MOV or M4V video the composer's
/// (compressed, a `video` message, #356); anything else, another type of video included, leaves as a file.
public enum ShareKind: String, Equatable, Sendable {
    case photo
    case video
    case file

    private static let photos: Set<String> = ["image/jpeg", "image/png", "image/gif", "image/webp", "image/heic", "image/heif"]
    private static let videos: Set<String> = ["video/mp4", "video/quicktime", "video/x-m4v"]

    /// From the item's type, without its parameters and in lower case.
    public static func of(mime: String) -> ShareKind {
        let type = String(mime.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            .trimmingCharacters(in: .whitespaces).lowercased()
        if photos.contains(type) { return .photo }
        if videos.contains(type) { return .video }
        return .file
    }
}

/// One shared photo, video or file, as the sheet knows it before sending.
public struct ShareAttachment: Equatable, Sendable {
    public var name: String
    public var size: Int
    public var kind: ShareKind

    public init(name: String, size: Int, kind: ShareKind) {
        self.name = name
        self.size = size
        self.kind = kind
    }
}

/// A share that cannot leave, with the sheet's text.
public struct ShareRefusal: Error, Equatable, Sendable {
    public let text: String

    public init(_ text: String) {
        self.text = text
    }
}

/// What a share sends, or why it cannot be sent.
public enum SharePlan {
    public static let maxAttachments = 10
    /// The server's limit of a text or a caption, in Unicode characters (scalars, as the server counts them).
    public static let maxBodyLength = 4000

    public enum Message: Equatable, Sendable {
        case text(String)
        /// The `index`-th attachment, `caption` its text (the field's, on the first one only).
        case attachment(index: Int, caption: String)
    }

    /// Why « Envoyer » stays off: the first rule broken, in the spec's order; nil when the share can leave.
    public static func refusal(text: String, attachments: [ShareAttachment]) -> String? {
        if attachments.count > maxAttachments { return "\(maxAttachments) photos, vidéos ou fichiers au plus." }
        // A photo is converted before it leaves, a video compressed (then checked, `videoRefusal`): their size here
        // says nothing.
        for item in attachments where item.kind != .photo {
            if item.kind == .file, item.size > FileAttachment.maxBytes { return tooLarge(name: item.name) }
            if item.size <= 0 { return empty(name: item.name) }
        }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.unicodeScalars.count > maxBodyLength { return "Ce texte est trop long : 4 000 caractères au plus." }
        return nil
    }

    /// A file over 25 Mo (another type of video included), also when a photo that the photo path refused turns out
    /// to be one.
    public static func tooLarge(name: String) -> String { "« \(name) » est trop gros : 25 Mo au plus." }

    public static func empty(name: String) -> String { "« \(name) » est vide." }

    /// A video refused while it is prepared, in the sheet (#356): longer than 5 minutes, over 100 Mo once compressed,
    /// or one the compression could not read or write.
    public static func videoRefusal(_ error: VideoMessageError, name: String) -> String {
        switch error {
        case .tooLong: return "« \(name) » est trop longue : 5 minutes au plus."
        case .tooLarge: return "« \(name) » est trop lourde : 100 Mo au plus."
        case .unreadable, .preparationFailed: return "Impossible de préparer « \(name) »."
        }
    }

    /// In order: one text, or one message per attachment with the text as the first one's caption. Empty: nothing to send.
    public static func messages(text: String, attachmentCount: Int) -> [Message] {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard attachmentCount > 0 else { return body.isEmpty ? [] : [.text(body)] }
        return (0..<attachmentCount).map { .attachment(index: $0, caption: $0 == 0 ? body : "") }
    }
}

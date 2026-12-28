import Foundation
#if os(iOS)
import ImageIO
import Intents
import UIKit
#endif

/// The conversations offered straight in the iPhone's share sheet, beside the apps (« Famille », « Léa »), and the one
/// the sheet « Envoyer à… » opens on (spec `2026-10-16-share-to-bije-design.md`, « Conversations dans la feuille du
/// système »). What is pure is here, shared with Android by `contract/cases/share.json`; what talks to iOS is below.
public enum ShareSuggestions {
    /// The sheet as it opens on the suggested conversation: that row chosen and first in the list. Unknown (left since,
    /// a removed account's) or nil (Bije itself was picked): nothing chosen, the list as usual.
    public static func opening<Row>(_ rows: [Row], on suggested: String?, conversationId: (Row) -> String)
        -> (selected: Row?, rows: [Row]) {
        guard let suggested, let index = rows.firstIndex(where: { conversationId($0) == suggested }) else { return (nil, rows) }
        var others = rows
        let chosen = others.remove(at: index)
        return (chosen, [chosen] + others)
    }

    /// The conversations iOS must forget once `new` replaces `old` (left, deleted, or not to be offered any more).
    public static func gone(from old: ShareTargets?, to new: ShareTargets) -> [String] {
        let kept = Set(new.conversations.map(\.id))
        return (old?.conversations ?? []).map(\.id).filter { !kept.contains($0) }
    }

    /// Drawn when the conversation has no photo, like its avatar in the app.
    public enum Placeholder: Equatable, Sendable {
        case emoji(String)
        case initials(String)
        case group
    }

    public static func placeholder(for conversation: ShareTargets.Conversation) -> Placeholder {
        if conversation.conversationKind.isGroup { return conversation.avatarEmoji.map { .emoji($0) } ?? .group }
        let letters = conversation.title.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined()
        return .initials(letters.isEmpty ? "?" : letters.uppercased())
    }
}

#if os(iOS)
/// iOS learns the conversations from the messages sent: each send « donates » who it went to (never what it said), from
/// the app and from the share extension, and iOS picks which ones to show. It all stays on the device. The iPhone only:
/// macOS gives an extension no `NSExtensionContext.intent`.
extension ShareSuggestions {
    /// Side of the image given to iOS, in pixels: from 360, iOS also recognises the person in a shared photo.
    private static let side = 360

    /// Images already prepared, by media id: a conversation's photo is downloaded once per launch.
    @MainActor private static var photos: [String: Data] = [:]

    /// The conversation tapped in the share sheet; nil when Bije itself was.
    public static func conversationId(of context: NSExtensionContext?) -> String? {
        (context?.intent as? INSendMessageIntent)?.conversationIdentifier
    }

    /// The conversation's photo, else its placeholder.
    @MainActor
    public static func image(for conversation: ShareTargets.Conversation, serverURL: URL, tokens: TokenStore) async -> Data? {
        guard let mediaId = conversation.avatarMediaId else { return draw(placeholder(for: conversation)) }
        if let photo = photos[mediaId] { return photo }
        var request = URLRequest(url: MediaAuth.url(baseURL: serverURL, mediaId: mediaId, thumbnail: false))
        // The share sheet waits for it before it closes.
        request.timeoutInterval = 5
        request = MediaAuth.authorize(request, baseURL: serverURL, token: tokens.token())
        guard let (data, response) = try? await URLSession.bijeNoCache.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, let photo = small(data)
        else { return draw(placeholder(for: conversation)) }
        photos[mediaId] = photo
        return photo
    }

    /// A message was sent to `conversation`.
    public static func donate(_ conversation: ShareTargets.Conversation, image: Data?) async {
        let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText, content: nil,
                                         speakableGroupName: INSpeakableString(spokenPhrase: conversation.title),
                                         conversationIdentifier: conversation.id, serviceName: nil, sender: nil,
                                         attachments: nil)
        if let image { intent.setImage(INImage(imageData: image), forParameterNamed: \.speakableGroupName) }
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .outgoing
        interaction.groupIdentifier = conversation.id
        do {
            try await interaction.donate()
        } catch {
            Log.share.notice("conversation not donated to the share sheet: \(String(describing: error))")
        }
    }

    /// Conversations not to offer any more.
    public static func forget(_ conversationIds: [String]) async {
        for id in conversationIds {
            do {
                try await INInteraction.delete(with: id)
            } catch {
                Log.share.notice("conversation still offered in the share sheet: \(String(describing: error))")
            }
        }
    }

    /// No account left: no conversation may stay in the share sheet.
    @MainActor
    public static func forgetAll() async {
        photos.removeAll()
        do {
            try await INInteraction.deleteAll()
        } catch {
            Log.share.error("conversations still offered in the share sheet: \(String(describing: error))")
        }
    }

    /// `data` decoded at `side` only: the extension has little memory.
    private static func small(_ data: Data) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.85)
    }

    /// The app's avatar without a photo, on an opaque square (iOS rounds it).
    @MainActor
    private static func draw(_ placeholder: Placeholder) -> Data {
        let side = CGFloat(side)
        let brand = UIColor(red: 0x1F / 255, green: 0x4F / 255, blue: 1, alpha: 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            let square = CGRect(x: 0, y: 0, width: side, height: side)
            UIColor.white.setFill()
            context.fill(square)
            brand.withAlphaComponent(0.15).setFill()
            context.cgContext.fill(square)
            switch placeholder {
            case .emoji(let emoji): write(emoji, font: .systemFont(ofSize: side * 0.5), color: brand, side: side)
            case .initials(let initials): write(initials, font: .systemFont(ofSize: side * 0.38, weight: .semibold), color: brand, side: side)
            case .group:
                let configuration = UIImage.SymbolConfiguration(pointSize: side * 0.36)
                guard let symbol = UIImage(systemName: "person.2.fill", withConfiguration: configuration)?
                    .withTintColor(brand, renderingMode: .alwaysOriginal) else { return }
                symbol.draw(at: CGPoint(x: (side - symbol.size.width) / 2, y: (side - symbol.size.height) / 2))
            }
        }
    }

    /// One centered line, shrunk to fit: the server accepts up to 16 characters as a group's emoji.
    @MainActor
    private static func write(_ text: String, font: UIFont, color: UIColor, side: CGFloat) {
        let widest = side * 0.8
        var line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        if line.size().width > widest {
            let smaller = font.withSize(font.pointSize * widest / line.size().width)
            line = NSAttributedString(string: text, attributes: [.font: smaller, .foregroundColor: color])
        }
        let size = line.size()
        line.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
    }
}
#endif

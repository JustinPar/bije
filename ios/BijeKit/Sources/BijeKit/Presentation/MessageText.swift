import Foundation

/// Text shown or spoken for messages.
public enum MessageText {
    /// Conversation list line: "Toi : …" for mine, "Léa : …" for others in a group, bare text in a direct.
    public static func listPreview(_ preview: MessagePreview, isGroup: Bool) -> String {
        if preview.isMine { return "Toi : \(preview.text)" }
        if isGroup, let name = preview.authorName { return "\(name) : \(preview.text)" }
        return preview.text
    }

    /// VoiceOver label of a bubble: "Message de Léa, 14 h 05 : À quelle heure ?".
    public static func accessibilityLabel(authorName: String?, isMine: Bool, date: Date, kind: String, body: String,
                                          deleted: Bool, status: DeliveryStatus, receipt: ReadReceipt? = nil, voice: VoiceDTO? = nil,
                                          file: FileDTO? = nil, animated: Bool = false, video: VideoDTO? = nil,
                                          calendar: Calendar = .current) -> String {
        let who = isMine ? "Ton message" : "Message de \(authorName ?? "quelqu'un")"
        let content: String
        switch kind {
        case "voice" where !deleted: content = Voice.spoken(voice)
        case "file" where !deleted: content = FileAttachment.spoken(file, caption: body)
        case "video" where !deleted: content = VideoMessage.spoken(video, caption: body)
        default: content = Queries.previewText(kind: kind, body: body, deleted: deleted, animated: animated)
        }
        var label = "\(who), \(DateLabels.spokenTime(date, calendar: calendar)) : \(content)"
        switch status {
        case .pending: label += ". En cours d'envoi"
        case .failed: label += ". Échec de l'envoi"
        case .sent:
            // Same rule as the bubble's delivery mark: « Lu » by everyone, « Lu par n » by some.
            guard isMine, let receipt else { break }
            if receipt.readByAll {
                label += ". Lu"
            } else if receipt.readers > 0 {
                label += ". Lu par \(receipt.readers)"
            }
        }
        return label
    }

    /// Group size in the details screen and the public groups: "0 membre", "1 membre", "4 membres"
    /// (singular up to one, as French counts).
    public static func memberCount(_ count: Int) -> String {
        count <= 1 ? "\(count) membre" : "\(count) membres"
    }

    /// Under a message the author's AI agent sent (`viaAgent`): « via l'IA de Martin », or « via ton IA » on mine.
    public static func viaAgentLabel(authorName: String, isMine: Bool) -> String {
        isMine ? "via ton IA" : "via l’IA de \(authorName)"
    }

    /// Under a `/traduire` message: the server's label, then « · Voir l'original » (« · Masquer l'original » once
    /// unfolded) when the original is kept. « 🌐 Traduit du français · Voir l'original ».
    public static func translationLine(_ translation: TranslationDTO, showsOriginal: Bool) -> String {
        guard translation.original != nil else { return translation.label }
        return "\(translation.label) · \(translationToggle(showsOriginal: showsOriginal))"
    }

    /// The link that unfolds a translated message's original, and folds it back.
    public static func translationToggle(showsOriginal: Bool) -> String {
        showsOriginal ? "Masquer l'original" : "Voir l'original"
    }

    /// "Léa écrit…", "Léa et Tom écrivent…", "iavener réfléchit…" (an AI persona composes its answer).
    /// `names` are the people typing, `botNames` the AI personas.
    public static func typingLine(names: [String], botNames: [String]) -> String? {
        if names.isEmpty && !botNames.isEmpty {
            switch botNames.count {
            case 1: return "\(botNames[0]) réfléchit…"
            case 2: return "\(botNames[0]) et \(botNames[1]) réfléchissent…"
            default: return "Plusieurs IA réfléchissent…"
            }
        }
        let all = names + botNames
        switch all.count {
        case 0: return nil
        case 1: return "\(all[0]) écrit…"
        case 2: return "\(all[0]) et \(all[1]) écrivent…"
        default: return "Plusieurs personnes écrivent…"
        }
    }
}

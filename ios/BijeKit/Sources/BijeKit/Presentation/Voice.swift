import Foundation

/// Rules and texts of voice messages (#14), shared by the composer, the bubble and every preview.
public enum Voice {
    /// The recording stops by itself at 5:00.
    public static let maxMs = 300_000
    /// Shorter takes are not sent.
    public static let minMs = 1_000

    public static func isSendable(durationMs: Int) -> Bool { durationMs >= minMs }

    /// « 0:42 », « 5:00 »: minutes and seconds, rounded to the nearest second.
    public static func duration(ms: Int) -> String {
        let seconds = max(0, (ms + 500) / 1000)
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }

    /// List preview, quote, notification: « 🎤 Message vocal (0:42) ».
    public static func preview(durationMs: Int?) -> String {
        guard let durationMs else { return "🎤 Message vocal" }
        return "🎤 Message vocal (\(duration(ms: durationMs)))"
    }

    /// What the bubble shows under the player. `expired`: the app learnt from a 410 that the file is gone.
    public static func transcript(_ voice: VoiceDTO?, expired: Bool = false) -> VoiceTranscript {
        guard let voice else { return .pending }
        switch voice.status {
        case "failed":
            return .unavailable
        case "done":
            let text = (voice.transcript ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return .noSpeech }
            let summary = (voice.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if summary.isEmpty || expired || voice.audioExpired { return .text(text) }
            return .summary(summary, full: text)
        default:
            return .pending
        }
    }

    /// The message whose audio is playing (`mediaId`) became deleted, or stopped being a voice
    /// message, between two reads of the conversation: playback stops. A message that merely left
    /// the loaded page (older rows dropping out) is no reason to stop.
    public static func playbackLost(mediaId: String, before: [MessageRecord], after: [MessageRecord]) -> Bool {
        guard let playing = before.first(where: { $0.mediaId == mediaId && !$0.isDeleted }),
              let now = after.first(where: { $0.stableId == playing.stableId }) else { return false }
        return now.isDeleted || now.voice == nil || now.mediaId != mediaId
    }

    /// VoiceOver: « Message vocal, 0:42. Transcription : … ».
    public static func spoken(_ voice: VoiceDTO?, expired: Bool = false) -> String {
        var head = voice.map { "Message vocal, \(duration(ms: $0.durationMs))" } ?? "Message vocal"
        if expired || voice?.audioExpired == true { head += ", audio expiré" }
        switch transcript(voice, expired: expired) {
        case .text(let text): return "\(head). Transcription : \(text)"
        case .summary(let summary, _): return "\(head). Résumé : \(summary)"
        case let other: return "\(head). \(other.line)"
        }
    }
}

/// The transcript line of a voice bubble.
public enum VoiceTranscript: Equatable, Sendable {
    case pending
    case unavailable
    case noSpeech
    case text(String)
    /// Past a minute: the summary first, the whole text behind « Voir la transcription ».
    case summary(String, full: String)

    public var line: String {
        switch self {
        case .pending: "Transcription…"
        case .unavailable: "Transcription indisponible"
        case .noSpeech: "(aucune parole détectée)"
        case .text(let text): text
        case .summary(let summary, _): "✨ Résumé : \(summary)"
        }
    }
}

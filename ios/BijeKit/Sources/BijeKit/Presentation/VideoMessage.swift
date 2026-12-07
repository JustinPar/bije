import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// Rules and texts of video messages (spec 2026-11-12-video-messages-design.md), shared by the composer, the
/// compression, the bubble and every preview. Shared cases: `contract/cases/videos.json`.
public enum VideoMessage {
    /// 5 minutes and a margin for rounding, like voice messages: the server's `MAX_VIDEO_MS`.
    public static let maxMs = 305_000
    /// 100 MB, decimal: the server's `MAX_VIDEO_BYTES`.
    public static let maxBytes = 100_000_000
    /// The compressed video's longest side, and its poster's.
    public static let maxSide = 1280
    /// H.264 picture and AAC sound of the compressed video, in bits per second.
    public static let videoBitRate = 2_000_000
    public static let audioBitRate = 128_000
    /// The poster is the picture at 0.5 s (the first one in a shorter video).
    public static let posterSeconds = 0.5
    /// The type every video is stored and sent under.
    public static let mime = "video/mp4"

    /// « 0:42 », « 5:05 »: minutes and seconds, rounded to the nearest second, half up (the voice messages' rule).
    public static func duration(ms: Int) -> String {
        let seconds = max(0, (ms + 500) / 1000)
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }

    /// List preview, quote, local notification, search: « 🎬 Vidéo (0:42) », or « 🎬 » and the caption shortened
    /// like a photo's. Without a known length: « 🎬 Vidéo ».
    public static func preview(body: String, durationMs: Int?) -> String {
        let plain = MarkdownDocument.cached(body).plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !plain.isEmpty { return "🎬 \(plain)" }
        guard let durationMs else { return "🎬 Vidéo" }
        return "🎬 Vidéo (\(duration(ms: durationMs)))"
    }

    /// VoiceOver: « Vidéo, 0:42 », then the caption.
    public static func spoken(_ video: VideoDTO?, caption: String) -> String {
        var text = video.map { "Vidéo, \(duration(ms: $0.durationMs))" } ?? "Vidéo"
        let plain = MarkdownDocument.cached(caption).plainText
        if !plain.isEmpty { text += ". \(plain)" }
        return text
    }

    /// A video of this length may be sent.
    public static func isAccepted(durationMs ms: Int) -> Bool { ms <= maxMs }

    /// The compression's output size for a display size (rotation applied): the longest side brought down to
    /// `maxSide`, proportions kept, never enlarged, each side rounded down to an even number (H.264), at least 2.
    /// nil for a size that is not one.
    public static func targetSize(width: Int, height: Int) -> (width: Int, height: Int)? {
        guard width > 0, height > 0 else { return nil }
        let longest = max(width, height)
        var w = width, h = height
        if longest > maxSide {
            w = width * maxSide / longest
            h = height * maxSide / longest
        }
        return (max(2, w - w % 2), max(2, h - h % 2))
    }

    /// The bubble's size: the video's proportions within the photos' bounds; 16:9 when its size is unknown.
    public static func bubbleSize(width: Int, height: Int) -> CGSize {
        BubbleImageSize.fitted(width: width, height: height) ?? CGSize(width: 240, height: 135)
    }

    /// Refused before the compression: longer than `maxMs`.
    public static func check(durationMs: Int) throws {
        if !isAccepted(durationMs: durationMs) { throw VideoMessageError.tooLong }
    }

    /// Refused after the compression: more than `maxBytes` (or nothing in it).
    public static func check(size: Int) throws {
        if size > maxBytes { throw VideoMessageError.tooLarge }
        if size <= 0 { throw VideoMessageError.preparationFailed }
    }

    /// The viewer's text when the video cannot be played.
    public static let playbackFailed = "Impossible de lire la vidéo."

    // MARK: Sending progress (#355)

    /// What the pending bubble shows while its video is sent.
    public enum UploadPhase: Equatable, Sendable {
        /// The activity indicator: nothing counted yet (an app relaunched, a retry before its first byte), or every
        /// byte sent and the server's answer awaited.
        case working
        /// The ring filled to `percent`, and « 42 % » in the length's pill.
        case sending(percent: Int)
    }

    /// The share of a video's upload sent: `floor(sent × 100 / total)`, within 0–100; 0 when the total is unknown
    /// (`upload_progress` of `contract/cases/videos.json`).
    public static func uploadPercent(sent: Int64, total: Int64) -> Int {
        guard total > 0, sent > 0 else { return 0 }
        return Int(min(100, sent * 100 / total))
    }

    /// The same from the fraction the upload reports (`sent / total`, `Outbox`'s `onProgress`). The tiny margin
    /// takes back what the division in floating point lost (0.29 × 100 = 28.999…).
    public static func uploadPercent(fraction: Double) -> Int {
        guard fraction.isFinite, fraction > 0 else { return 0 }
        return min(100, Int((fraction * 100 + 1e-9).rounded(.down)))
    }

    /// The ring and its percentage while bytes leave; the activity indicator before the first one is counted
    /// (`fraction` nil) and once all of them are sent.
    public static func uploadPhase(fraction: Double?) -> UploadPhase {
        guard let fraction else { return .working }
        let percent = uploadPercent(fraction: fraction)
        return percent >= 100 ? .working : .sending(percent: percent)
    }

    /// « 42 % », with the narrow no-break space French puts before the sign.
    public static func uploadLabel(percent: Int) -> String { "\(percent)\u{202F}%" }

    /// VoiceOver, on the ring: « Envoi de la vidéo, 42 % ».
    public static func uploadSpoken(percent: Int) -> String { "Envoi de la vidéo, \(uploadLabel(percent: percent))" }

    // MARK: Choosing (#357)

    /// A film of the photo library or of the system's picker, by the types it offers: a Live Photo also offers its
    /// film (`com.apple.quicktime-movie`) beside its picture, and stays a photo.
    public static func isVideo(contentTypes: [UTType]) -> Bool {
        if contentTypes.contains(where: { $0.conforms(to: .image) || $0.conforms(to: .livePhoto) }) { return false }
        return contentTypes.contains { $0.conforms(to: .movie) }
    }
}

/// Why a chosen video is not offered for sending.
public enum VideoMessageError: Error, Equatable, Sendable {
    /// Longer than `VideoMessage.maxMs`.
    case tooLong
    /// The app cannot read it (no video track, unknown format, the copy failed).
    case unreadable
    /// More than `VideoMessage.maxBytes` once compressed.
    case tooLarge
    /// The compression failed.
    case preparationFailed
}

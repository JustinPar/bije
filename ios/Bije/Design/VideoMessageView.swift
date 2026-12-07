import BijeKit
import SwiftUI

/// A video message inside its bubble (spec 2026-11-12-video-messages-design.md): its poster (`/media/{id}/thumb`) at
/// the video's proportions, within the photos' bounds (16:9 when its size is unknown), a white ▶︎ on a dark disc in
/// the middle, the length on a dark pill bottom left. Without a poster, a dark grey. While it is sent, the local
/// poster and, in place of ▶︎, a ring that fills as the bytes leave with « 42 % » in the pill (#355), or an activity
/// indicator before the first byte is counted and once all are sent. A tap opens the player. The caption is drawn
/// under it by the bubble, like a photo's.
struct VideoMessageView: View {
    let message: MessageRecord
    /// The poster waiting in the outbox while the video is sent.
    var pendingPoster: Data? = nil
    /// The upload's fraction while the video leaves (`LiveSession.uploads`), nil before its first byte and after.
    var uploadFraction: Double? = nil
    var isSaved = false
    /// The message menu's copy of the bubble: inert.
    var isPreview = false
    var onOpen: (String) -> Void = { _ in }

    private var video: VideoDTO? { message.video }
    private var duration: String? { video.map { VideoMessage.duration(ms: $0.durationMs) } }
    /// The share sent, while the ring shows (pending, some bytes counted, not all).
    private var sendingPercent: Int? {
        guard message.status == .pending, case .sending(let percent) = VideoMessage.uploadPhase(fraction: uploadFraction)
        else { return nil }
        return percent
    }
    /// The pill: « 42 % » while the video leaves, else its length.
    private var pillText: String? { sendingPercent.map { VideoMessage.uploadLabel(percent: $0) } ?? duration }
    /// Confirmed by the server: it can be played.
    private var playableId: String? { message.status == .sent ? message.mediaId : nil }

    var body: some View {
        let size = VideoMessage.bubbleSize(width: video?.width ?? 0, height: video?.height ?? 0)
        Group {
            if let mediaId = playableId, !isPreview {
                Button { onOpen(mediaId) } label: { picture }
                    .buttonStyle(.plain)
                    .accessibilityLabel(["Vidéo", duration, "toucher pour lire"].compactMap { $0 }.joined(separator: ", "))
            } else {
                picture.accessibilityLabel(["Vidéo", duration].compactMap { $0 }.joined(separator: ", "))
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .topTrailing) {
            if isSaved { SavedBadge().padding(6) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.thumbnail, style: .continuous))
        .accessibilityIdentifier("bubble.video")
    }

    private var picture: some View {
        ZStack {
            poster
            centre
        }
        .overlay(alignment: .bottomLeading) {
            if let pillText { VideoDurationPill(text: pillText).padding(6) }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var poster: some View {
        if message.status != .sent, let pendingPoster, let image = PlatformImage(data: pendingPoster) {
            Image(platformImage: image).resizable().scaledToFill()
        } else if let mediaId = message.mediaId, video?.poster == true {
            MediaImage(mediaId: mediaId, thumbnail: true, contentMode: .fill)
        } else {
            VideoMessageView.noPoster
        }
    }

    @ViewBuilder private var centre: some View {
        switch message.status {
        case .pending:
            if let percent = sendingPercent {
                ProgressRing(fraction: Double(percent) / 100, label: VideoMessage.uploadSpoken(percent: percent))
            } else {
                ProgressView()
                    .tint(.white)
                    .frame(width: 48, height: 48)
                    .background(.black.opacity(0.45), in: Circle())
                    .accessibilityLabel("Envoi de la vidéo")
            }
        case .failed:
            EmptyView()
        case .sent:
            VideoPlayBadge(size: 48)
        }
    }

    /// The bubble without a poster.
    static let noPoster = Color(white: 0.18)
}

/// ▶︎ in white on a translucent dark disc, over a video's poster.
struct VideoPlayBadge: View {
    var size: CGFloat = 48

    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(.white)
            .offset(x: size * 0.04)
            .frame(width: size, height: size)
            .background(.black.opacity(0.45), in: Circle())
            .accessibilityHidden(true)
    }
}

/// A video's length on a dark pill (« 1:05 »).
struct VideoDurationPill: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.black.opacity(0.55), in: Capsule())
            .accessibilityHidden(true)
    }
}

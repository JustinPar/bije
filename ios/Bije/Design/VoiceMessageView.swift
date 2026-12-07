import BijeKit
import SwiftUI

/// A voice message inside its bubble (#14): ▶︎, a bar to tap, the length (the position while
/// playing), then the transcript, or the summary past a minute with « Voir la transcription ».
/// Expired audio: « Audio expiré » instead of the player, and the whole transcript.
struct VoiceMessageView: View {
    let message: MessageRecord
    let textColor: Color
    let metaColor: Color
    @Binding var showsFullTranscript: Bool
    @Environment(VoicePlayer.self) private var player: VoicePlayer?

    private var mediaId: String? { message.mediaId }
    private var isExpired: Bool { message.voice?.audioExpired == true || player?.isExpired(mediaId) == true }
    private var isCurrent: Bool { mediaId != nil && player?.currentId == mediaId }
    private var isPlaying: Bool { isCurrent && player?.isPlaying == true }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            if isExpired {
                Label("Audio expiré", systemImage: "waveform.slash")
                    .font(.footnote)
                    .foregroundStyle(metaColor)
                    .accessibilityIdentifier("bubble.voice.expired")
            } else {
                controls
            }
            transcript
        }
        .frame(minWidth: 200, alignment: .leading)
    }

    private var controls: some View {
        HStack(spacing: Theme.Spacing.s) {
            Button {
                if let mediaId { player?.toggle(mediaId: mediaId) }
            } label: {
                Group {
                    if isCurrent && player?.isLoading == true {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.title3)
                    }
                }
                .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(mediaId == nil || player == nil)
            .accessibilityLabel(isPlaying ? "Pause" : "Écouter le vocal")
            .accessibilityIdentifier("bubble.voice.play")
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(textColor.opacity(0.3))
                    Capsule().fill(textColor).frame(width: proxy.size.width * (isCurrent ? player?.progress ?? 0 : 0))
                }
                .frame(height: 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { location in
                    if let mediaId { player?.seek(mediaId: mediaId, to: location.x / max(proxy.size.width, 1)) }
                }
            }
            .frame(height: 28)
            .accessibilityHidden(true)
            Text(Voice.duration(ms: isCurrent ? player?.positionMs ?? 0 : message.voice?.durationMs ?? 0))
                .font(Theme.Typography.messageMeta)
                .monospacedDigit()
                .foregroundStyle(metaColor)
        }
    }

    @ViewBuilder private var transcript: some View {
        let state = Voice.transcript(message.voice, expired: isExpired)
        switch state {
        case .summary(_, let full):
            Text(state.line)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("bubble.voice.transcript")
            if showsFullTranscript {
                Text(full).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            Button(showsFullTranscript ? "Masquer la transcription" : "Voir la transcription") {
                showsFullTranscript.toggle()
            }
            .buttonStyle(.plain)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(metaColor)
            .accessibilityIdentifier("bubble.voice.more")
        case .text:
            Text(state.line)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("bubble.voice.transcript")
        default:
            Text(state.line)
                .font(.subheadline)
                .italic()
                .foregroundStyle(metaColor)
                .accessibilityIdentifier("bubble.voice.transcript")
        }
    }
}

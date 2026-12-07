import AVFoundation
import AVKit
import BijeKit
import Combine
import SwiftUI

/// A video message full screen (spec 2026-11-12-video-messages-design.md): read while it downloads (`GET /media/{id}`
/// by ranges, with the token in the asset's headers), playing at once with the system's controls (AirPlay and
/// picture in picture where the system offers them). ✕, Escape or a pull down closes it; « Enregistrer la vidéo »
/// saves it (Photos on the iPhone, a `video.mp4` on the Mac).
struct VideoViewer: View {
    let mediaId: String
    let baseURL: URL
    /// The session's token, read when the viewer opens.
    let token: String?
    /// Saved (to Photos, or to a file on the Mac).
    var onSaved: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var error: String?
    @State private var saving = false
    @State private var savedText: String?
    /// How far a pull down has gone (iPhone).
    @State private var pull: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if failed {
                Text(VideoMessage.playbackFailed)
                    .foregroundStyle(.white)
                    .padding(Theme.Spacing.l)
                    .accessibilityIdentifier("videoViewer.failed")
            } else if let player {
                VideoPlayer(player: player)
                    .accessibilityIdentifier("videoViewer.player")
            } else {
                ProgressView().tint(.white)
            }
        }
        .offset(y: pull)
        #if os(iOS)
        // A pull down closes, like the photos' viewer; the player's own controls keep their touches.
        .simultaneousGesture(
            DragGesture(minimumDistance: 30)
                .onChanged { value in
                    let drag = value.translation
                    pull = drag.height > 0 && drag.height > abs(drag.width) ? drag.height : 0
                }
                .onEnded { _ in
                    if pull > 120 {
                        dismiss()
                    } else {
                        withAnimation(.easeOut(duration: 0.2)) { pull = 0 }
                    }
                }
        )
        #endif
        .overlay(alignment: .top) { buttons }
        .savedBanner($savedText)
        .errorAlert($error)
        .task { await play() }
        .onDisappear {
            player?.pause()
            Self.releaseAudioSession()
        }
    }

    private var buttons: some View {
        HStack {
            if saving {
                ProgressView()
                    .tint(.white)
                    .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
            } else {
                Button(action: save) { Image(systemName: PhotoSaver.systemImage) }
                    .buttonStyle(ViewerButtonStyle())
                    .accessibilityLabel(VideoSaver.actionTitle)
                    .accessibilityIdentifier("videoViewer.save")
            }
            Spacer()
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(ViewerButtonStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Fermer")
                .accessibilityIdentifier("videoViewer.close")
        }
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.top, Theme.Spacing.s)
    }

    /// Streams the video from the server, the token in the request's headers (the server takes no other way).
    private func play() async {
        let url = MediaAuth.url(baseURL: baseURL, mediaId: mediaId, thumbnail: false)
        var options: [String: Any] = [:]
        if let token { options["AVURLAssetHTTPHeaderFieldsKey"] = ["Authorization": "Bearer \(token)"] }
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        let player = AVPlayer(playerItem: item)
        Self.activateAudioSession()
        self.player = player
        player.play()
        for await status in item.publisher(for: \.status).values where status == .failed {
            failed = true
            player.pause()
            break
        }
    }

    private func save() {
        saving = true
        run(reportingTo: $error) {
            defer { saving = false }
            let outcome = try await VideoSaver.save(mediaId: mediaId, baseURL: baseURL, token: token)
            if outcome != .cancelled { onSaved?() }
            if outcome == .savedToPhotos { savedText = "Vidéo enregistrée" }
        }
    }

    /// The iPhone: the sound plays even with the silent switch on, like any video.
    private static func activateAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        #endif
    }

    private static func releaseAudioSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

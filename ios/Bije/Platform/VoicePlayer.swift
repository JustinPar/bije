import AVFoundation
import BijeKit
import Foundation
import Observation

/// Plays the voice messages of one conversation (#14), one at a time: starting one stops the other,
/// leaving the conversation stops it. The file is downloaded once (`VoiceAudio`), then played locally.
@MainActor @Observable
final class VoicePlayer: NSObject {
    /// The media id playing or paused.
    private(set) var currentId: String?
    private(set) var isPlaying = false
    private(set) var isLoading = false
    /// Position in the current message, 0...1, and in milliseconds.
    private(set) var progress: Double = 0
    private(set) var positionMs = 0
    /// Media whose file the server no longer has, learnt from a 410.
    private(set) var expired: Set<String> = []
    /// « Impossible de lire ce vocal. », shown once by the conversation's alert.
    var error: String?
    /// A take is being recorded or listened to: bubbles do not play meanwhile.
    var isBlocked = false

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var baseURL: URL?
    @ObservationIgnored private var tokens: TokenStore?
    /// Where a tap on the bar of a message not loaded yet asked to start.
    @ObservationIgnored private var startFraction: Double = 0
    /// The audio session was activated for playback and not given back yet.
    @ObservationIgnored private var sessionActive = false

    func configure(baseURL: URL, tokens: TokenStore) {
        self.baseURL = baseURL
        self.tokens = tokens
    }

    func isExpired(_ mediaId: String?) -> Bool {
        mediaId.map { expired.contains($0) } ?? false
    }

    /// ▶︎ / ⏸ of a bubble.
    func toggle(mediaId: String) {
        guard !isBlocked else { return }
        if currentId == mediaId, let player {
            if player.isPlaying {
                player.pause()
                isPlaying = false
                stopTicker()
            } else {
                activateSession()
                isPlaying = player.play()
                startTicker()
            }
            return
        }
        // Still loading this very message: the tap changes nothing.
        if currentId == mediaId, isLoading { return }
        stop()
        guard let baseURL else { return }
        currentId = mediaId
        isLoading = true
        let token = tokens?.token()
        loading = Task { [weak self] in
            do {
                let file = try await VoiceAudio.load(mediaId: mediaId, baseURL: baseURL, token: token, cache: VoiceAudio.cache(for: baseURL))
                self?.play(file: file, mediaId: mediaId)
            } catch VoiceAudioError.expired {
                self?.failed(mediaId: mediaId, expired: true)
            } catch {
                self?.failed(mediaId: mediaId, expired: false)
            }
        }
    }

    /// A tap on the bar: moves the current message there, or starts another one from there.
    func seek(mediaId: String, to fraction: Double) {
        let fraction = min(max(fraction, 0), 1)
        guard currentId == mediaId, let player else {
            toggle(mediaId: mediaId)
            startFraction = fraction
            return
        }
        player.currentTime = player.duration * fraction
        update()
    }

    func stop() {
        loading?.cancel()
        loading = nil
        player?.stop()
        player = nil
        stopTicker()
        currentId = nil
        isPlaying = false
        isLoading = false
        progress = 0
        positionMs = 0
        startFraction = 0
        releaseSession()
    }

    private func play(file: URL, mediaId: String) {
        guard currentId == mediaId else { return }
        isLoading = false
        guard let player = try? AVAudioPlayer(contentsOf: file) else { return failed(mediaId: mediaId, expired: false) }
        player.delegate = self
        player.currentTime = player.duration * startFraction
        startFraction = 0
        self.player = player
        activateSession()
        isPlaying = player.play()
        startTicker()
        update()
    }

    private func failed(mediaId: String, expired: Bool) {
        guard currentId == mediaId else { return }
        if expired { self.expired.insert(mediaId) } else { error = "Impossible de lire ce vocal." }
        stop()
    }

    private func startTicker() {
        stopTicker()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func update() {
        guard let player, player.duration > 0 else { return }
        progress = player.currentTime / player.duration
        positionMs = Int(player.currentTime * 1000)
    }

    /// Plays even with the iPhone's silent switch on, like a call. A recording sets its own category
    /// and puts back the one it found, so playback only claims the session while it plays.
    private func activateSession() {
        #if os(iOS)
        guard !isBlocked else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        sessionActive = true
        #endif
    }

    private func releaseSession() {
        #if os(iOS)
        // While a take is being made the recorder owns the session: never deactivate it from here.
        guard sessionActive, !isBlocked else { return }
        sessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

extension VoicePlayer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}

import AVFoundation
import BijeKit
import Foundation
import Observation

/// Records one voice message at a time (#14): AAC in an .m4a, 44.1 kHz mono 48 kbit/s, stopped by
/// itself at `Voice.maxMs`. « ⏸ » ends the take and keeps it for listening (`review`); « Envoyer »
/// hands its bytes over; « Supprimer » or leaving the conversation drops it.
@MainActor @Observable
final class VoiceRecorder: NSObject {
    enum Phase: Equatable { case idle, recording, review }

    private(set) var phase: Phase = .idle
    /// Time recorded so far, then the take's length once it is over.
    private(set) var elapsedMs = 0
    /// The finished take is playing (« ▶︎ » of the bar).
    private(set) var isListening = false

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var takePlayer: AVAudioPlayer?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var ticker: Timer?
    #if os(iOS)
    /// The audio session as it was before recording, put back when the take ends.
    @ObservationIgnored private var previousSession: (category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                                                      options: AVAudioSession.CategoryOptions)?
    @ObservationIgnored private var interruption: NSObjectProtocol?
    #endif

    private static let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 48_000,
    ]

    /// The microphone permission, in the camera's three steps (open, ask, explain).
    static var access: CameraAccess {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .authorized
        case .undetermined: .notDetermined
        default: .denied
        }
    }

    static func requestAccess() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// Needs the permission. Throws when the microphone cannot be opened.
    func start() throws {
        discard()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        previousSession = (session.category, session.mode, session.categoryOptions)
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {
            restoreSession()
            throw error
        }
        // A call or an alarm takes the microphone: the take so far is kept, ready to listen to or send.
        interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            MainActor.assumeIsolated { self?.pause() }
        }
        #endif
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
        let recorder: AVAudioRecorder
        do {
            recorder = try AVAudioRecorder(url: url, settings: Self.settings)
            recorder.delegate = self
            guard recorder.record(forDuration: TimeInterval(Voice.maxMs) / 1000) else {
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            #if os(iOS)
            restoreSession()
            #endif
            throw error
        }
        self.recorder = recorder
        fileURL = url
        elapsedMs = 0
        phase = .recording
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// « ⏸ »: the take ends here and can be listened to.
    func pause() {
        guard phase == .recording else { return }
        recorder?.stop()
        finished()
    }

    /// « ▶︎ » / « ⏸ » once paused: plays the take from its start.
    func toggleListening() {
        guard phase == .review, let fileURL else { return }
        if let takePlayer, takePlayer.isPlaying {
            takePlayer.pause()
            isListening = false
            return
        }
        if takePlayer == nil {
            takePlayer = try? AVAudioPlayer(contentsOf: fileURL)
            takePlayer?.delegate = self
        }
        isListening = takePlayer?.play() ?? false
    }

    /// « Envoyer »: the take's file and length, nil when shorter than `Voice.minMs` (it is dropped). The
    /// caller reads the file (off the main actor) and deletes it.
    func finish() -> (url: URL, durationMs: Int)? {
        pause()
        guard let url = fileURL, Voice.isSendable(durationMs: elapsedMs) else { discard(); return nil }
        let take = (url: url, durationMs: elapsedMs)
        fileURL = nil                     // handed over: `discard` must not delete it
        discard()
        return take
    }

    /// « Supprimer », leaving the conversation: nothing is kept.
    func discard() {
        ticker?.invalidate()
        ticker = nil
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        takePlayer?.stop()
        takePlayer = nil
        isListening = false
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        fileURL = nil
        elapsedMs = 0
        guard phase != .idle else { return }
        phase = .idle
        #if os(iOS)
        restoreSession()
        #endif
    }

    #if os(iOS)
    /// Deactivates the session and puts back the category it had before the take.
    private func restoreSession() {
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        if let previous = previousSession {
            try? session.setCategory(previous.category, mode: previous.mode, options: previous.options)
        }
        previousSession = nil
    }
    #endif

    private func tick() {
        guard phase == .recording, let recorder else { return }
        elapsedMs = min(Voice.maxMs, Int(recorder.currentTime * 1000))
    }

    /// Stopped by « ⏸ », by `finish`, or by itself at 5:00: the file's own length wins.
    private func finished() {
        guard phase == .recording else { return }
        ticker?.invalidate()
        ticker = nil
        if let fileURL, let player = try? AVAudioPlayer(contentsOf: fileURL), player.duration > 0 {
            elapsedMs = min(Voice.maxMs, Int((player.duration * 1000).rounded()))
        }
        phase = .review
    }
}

extension VoiceRecorder: AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    /// 5:00 reached (`record(forDuration:)`), or a stop already handled by `finished()`.
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.isListening = false }
    }
}

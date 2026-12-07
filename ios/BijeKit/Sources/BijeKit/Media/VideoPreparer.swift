#if canImport(AVFoundation)
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A chosen video, read before its compression: its length and display size. Refused at once when it is longer than
/// 5 minutes or cannot be read (spec 2026-11-12-video-messages-design.md).
public struct VideoSource: @unchecked Sendable {
    public let asset: AVURLAsset
    public let durationMs: Int
    /// The size as shown, the track's rotation applied.
    public let displayWidth: Int
    public let displayHeight: Int
    let videoTrack: AVAssetTrack
    let audioTrack: AVAssetTrack?
    /// The sound's channels (1 for mono), 2 when unknown.
    let audioChannels: Int
    let transform: CGAffineTransform
    /// The track's rotation is a quarter turn: its frames are stored on their side.
    let isQuarterTurn: Bool
}

/// Compresses a chosen video for sending: H.264 and AAC in an MP4, longest side at most 1280 (never enlarged),
/// about 2 Mbit/s for the picture and 128 kbit/s for the sound, `moov` first. Its poster is the picture at 0.5 s (the
/// first one in a shorter video), rotation applied, longest side at most 1280, in JPEG. Cancelling the task that
/// runs `prepare` stops the compression and deletes what it wrote.
public enum VideoPreparer {
    /// Length and display size; `VideoMessageError.unreadable` or `.tooLong`.
    public static func inspect(_ url: URL) async throws -> VideoSource {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let duration: CMTime
        let videoTracks: [AVAssetTrack]
        let audioTracks: [AVAssetTrack]
        let naturalSize: CGSize
        let transform: CGAffineTransform
        do {
            duration = try await asset.load(.duration)
            videoTracks = try await asset.loadTracks(withMediaType: .video)
            audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard let track = videoTracks.first else { throw VideoMessageError.unreadable }
            (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
        } catch {
            throw VideoMessageError.unreadable
        }
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0, naturalSize.width > 0, naturalSize.height > 0,
              let videoTrack = videoTracks.first else { throw VideoMessageError.unreadable }
        let durationMs = Int((seconds * 1000).rounded())
        try VideoMessage.check(durationMs: durationMs)
        var audioChannels = 2
        if let audio = audioTracks.first, let description = try? await audio.load(.formatDescriptions).first,
           let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description) {
            audioChannels = Int(basic.pointee.mChannelsPerFrame)
        }
        let shown = CGRect(origin: .zero, size: naturalSize).applying(transform)
        return VideoSource(asset: asset, durationMs: durationMs,
                           displayWidth: Int(abs(shown.width).rounded()), displayHeight: Int(abs(shown.height).rounded()),
                           videoTrack: videoTrack, audioTrack: audioTracks.first, audioChannels: audioChannels,
                           transform: transform,
                           isQuarterTurn: abs(transform.b) > abs(transform.a))
    }

    /// The poster, in JPEG; nil when no picture can be read.
    public static func poster(of source: VideoSource) async -> Data? {
        let generator = AVAssetImageGenerator(asset: source.asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: VideoMessage.maxSide, height: VideoMessage.maxSide)
        let seconds = Double(source.durationMs) / 1000 > VideoMessage.posterSeconds ? VideoMessage.posterSeconds : 0
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        let image: CGImage
        do {
            image = try await generator.image(at: time).image
        } catch {
            guard seconds > 0, let first = try? await generator.image(at: .zero).image else { return nil }
            image = first
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// Compresses `source` into a new folder of `directory`, makes its poster, and checks the size (100 MB at most).
    /// `poster`: one already made for the composer, reused.
    public static func prepare(_ source: VideoSource, poster: Data? = nil,
                               directory: URL = StagedVideo.defaultDirectory) async throws -> StagedVideo {
        guard let target = VideoMessage.targetSize(width: source.displayWidth, height: source.displayHeight) else {
            throw VideoMessageError.unreadable
        }
        let destination: URL
        do {
            destination = try StagedVideo.makeDestination(in: directory)
        } catch {
            throw VideoMessageError.preparationFailed
        }
        do {
            // The encoder works on the stored frames: on their side for a quarter turn, the transform turns them back.
            let encoded = source.isQuarterTurn ? (width: target.height, height: target.width) : target
            let transcoder = try VideoTranscoder(source: source, width: encoded.width, height: encoded.height,
                                                 destination: destination)
            try await transcoder.run()
            try Task.checkCancellation()
            let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try VideoMessage.check(size: size)
            var picture = poster
            if picture == nil { picture = await Self.poster(of: source) }
            try Task.checkCancellation()
            return StagedVideo(url: destination, poster: picture,
                               video: VideoDTO(durationMs: source.durationMs, width: target.width, height: target.height,
                                               size: size, mime: VideoMessage.mime, poster: picture != nil))
        } catch {
            StagedVideo.discard(destination)
            if error is CancellationError { throw error }
            if let error = error as? VideoMessageError { throw error }
            throw VideoMessageError.preparationFailed
        }
    }
}

/// One compression: an `AVAssetReader` decodes the tracks, an `AVAssetWriter` encodes them, each track pumped on
/// one queue. Cancelling the task cancels both.
private final class VideoTranscoder: @unchecked Sendable {
    private let reader: AVAssetReader
    private let writer: AVAssetWriter
    private let pairs: [(output: AVAssetReaderOutput, input: AVAssetWriterInput)]
    /// Serializes the pumps, the end and a cancel: `started` and `finished` are only touched on it.
    private let queue = DispatchQueue(label: "com.riento.bije.video-transcoder")
    private let group = DispatchGroup()
    /// The pumps are running.
    private var started = false
    /// Per pair: its track is over, so a late call of its pump does nothing.
    private var finished: [Bool] = []
    /// The task was cancelled: the end says so, rather than a failure.
    private let cancelRequested = Flag()

    init(source: VideoSource, width: Int, height: Int, destination: URL) throws {
        reader = try AVAssetReader(asset: source.asset)
        writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        // `moov` at the start: playback starts before the whole file is read.
        writer.shouldOptimizeForNetworkUse = true

        var pairs: [(output: AVAssetReaderOutput, input: AVAssetWriterInput)] = []
        // Decoded into SDR BT.709 (#357): an HDR film (HLG, Dolby Vision) is tone mapped by the reader, rather than
        // its 10-bit HLG values written as 8-bit BT.709 (washed-out colours). The reader's outputs take the color
        // properties for that conversion; an SDR film is unchanged.
        let videoOutput = AVAssetReaderTrackOutput(track: source.videoTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        videoOutput.alwaysCopiesSampleData = false
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoScalingModeKey: AVVideoScalingModeResize,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: VideoMessage.videoBitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = source.transform
        guard reader.canAdd(videoOutput), writer.canAdd(videoInput) else { throw VideoMessageError.preparationFailed }
        reader.add(videoOutput)
        writer.add(videoInput)
        pairs.append((output: videoOutput, input: videoInput))

        if let audioTrack = source.audioTrack {
            // Mono stays mono; anything else becomes stereo, at 44.1 kHz.
            let channels = source.audioChannels == 1 ? 1 : 2
            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
            let layoutData = withUnsafeBytes(of: layout) { Data($0) }
            let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: channels,
                AVChannelLayoutKey: layoutData,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            audioOutput.alwaysCopiesSampleData = false
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: channels,
                AVChannelLayoutKey: layoutData,
                AVEncoderBitRateKey: VideoMessage.audioBitRate,
            ])
            audioInput.expectsMediaDataInRealTime = false
            // A sound track that cannot be read or written is left out: the video still goes.
            if reader.canAdd(audioOutput), writer.canAdd(audioInput) {
                reader.add(audioOutput)
                writer.add(audioInput)
                pairs.append((output: audioOutput, input: audioInput))
            }
        }
        self.pairs = pairs
    }

    func run() async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async { self.start(continuation) }
            }
        } onCancel: {
            cancel()
        }
    }

    /// A pump waiting for its input may never be called again once the reader is cancelled (and a reader that is
    /// no longer reading must not be asked for samples): each track is ended here, then the end cancels the writing.
    private func cancel() {
        cancelRequested.value = true
        queue.async {
            // Not started yet: `start` sees the flag.
            guard self.started else { return }
            if self.reader.status == .reading { self.reader.cancelReading() }
            for index in self.pairs.indices { self.finish(index) }
        }
    }

    /// On `queue`, like everything that touches the reader, the writer and `finished`.
    private func start(_ continuation: CheckedContinuation<Void, Error>) {
        guard !cancelRequested.value else {
            continuation.resume(throwing: CancellationError())
            return
        }
        guard reader.startReading() else {
            continuation.resume(throwing: VideoMessageError.unreadable)
            return
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            continuation.resume(throwing: VideoMessageError.preparationFailed)
            return
        }
        writer.startSession(atSourceTime: .zero)
        started = true
        finished = Array(repeating: false, count: pairs.count)
        for index in pairs.indices {
            group.enter()
            // Weak: the input keeps its block, the transcoder keeps the input.
            pairs[index].input.requestMediaDataWhenReady(on: queue) { [weak self] in self?.pump(index) }
        }
        group.notify(queue: queue) { [self] in
            guard reader.status != .failed, reader.status != .cancelled, writer.status == .writing else {
                if writer.status == .writing { writer.cancelWriting() }
                if cancelRequested.value {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(throwing: VideoMessageError.preparationFailed)
                }
                return
            }
            writer.finishWriting { [self] in
                if writer.status == .completed {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: VideoMessageError.preparationFailed)
                }
            }
        }
    }

    /// Feeds one track while its input takes more; on `queue`.
    private func pump(_ index: Int) {
        guard !finished[index] else { return }
        let pair = pairs[index]
        while pair.input.isReadyForMoreMediaData {
            // nil once the track is read, and after a failure.
            guard let sample = pair.output.copyNextSampleBuffer() else {
                finish(index)
                return
            }
            if !pair.input.append(sample) {
                // The writer failed: the other track's pump may never be called again, it ends too.
                reader.cancelReading()
                for other in pairs.indices { finish(other) }
                return
            }
        }
    }

    /// A track is over (read, failed or cancelled): once only; on `queue`.
    private func finish(_ index: Int) {
        guard !finished[index] else { return }
        finished[index] = true
        pairs[index].input.markAsFinished()
        group.leave()
    }

    /// Set when the task is cancelled (from any thread).
    private final class Flag: @unchecked Sendable {
        var value = false
    }
}
#endif

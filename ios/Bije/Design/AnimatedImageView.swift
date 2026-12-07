import BijeKit
import Nuke
import SwiftUI

/// Where an animated image comes from: a URL of the server (through Nuke: the token, the disk cache) or
/// bytes not sent yet.
/// Pending bytes are identified by the message's client id only: a 15 MB blob is never compared or hashed.
enum AnimatedSource: Hashable {
    case url(URL)
    case data(id: String, Data)

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.url(let a), .url(let b)): a == b
        case (.data(let a, _), .data(let b, _)): a == b
        default: false
        }
    }

    func hash(into hasher: inout Hasher) {
        switch self {
        case .url(let url): hasher.combine(0); hasher.combine(url)
        case .data(let id, _): hasher.combine(1); hasher.combine(id)
        }
    }
}

/// An animated GIF or WebP (#13) drawn with ImageIO: frames are decoded off the main thread, one at a time,
/// at the drawn size. `playing == false` shows the first frame. Until the bytes are read, `placeholder`
/// (the JPEG thumbnail).
struct AnimatedImageView<Placeholder: View>: View {
    let source: AnimatedSource
    var playing: Bool
    var contentMode: ContentMode = .fit
    /// Longest side decoded, in pixels; nil for `AnimatedFrames.defaultMaxPixelSize` (the viewer).
    var maxPixelSize: Int?
    var onImageSize: ((CGSize) -> Void)?
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var frames: AnimatedFrames?
    @State private var currentFrame: CGImage?

    var body: some View {
        Group {
            if let currentFrame {
                Image(decorative: currentFrame, scale: 1).resizable().aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: source) { await load() }
        // Off screen (a picker cell scrolled away) the decoded frames are released; `.task` restarts on appear and reloads them.
        .onDisappear { frames = nil; currentFrame = nil }

        .task(id: PlaybackKey(playing: playing, loaded: frames != nil)) { await play() }
    }

    private struct PlaybackKey: Equatable {
        let playing: Bool
        let loaded: Bool
    }

    private func load() async {
        let data: Data
        switch source {
        case .data(_, let bytes):
            data = bytes
        case .url(let url):
            guard let loaded = try? await ImagePipeline.shared.data(for: ImageRequest(url: url)).0 else { return }
            data = loaded
        }
        let maxPixelSize = maxPixelSize
        let decoded = await Task.detached(priority: .userInitiated) { () -> (AnimatedFrames, CGImage?)? in
            guard let frames = AnimatedFrames(data: data, maxPixelSize: maxPixelSize) else { return nil }
            return (frames, frames.image(at: 0))
        }.value
        guard !Task.isCancelled else { return }
        frames = decoded?.0
        currentFrame = decoded?.1
        if let decoded { onImageSize?(CGSize(width: decoded.0.pixelWidth, height: decoded.0.pixelHeight)) }
    }

    /// Sleeps the frame's delay, decodes the next one off the main thread, then shows it. Cancelled when
    /// `playing` turns false or the view goes away; a still or one-frame image runs no loop.
    private func play() async {
        guard let frames else { return }
        guard playing, frames.count > 1 else {
            // Paused (no free place): back to the first frame.
            if currentFrame != nil, let first = await Self.decode(frames, 0), !Task.isCancelled { currentFrame = first }
            return
        }
        var index = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(frames.delays[index]))
            guard !Task.isCancelled else { return }
            index = (index + 1) % frames.count
            guard let image = await Self.decode(frames, index), !Task.isCancelled else { return }
            currentFrame = image
        }
    }

    private static func decode(_ frames: AnimatedFrames, _ index: Int) async -> CGImage? {
        await Task.detached(priority: .userInitiated) { frames.image(at: index) }.value
    }
}

/// « GIF » in a corner of an animated bubble.
struct GifBadge: View {
    var body: some View {
        Text(GifText.badge)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityHidden(true)
    }
}

import Foundation

/// A video ready to be sent (spec 2026-11-12-video-messages-design.md): the compressed MP4, written into the app's
/// container (`VideoPreparer`), its poster (a JPEG, nil when none could be made) and what the message will carry. It
/// waits above the composer, then « Envoyer » moves the MP4 into the outbox (`Store.enqueueVideo`).
public struct StagedVideo: Equatable, Sendable {
    /// The MP4, `<staging directory>/<uuid>/video.mp4`.
    public let url: URL
    public let poster: Data?
    /// Length, display size, size in bytes, `poster`.
    public let video: VideoDTO

    public init(url: URL, poster: Data?, video: VideoDTO) {
        self.url = url
        self.poster = poster
        self.video = video
    }

    /// Where prepared videos wait: the temporary directory (the system may empty it once the app is gone).
    public static var defaultDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("StagedVideos", isDirectory: true)
    }

    /// A new, empty folder for one video under `directory`, and the MP4's place in it.
    public static func makeDestination(in directory: URL = defaultDirectory) throws -> URL {
        let folder = directory.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(MediaPurpose.video.fileName, isDirectory: false)
    }

    /// Drops the MP4 (✕, replaced, or once moved into the outbox), and its folder once empty.
    public func discard() {
        Self.discard(url)
    }

    /// The same for a file not staged yet (a compression cancelled or refused).
    public static func discard(_ url: URL) {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: url)
        let folder = url.deletingLastPathComponent()
        if (try? fileManager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? fileManager.removeItem(at: folder)
        }
    }
}

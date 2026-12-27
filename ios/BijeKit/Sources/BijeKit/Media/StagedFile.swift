import Foundation

/// A file chosen for sending, copied into the app's container at once: access to the original (a picker's
/// or a drop's security-scoped URL) does not last. It waits above the composer, then « Envoyer » moves it
/// into the outbox (`Store.enqueueFile`).
public struct StagedFile: Equatable, Sendable {
    /// The copy, `<staging directory>/<uuid>/<name>`.
    public let url: URL
    /// Its name, size and type, as the message will carry them.
    public let file: FileDTO

    init(url: URL, file: FileDTO) {
        self.url = url
        self.file = file
    }

    /// Where chosen files wait: the temporary directory (the system may empty it once the app is gone).
    public static var defaultDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("StagedFiles", isDirectory: true)
    }

    /// The files chosen for one server's conversations: that account's logout deletes them.
    public static func directory(for server: URL) -> URL {
        defaultDirectory.appendingPathComponent(ServerKey.folderName(server), isDirectory: true)
    }

    /// Copies `source` (already accessible: the caller holds its security scope) under `directory`. Refused,
    /// before anything is copied, when it is a folder, empty or larger than `FileAttachment.maxBytes`.
    /// `mime`: the type the system gives the file, nil when it has none.
    public static func stage(copying source: URL, mime: String?, directory: URL = defaultDirectory) throws -> StagedFile {
        try FileAttachment.check(size: try size(of: source))
        let folder = directory.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        let name = source.lastPathComponent.isEmpty ? FileAttachment.defaultName : source.lastPathComponent
        let copy = folder.appendingPathComponent(name, isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: copy)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw FileAttachmentError.unreadable
        }
        // The copy is what will be sent: its size is the one checked and shown.
        let staged = StagedFile(url: copy, file: FileDTO(name: name, size: (try? size(of: copy)) ?? 0,
                                                         mime: mime ?? FileAttachment.defaultMime))
        do {
            try FileAttachment.check(size: staged.file.size)
        } catch {
            staged.discard()
            throw error
        }
        return staged
    }

    /// Drops the copy (✕, replaced, or once moved into the outbox), and its folder once empty.
    public func discard() {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: url)
        let folder = url.deletingLastPathComponent()
        if (try? fileManager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? fileManager.removeItem(at: folder)
        }
    }

    /// Bytes of a regular file; a folder (a package such as a `.pages` document) is not one.
    private static func size(of url: URL) throws -> Int {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize else { throw FileAttachmentError.unreadable }
        return size
    }
}

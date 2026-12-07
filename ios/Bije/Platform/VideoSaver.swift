import BijeKit
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import Photos
#else
import AppKit
#endif

/// « Enregistrer la vidéo » (spec 2026-11-12-video-messages-design.md): `GET /media/{id}` downloaded to a file with
/// the token, then added to Photos on the iPhone, or saved as `video.mp4` where the user places it on the Mac.
@MainActor
enum VideoSaver {
    /// The Mac's item opens a save panel, hence the ellipsis.
    #if os(iOS)
    static let actionTitle = "Enregistrer la vidéo"
    #else
    static let actionTitle = "Enregistrer la vidéo…"
    #endif
    nonisolated static let fileName = "video.mp4"

    static func save(mediaId: String, baseURL: URL, token: String?) async throws -> PhotoSaver.Outcome {
        #if os(iOS)
        guard await PhotoSaver.requestAddAccess() else { throw SavedPhotoError.photosAccessDenied }
        try await saveToPhotos(mediaId: mediaId, baseURL: baseURL, token: token)
        return .savedToPhotos
        #else
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true
        guard await panel.begin() == .OK, let url = panel.url else { return .cancelled }
        let file = try await download(mediaId: mediaId, baseURL: baseURL, token: token)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try await place(file, at: url)
        return .savedToFile
        #endif
    }

    #if os(macOS)
    /// Puts a downloaded video at `destination`, off the main thread: to another volume it is a copy of up to 100 MB,
    /// which used to freeze the window (#357). A file already there goes first (the save panel asked before).
    nonisolated static func place(_ file: URL, at destination: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
            try fileManager.moveItem(at: file, to: destination)
        }.value
    }

    /// The same into `folder`, under `name`, or `name-2`, `name-3`… when taken (several videos saved at once from
    /// « Médias »).
    nonisolated static func place(_ file: URL, in folder: URL, named name: String) async throws {
        try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            let unique = SharedMedia.uniqueFileName(name) { candidate in
                fileManager.fileExists(atPath: folder.appendingPathComponent(candidate).path)
            }
            try fileManager.moveItem(at: file, to: folder.appendingPathComponent(unique))
        }.value
    }
    #endif

    #if os(iOS)
    /// « Enregistrer aussi les vidéos (en Wi-Fi) » (#358): never asks for the permission; without it, nothing is
    /// saved. Returns whether the video went to Photos (then marked « Déjà enregistrée »).
    static func saveReceived(_ video: AutoSavePhoto, baseURL: URL, token: String?) async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await saveToPhotos(mediaId: video.mediaId, baseURL: baseURL, token: token)
            return true
        } catch {
            return false
        }
    }

    /// Downloads one video and adds it to Photos, the permission already given.
    static func saveToPhotos(mediaId: String, baseURL: URL, token: String?) async throws {
        let file = try await download(mediaId: mediaId, baseURL: baseURL, token: token)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = fileName
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: file, options: options)
        }
    }
    #endif

    /// The video, as a `video.mp4` of its own temporary folder (the caller deletes the folder). Up to 100 MB: written
    /// to disk as it arrives, never held in memory.
    nonisolated static func download(mediaId: String, baseURL: URL, token: String?) async throws -> URL {
        let request = MediaAuth.authorize(URLRequest(url: MediaAuth.url(baseURL: baseURL, mediaId: mediaId, thumbnail: false)),
                                          baseURL: baseURL, token: token)
        let temporary: URL
        let response: URLResponse
        do {
            (temporary, response) = try await URLSession.bijeNoCache.download(for: request)
        } catch {
            throw SavedPhotoError.download
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            try? FileManager.default.removeItem(at: temporary)
            throw SavedPhotoError.download
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(fileName)
            try FileManager.default.moveItem(at: temporary, to: file)
            return file
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            try? FileManager.default.removeItem(at: folder)
            throw SavedPhotoError.download
        }
    }
}

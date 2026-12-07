import BijeKit
import CoreTransferable
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A video chosen in « Photos et vidéos » (spec 2026-11-12-video-messages-design.md): the library hands over a file
/// for a moment only, so it is copied into the app's temporary folder at once; the receiver owns the copy.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("PickedVideos", isDirectory: true)
                .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = received.file.lastPathComponent.isEmpty ? "video.mov" : received.file.lastPathComponent
            let copy = folder.appendingPathComponent(name, isDirectory: false)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

extension PhotosPickerItem {
    /// A video of the library. A Live Photo also lists its film among its types: it stays a photo (#357).
    var isVideo: Bool { VideoMessage.isVideo(contentTypes: supportedContentTypes) }
}

extension FileType {
    /// An MP4 or a QuickTime film, by its extension: chosen or dropped on the Mac, it goes as a video; any other film
    /// waits as a file.
    static func isVideo(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .mpeg4Movie) || type.conforms(to: .quickTimeMovie)
    }
}

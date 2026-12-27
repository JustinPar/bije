import BijeKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Opens the files of one conversation's file messages: a file is downloaded once (`FileDownload`, with the
/// token, into the caches), then shown by Quick Look (`previewURL`, bound to `.quickLookPreview`), from where
/// it can be saved or shared. One at a time: opening another drops a download under way.
@MainActor @Observable
final class FileOpener {
    /// The media id being downloaded: its card shows an activity indicator.
    private(set) var loadingId: String?
    /// The downloaded file Quick Look shows; Quick Look sets it back to nil when it closes.
    var previewURL: URL?
    /// « Impossible d'ouvrir le fichier. », shown once by the conversation's alert.
    var error: String?

    @ObservationIgnored private var baseURL: URL?
    @ObservationIgnored private var tokens: TokenStore?
    @ObservationIgnored private var loading: Task<Void, Never>?

    func configure(baseURL: URL, tokens: TokenStore) {
        self.baseURL = baseURL
        self.tokens = tokens
    }

    func open(mediaId: String, name: String) {
        // Already on its way: the tap changes nothing.
        if loadingId == mediaId { return }
        stop()
        guard let baseURL else { return }
        loadingId = mediaId
        let token = tokens?.token()
        loading = Task { [weak self] in
            do {
                let file = try await FileDownload.load(mediaId: mediaId, name: name, baseURL: baseURL, token: token,
                                                       cache: FileDownload.cache(for: baseURL))
                self?.finished(mediaId: mediaId, file: file)
            } catch {
                self?.finished(mediaId: mediaId, file: nil)
            }
        }
    }

    /// Leaving the conversation: a download under way is dropped, without a word.
    func stop() {
        loading?.cancel()
        loading = nil
        loadingId = nil
    }

    private func finished(mediaId: String, file: URL?) {
        // Stopped, or another file asked for meanwhile.
        guard loadingId == mediaId else { return }
        loadingId = nil
        loading = nil
        if let file {
            previewURL = file
        } else {
            error = "Impossible d'ouvrir le fichier."
        }
    }
}

/// What the system knows of a chosen or dropped file's type.
enum FileType {
    /// Its MIME type, from its content type or else its extension; nil when the system knows none.
    static func mime(of url: URL) -> String? {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: url.pathExtension)
        return type?.preferredMIMEType
    }

    /// An image, by its extension: dropped on the Mac, it goes as a photo, as before.
    static func isImage(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }
}

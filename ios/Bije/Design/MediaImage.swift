import BijeKit
import NukeUI
import SwiftUI

/// `GET /media/{id}[/thumb]` through Nuke; the pipeline's `AuthorizingDataLoader` adds the Bearer header.
struct MediaImage: View {
    let mediaId: String
    var thumbnail = true
    var contentMode: ContentMode = .fill
    /// The loaded image's size in points (the photo viewer fits its zoom to it).
    var onImageSize: ((CGSize) -> Void)?
    @Environment(\.mediaBaseURL) private var baseURL

    var body: some View {
        if let baseURL {
            LazyImage(url: MediaAuth.url(baseURL: baseURL, mediaId: mediaId, thumbnail: thumbnail)) { state in
                if let image = state.image {
                    image.resizable().aspectRatio(contentMode: contentMode)
                } else {
                    Theme.Palette.placeholder
                }
            }
            .onCompletion { result in
                if case .success(let response) = result { onImageSize?(response.image.size) }
            }
        } else {
            Theme.Palette.placeholder
        }
    }
}

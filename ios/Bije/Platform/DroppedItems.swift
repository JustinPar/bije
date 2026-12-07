#if os(macOS)
import Foundation
import UniformTypeIdentifiers

/// What was dropped on a conversation: files (from the Finder…), and images that come without a
/// file, like the floating thumbnail of a fresh screenshot (⇧⌘4), which only hands out image data.
struct DroppedItems {
    var files: [URL] = []
    var images: [Data] = []

    var isEmpty: Bool { files.isEmpty && images.isEmpty }

    /// The types `onDrop` asks for: a file wins over its image when an item offers both.
    static let types: [UTType] = [.fileURL, .image]

    /// Whether `load` can get anything out of these providers: `onDrop` answers at once, before the
    /// (asynchronous) loading, and refuses a drop with nothing to take.
    static func canLoad(_ providers: [NSItemProvider]) -> Bool {
        providers.contains { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || imageType($0) != nil }
    }

    /// Both drops' items, this one's after `other`'s.
    func adding(_ other: DroppedItems) -> DroppedItems {
        DroppedItems(files: other.files + files, images: other.images + images)
    }

    static func load(_ providers: [NSItemProvider]) async -> DroppedItems {
        var items = DroppedItems()
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                if let url = await fileURL(provider) { items.files.append(url) }
            } else if let type = imageType(provider), let data = await data(provider, type: type) {
                items.images.append(data)
            }
        }
        return items
    }

    /// The image type the provider offers first (its best one), a GIF or WebP staying animated.
    private static func imageType(_ provider: NSItemProvider) -> String? {
        provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
    }

    private static func fileURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url.flatMap { $0.isFileURL ? $0 : nil })
            }
        }
    }

    private static func data(_ provider: NSItemProvider, type: String) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}

/// Dropped on a conversation of the sidebar: that conversation opens and takes them (#195), within
/// a few seconds. Dropped when another conversation is selected first, or once stale: it must never
/// be sent long after, on reopening the conversation.
struct PendingDrop: Equatable {
    /// How long the dropped items wait for their conversation to show.
    static let lifetime: TimeInterval = 10

    let id = UUID()
    let conversationId: String
    let items: DroppedItems
    let droppedAt: Date

    init(conversationId: String, items: DroppedItems, droppedAt: Date = Date()) {
        self.conversationId = conversationId
        self.items = items
        self.droppedAt = droppedAt
    }

    func isStale(at now: Date = Date()) -> Bool { now.timeIntervalSince(droppedAt) > Self.lifetime }

    /// A second drop on the same conversation before it took the first: both go, none is lost.
    /// On another conversation, only the new one (that conversation is the one about to show).
    func then(_ next: PendingDrop) -> PendingDrop {
        guard next.conversationId == conversationId, !isStale(at: next.droppedAt) else { return next }
        return PendingDrop(conversationId: conversationId, items: next.items.adding(items), droppedAt: next.droppedAt)
    }

    static func == (lhs: PendingDrop, rhs: PendingDrop) -> Bool { lhs.id == rhs.id }
}
#endif

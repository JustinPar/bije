import BijeKit
import Foundation
import UniformTypeIdentifiers

/// What another app shared (spec `2026-10-16-share-to-bije-design.md`): texts, web links, and the photos, videos and
/// files copied into `folder` (access to the originals ends with their loading callback).
struct SharedContent {
    var texts: [String] = []
    var urls: [String] = []
    var items: [ShareSender.Item] = []
    /// Attachments that could not be read: they do not leave.
    var skipped = 0
}

enum ShareIntake {
    private enum Piece {
        case text(String)
        case url(String)
        case item(ShareSender.Item)
    }

    /// Reads every attachment in order. `attributedContentText` (the text some apps put beside them) counts as a text.
    static func read(_ extensionItems: [NSExtensionItem], into folder: URL) async -> SharedContent {
        var content = SharedContent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for extensionItem in extensionItems {
            if let text = extensionItem.attributedContentText?.string { content.texts.append(text) }
            for provider in extensionItem.attachments ?? [] {
                switch try? await read(provider, into: folder) {
                case .text(let text): content.texts.append(text)
                case .url(let url): content.urls.append(url)
                case .item(let item): content.items.append(item)
                case nil: content.skipped += 1
                }
            }
        }
        return content
    }

    /// Below the preview when some attachments could not be read.
    static func skippedNote(_ count: Int) -> String? {
        switch count {
        case ...0: nil
        case 1: "Un élément n'a pas pu être lu : il ne part pas."
        default: "\(count) éléments n'ont pas pu être lus : ils ne partent pas."
        }
    }

    /// In this order: a photo (its bytes, original format), a video, a web link (a file's URL is a file), a text,
    /// anything else as a file.
    private static func read(_ provider: NSItemProvider, into folder: URL) async throws -> Piece? {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        if let image = types.first(where: { $0.conforms(to: .image) }) {
            // As a file first: copied on disk, never whole in the extension's memory (about 120 Mo), its size
            // checked later from the file (`ShareSender`). Only an image that comes without a file (a fresh
            // screenshot's markup…) is loaded as bytes.
            if let file = try? await copyFile(provider, type: image, into: folder) { return .item(file) }
            let data = try await loadData(provider, type: image)
            let name = fileName(suggested: provider.suggestedName, fallback: "photo", pathExtension: image.preferredFilenameExtension)
            return .item(try write(data, name: name, mime: image.preferredMIMEType, into: folder))
        }
        if let movie = types.first(where: { $0.conforms(to: .movie) || $0.conforms(to: .audiovisualContent) }) {
            return .item(try await copyFile(provider, type: movie, into: folder))
        }
        if types.contains(where: { $0.conforms(to: .url) }) {
            let url = try await loadObject(provider, URL.self)
            if !url.isFileURL { return .url(url.absoluteString) }
            return .item(try copy(url, suggested: provider.suggestedName, type: nil, into: folder))
        }
        if types.contains(where: { $0.conforms(to: .plainText) }) {
            return .text(try await loadObject(provider, String.self))
        }
        if let other = types.first {
            return .item(try await copyFile(provider, type: other, into: folder))
        }
        return nil
    }

    private static func loadData(_ provider: NSItemProvider, type: UTType) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                if let data { continuation.resume(returning: data) } else { continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
            }
        }
    }

    private static func loadObject<T: _ObjectiveCBridgeable>(_ provider: NSItemProvider, _ type: T.Type) async throws -> T
        where T._ObjectiveCType: NSItemProviderReading {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadObject(ofClass: type) { object, error in
                if let object { continuation.resume(returning: object) } else { continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
            }
        }
    }

    /// The system's copy lasts only as long as the callback: copied into `folder` there.
    private static func copyFile(_ provider: NSItemProvider, type: UTType, into folder: URL) async throws -> ShareSender.Item {
        let suggested = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                guard let url else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                    return
                }
                continuation.resume(with: Result { try copy(url, suggested: suggested, type: type, into: folder) })
            }
        }
    }

    private static func copy(_ source: URL, suggested: String?, type: UTType?, into folder: URL) throws -> ShareSender.Item {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let pathExtension = source.pathExtension.isEmpty ? type?.preferredFilenameExtension : source.pathExtension
        let name = fileName(suggested: suggested ?? source.deletingPathExtension().lastPathComponent,
                            fallback: FileAttachment.defaultName, pathExtension: pathExtension)
        let target = uniqueURL(name, in: folder)
        try FileManager.default.copyItem(at: source, to: target)
        let mime = pathExtension.flatMap { UTType(filenameExtension: $0)?.preferredMIMEType } ?? type?.preferredMIMEType
        return ShareSender.Item(url: target, name: name, mime: mime ?? FileAttachment.defaultMime, size: size(of: target))
    }

    private static func write(_ data: Data, name: String, mime: String?, into folder: URL) throws -> ShareSender.Item {
        let target = uniqueURL(name, in: folder)
        try data.write(to: target)
        return ShareSender.Item(url: target, name: name, mime: mime ?? FileAttachment.defaultMime, size: data.count)
    }

    /// `IMG_0042` + `MOV` → `IMG_0042.MOV`; a name that already ends with its extension keeps it.
    static func fileName(suggested: String?, fallback: String, pathExtension: String?) -> String {
        let base = suggested?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "_") ?? ""
        let stem = base.isEmpty ? fallback : base
        guard let pathExtension, !pathExtension.isEmpty,
              !stem.lowercased().hasSuffix("." + pathExtension.lowercased()) else { return stem }
        return "\(stem).\(pathExtension)"
    }

    /// Two attachments may share a name (« photo »): each gets its own folder.
    private static func uniqueURL(_ name: String, in folder: URL) -> URL {
        let own = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        return own.appendingPathComponent(name, isDirectory: false)
    }

    private static func size(of url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }
}

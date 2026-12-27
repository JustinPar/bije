import Foundation

/// Why a file message's file could not be fetched (no network, file gone, any other answer).
public enum FileDownloadError: Error, Equatable, Sendable {
    case download
}

/// The file of a file message: `GET /media/{id}` with the Bearer header, written once to
/// `cache/<mediaId>/<name>` (its own name, so that Quick Look and « Enregistrer » know it), then reused.
public enum FileDownload {
    /// Where the files live by default: the caches directory (the system may reclaim it).
    public static var defaultCache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Files", isDirectory: true)
    }

    /// One server's files (one account per server, multi-server rule 13): its logout deletes only these.
    public static func cache(for server: URL) -> URL {
        defaultCache.appendingPathComponent(ServerKey.folderName(server), isDirectory: true)
    }

    /// Deletes every downloaded file: other people's files must not outlive the session.
    public static func clearCache(_ cache: URL = defaultCache) {
        try? FileManager.default.removeItem(at: cache)
    }

    public static func load(mediaId: String, name: String, baseURL: URL, token: String?, cache: URL,
                            session: URLSession = .bijeNoCache) async throws -> URL {
        guard VoiceAudio.isValid(mediaId: mediaId) else { throw FileDownloadError.download }
        let folder = cache.appendingPathComponent(mediaId, isDirectory: true)
        let file = folder.appendingPathComponent(fileName(name), isDirectory: false)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let request = MediaAuth.authorize(URLRequest(url: MediaAuth.url(baseURL: baseURL, mediaId: mediaId, thumbnail: false)),
                                          baseURL: baseURL, token: token)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw FileDownloadError.download
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), !data.isEmpty else { throw FileDownloadError.download }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #if os(iOS)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: file, options: .atomic)
            #endif
        } catch {
            throw FileDownloadError.download
        }
        return file
    }

    /// The name as one file name: no control character, no `/` or `:` (each becomes `_`), never `.` or `..`,
    /// and at most `maxBytes` in UTF-8 (file systems allow 255), cut before its extension so that Quick Look
    /// still knows its type.
    static func fileName(_ name: String, maxBytes: Int = 200) -> String {
        var cleaned = ""
        for scalar in name.unicodeScalars where scalar.properties.generalCategory != .control {
            cleaned.unicodeScalars.append(scalar == "/" || scalar == ":" ? "_" : scalar)
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." { return FileAttachment.defaultName }
        guard cleaned.utf8.count > maxBytes else { return cleaned }
        var base = cleaned
        var suffix = ""
        if let dot = cleaned.lastIndex(of: "."), dot != cleaned.startIndex, cleaned.distance(from: dot, to: cleaned.endIndex) <= 16 {
            base = String(cleaned[..<dot])
            suffix = String(cleaned[dot...])
        }
        while !base.isEmpty, base.utf8.count + suffix.utf8.count > maxBytes { base.removeLast() }
        return base.isEmpty ? FileAttachment.defaultName + suffix : base + suffix
    }
}

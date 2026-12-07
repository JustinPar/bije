import Foundation

/// `multipart/form-data` body for `POST /media`: a `purpose` text part and a `file` part. A file sent as is
/// (`.file`) also has a `file_name` text part: its real name, in UTF-8, while the `file` part's header gets an
/// ASCII stand-in and the file's own type.
public struct MultipartBody: Sendable {
    public let boundary: String
    public let data: Data

    public var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    public init(file: Data, purpose: MediaPurpose, fileName: String? = nil, mimeType: String? = nil,
                boundary: String = "bije-\(UUID().uuidString.lowercased())") {
        self.boundary = boundary
        var body = Data()
        func line(_ text: String) { body.append(Data((text + "\r\n").utf8)) }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"purpose\"")
        line("")
        line(purpose.rawValue)
        if let fileName {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"file_name\"")
            line("")
            line(fileName)
        }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName.map(Self.headerName) ?? purpose.fileName)\"")
        line("Content-Type: \(mimeType ?? purpose.mimeType)")
        line("")
        body.append(file)
        line("")
        line("--\(boundary)--")
        self.data = body
    }

    /// `purpose=gif` (#13): the Klipy id in a `gif_id` text part, and no `file` part.
    public init(gifId: String, boundary: String = "bije-\(UUID().uuidString.lowercased())") {
        self.boundary = boundary
        var body = Data()
        func line(_ text: String) { body.append(Data((text + "\r\n").utf8)) }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"purpose\"")
        line("")
        line("gif")
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"gif_id\"")
        line("")
        line(gifId.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: ""))
        line("--\(boundary)--")
        self.data = body
    }

    /// The name as the quoted `filename` of a header: printable ASCII only, without `"` or `\` (each other
    /// character becomes `_`). The real name travels in `file_name`.
    static func headerName(_ name: String) -> String {
        let ascii = String(name.unicodeScalars.map { scalar -> Character in
            (0x20..<0x7F).contains(scalar.value) && scalar != "\"" && scalar != "\\" ? Character(scalar) : "_"
        })
        return ascii.isEmpty ? MediaPurpose.file.fileName : ascii
    }
}

/// `multipart/form-data` body of `POST /media` `purpose=video`, written to a file: up to 100 MB never sit in memory,
/// the upload reads it from disk. The `purpose` part first, then the `poster` (a JPEG) when there is one, then the
/// video's `file` (spec 2026-11-12-video-messages-design.md).
public struct MultipartFile: Sendable {
    public let boundary: String
    /// The body; `remove()` deletes it once uploaded (or failed).
    public let url: URL

    public var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    /// Copies `video` (an MP4 on disk) into a new body under `directory`, by chunks of 1 MiB.
    public static func video(_ video: URL, poster: Data?, directory: URL = FileManager.default.temporaryDirectory,
                             boundary: String = "bije-\(UUID().uuidString.lowercased())") throws -> MultipartFile {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("upload-\(UUID().uuidString.lowercased()).multipart", isDirectory: false)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let output = try FileHandle(forWritingTo: url)
            defer { try? output.close() }
            func line(_ text: String) throws { try output.write(contentsOf: Data((text + "\r\n").utf8)) }
            try line("--\(boundary)")
            try line("Content-Disposition: form-data; name=\"purpose\"")
            try line("")
            try line(MediaPurpose.video.rawValue)
            if let poster {
                try line("--\(boundary)")
                try line("Content-Disposition: form-data; name=\"poster\"; filename=\"poster.jpg\"")
                try line("Content-Type: image/jpeg")
                try line("")
                try output.write(contentsOf: poster)
                try line("")
            }
            try line("--\(boundary)")
            try line("Content-Disposition: form-data; name=\"file\"; filename=\"\(MediaPurpose.video.fileName)\"")
            try line("Content-Type: \(MediaPurpose.video.mimeType)")
            try line("")
            let input = try FileHandle(forReadingFrom: video)
            defer { try? input.close() }
            while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
                try output.write(contentsOf: chunk)
            }
            try line("")
            try line("--\(boundary)--")
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return MultipartFile(boundary: boundary, url: url)
    }

    public func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

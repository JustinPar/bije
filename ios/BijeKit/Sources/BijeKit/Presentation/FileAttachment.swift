import Foundation

/// Rules and texts of file messages, shared by the composer, the bubble and every preview. Sizes and
/// types are written as on every client (`contract/cases/files.json`).
public enum FileAttachment {
    /// 25 MB, decimal: the server's `MAX_FILE_BYTES`.
    public static let maxBytes = 25_000_000
    /// The server's name for a file sent without one.
    public static let defaultName = "fichier"
    /// The type of a file the system cannot name.
    public static let defaultMime = "application/octet-stream"

    /// « 820 o », « 12 Ko », « 1,2 Mo », « 25 Mo »: decimal units, rounded to the nearest, half up, in
    /// integers only (no floating point), so that every client writes the same text.
    public static func sizeLabel(bytes: Int) -> String {
        let n = max(0, bytes)
        if n < 1000 { return "\(n) o" }
        let ko = (n + 500) / 1000
        if ko < 1000 { return "\(ko) Ko" }
        let tenths = (n + 50_000) / 100_000
        if tenths < 100 { return "\(tenths / 10),\(tenths % 10) Mo" }
        return "\((n + 500_000) / 1_000_000) Mo"
    }

    /// « PDF », « DOCX », « GZ » (`archive.tar.gz`): what follows the name's last dot, in capitals, when it is
    /// 1 to 5 ASCII letters or digits and the dot is neither the first nor the last character; « Fichier »
    /// otherwise (`notes`, `.bashrc`, `page.webarchive`).
    public static func typeLabel(name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "Fichier" }
        let suffix = name[name.index(after: dot)...]
        guard (1...5).contains(suffix.count),
              suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return "Fichier" }
        return suffix.uppercased()
    }

    /// The line under the name: « PDF · 1,2 Mo ».
    public static func detail(name: String, size: Int) -> String {
        "\(typeLabel(name: name)) · \(sizeLabel(bytes: size))"
    }

    /// List preview, quote, notification: « 📎 rapport.pdf ».
    public static func preview(name: String?) -> String {
        "📎 \(name ?? defaultName)"
    }

    /// VoiceOver: « Fichier rapport.pdf, PDF, 1,2 Mo », then the caption.
    public static func spoken(_ file: FileDTO?, caption: String) -> String {
        var text = file.map { "Fichier \($0.name), \(typeLabel(name: $0.name)), \(sizeLabel(bytes: $0.size))" } ?? "Fichier"
        let plain = MarkdownDocument.cached(caption).plainText
        if !plain.isEmpty { text += ". \(plain)" }
        return text
    }

    /// Why a chosen file cannot be sent: more than `maxBytes`, or nothing in it.
    public static func check(size: Int) throws {
        if size > maxBytes { throw FileAttachmentError.tooLarge }
        if size <= 0 { throw FileAttachmentError.empty }
    }
}

/// Why a chosen file is not offered for sending.
public enum FileAttachmentError: Error, Equatable, Sendable {
    /// More than `FileAttachment.maxBytes`.
    case tooLarge
    /// 0 bytes.
    case empty
    /// Not a file that can be read (a folder, or the copy failed).
    case unreadable
}

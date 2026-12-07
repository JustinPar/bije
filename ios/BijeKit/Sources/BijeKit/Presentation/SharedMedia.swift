import Foundation

/// « Médias, liens et fichiers » of a conversation (spec 2026-10-20-media-links-files-design.md): read from the server
/// (`GET /conversations/{id}/shared`), since the app keeps only part of the history. The tabs, the paging, the link a
/// row of « Liens » shows, and the texts of the selection bar.
public enum SharedMedia {
    /// Messages asked per page; fewer back means nothing older.
    public static let pageSize = 50

    public static let rowTitle = "Médias, liens et fichiers"

    // MARK: Links

    /// The first link of a text by the bubbles' rules (`contract/cases/links.json`): code left out, links without
    /// `http(s)://` in. nil without one.
    public static func firstLink(in body: String) -> URL? {
        for block in MarkdownDocument.cached(body).blocks {
            let spans: [InlineMarkdown.Span]
            switch block {
            case .paragraph(let inline), .heading(_, let inline), .quote(let inline), .listItem(_, let inline):
                spans = inline
            case .codeBlock:
                continue
            }
            if let link = spans.lazy.compactMap(\.link).first { return link }
        }
        return nil
    }

    /// The link a row of « Liens » shows and opens: its card's, else the text's first.
    public static func link(of message: MessageDTO) -> URL? {
        message.linkPreview?.webURL ?? firstLink(in: message.body)
    }

    /// The row's title: the card's title, else the site's name (the card's, or the host without « www. »).
    public static func linkTitle(of message: MessageDTO, url: URL) -> String {
        if let preview = message.linkPreview, preview.webURL == url {
            if let title = preview.title, !title.isEmpty { return title }
            if let site = preview.siteName, !site.isEmpty { return site }
        }
        guard let host = url.host(), !host.isEmpty else { return url.absoluteString }
        return host.lowercased().hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    // MARK: Texts

    public static func title(of tab: SharedTab) -> String {
        switch tab {
        case .media: "Médias"
        case .links: "Liens"
        case .files: "Fichiers"
        }
    }

    public static func emptyText(of tab: SharedTab) -> String {
        switch tab {
        case .media: "Aucun média"
        case .links: "Aucun lien"
        case .files: "Aucun fichier"
        }
    }

    /// Under an item: « Léa · Hier », « Toi · 28/09/2026 » (the conversation list's dates).
    public static func byline(author: String, date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        "\(author) · \(DateLabels.listTimestamp(date, now: now, calendar: calendar))"
    }

    /// The selection bar: « 0 sélectionné », « 1 sélectionné », « 3 sélectionnés ».
    public static func selectionText(_ count: Int) -> String {
        "\(count) sélectionné\(count > 1 ? "s" : "")"
    }

    /// After « Enregistrer »: « 3 photos enregistrées », « 2 vidéos enregistrées », « 3 médias enregistrés » (photos and
    /// videos), « 1 fichier enregistré »; « 2 sur 3 enregistrées » when some could not be saved, « enregistrés » for a
    /// mix and for files (`saved_texts` of `contract/cases/videos.json`). `total`: everything chosen; `videos`: the
    /// videos among them, in `.media`.
    public static func savedText(_ tab: SharedTab, saved: Int, total: Int, videos: Int = 0) -> String {
        let videos = tab == .media ? min(max(0, videos), total) : 0
        let mixed = videos > 0 && videos < total
        let ending = tab == .media && !mixed ? "e" : ""
        let plural = saved > 1 ? "s" : ""
        if saved < total { return "\(saved) sur \(total) enregistré\(ending)\(plural)" }
        let noun = tab != .media ? "fichier" : mixed ? "média" : videos > 0 ? "vidéo" : "photo"
        return "\(saved) \(noun)\(plural) enregistré\(ending)\(plural)"
    }

    /// After « Copier »: « 1 lien copié », « 3 liens copiés ».
    public static func copiedText(_ count: Int) -> String {
        let plural = count > 1 ? "s" : ""
        return "\(count) lien\(plural) copié\(plural)"
    }

    // MARK: Saving to a folder (Mac)

    /// `name`, or `name-2`, `name-3`… before its extension (`Bije-2026-10-12-163005-2.jpg`, `notes-2`), the first one
    /// not `taken`: several items saved in one folder at once never overwrite each other nor a file already there.
    public static func uniqueFileName(_ name: String, taken: (String) -> Bool) -> String {
        guard taken(name) else { return name }
        var base = name
        var suffix = ""
        // A leading dot (`.bashrc`) is part of the name, not an extension.
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            base = String(name[..<dot])
            suffix = String(name[dot...])
        }
        var number = 2
        while taken("\(base)-\(number)\(suffix)") { number += 1 }
        return "\(base)-\(number)\(suffix)"
    }

    // MARK: Paging

    /// One tab as loaded so far: newest first, a page at a time as the list reaches its end.
    public struct List: Equatable, Sendable {
        public private(set) var messages: [MessageDTO] = []
        /// The server said nothing is older (`next_before` null).
        public private(set) var reachedEnd = false
        public private(set) var isLoading = false
        /// The last request failed (offline, server error): « Réessayer ».
        public private(set) var error: String?

        public init() {}

        /// `before` of the next page, as the last page said (`next_before`); nil for the first page.
        public private(set) var nextBefore: Int64?

        /// Nothing loaded yet and nothing more to come.
        public var isEmpty: Bool { messages.isEmpty && reachedEnd }

        /// A request may start: not under way, not at the end. After an error only `retry` asks again (a list
        /// reaching its end again would loop on a failing request).
        public var canLoadMore: Bool { !isLoading && !reachedEnd && error == nil }

        public mutating func startLoading() {
            isLoading = true
        }

        /// A page that came back: added after the older end, without a message already shown (one that moved while
        /// paging). The next one starts from its `nextBefore`; none: it was the last. Its length says nothing: a page
        /// of « Liens » may come back short, even empty, with more to come.
        public mutating func append(_ page: SharedPageDTO) {
            let known = Set(messages.map(\.id))
            messages += page.messages.filter { !known.contains($0.id) }
            nextBefore = page.nextBefore
            if page.nextBefore == nil { reachedEnd = true }
            isLoading = false
            error = nil
        }

        public mutating func fail(_ message: String) {
            isLoading = false
            error = message
        }

        /// « Réessayer »: the failed page may be asked again.
        public mutating func retry() {
            error = nil
        }
    }
}

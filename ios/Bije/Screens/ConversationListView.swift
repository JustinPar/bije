#if os(macOS)
import AppKit
#endif
import BijeKit
import GRDB
import SwiftUI

struct ConversationListView: View {
    /// The Mac's sidebar: the open conversation is this selection (shown in the window's second
    /// column). nil on the iPhone, where the list pushes conversations on its own stack.
    var selection: Binding<String?>? = nil
    @Environment(LiveSession.self) private var live
    /// Absent in previews.
    @Environment(AppNavigator.self) private var navigator: AppNavigator?
    @State private var list = ListContent()
    @State private var loaded = false
    @State private var path: [String] = []
    @State private var showNew = false
    /// « Groupes publics », opened from its own toolbar button.
    @State private var showPublicGroups = false
    @State private var error: String?
    /// The search field (pull the list down): a flat list of matches while it holds text.
    @State private var query = ""
    /// The search's « Messages » section (#31): the server's results, from 2 characters. Made on the first key.
    @State private var messageSearch: MessageSearchModel?
    /// The names those results show (#261), by conversation id then author id (the AI's sources too).
    @State private var messageAuthorNames: [String: [String: String]] = [:]
    /// « Demander à l'IA » at the top of the search (spec 2026-11-06-ask-ai-search-design.md). Made on the first key.
    @State private var askAI: AskAIModel?
    #if os(macOS)
    /// The row under a drag of files or images (highlighted).
    @State private var dropTargetId: String?
    #endif

    private var items: [ConversationListItem] { list.items }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The dot on « Groupes publics »: a group became public since my last visit of the list.
    private var hasNewPublicGroups: Bool {
        #if DEBUG
        if UITestHooks.usesFixtures { return UITestHooks.publicGroupsDot.isShown }
        #endif
        return live.hasNewPublicGroups
    }

    var body: some View {
        #if os(macOS)
        listContent
        #else
        NavigationStack(path: $path) {
            listContent
                .navigationDestination(for: String.self) {
                    // `path = [id]` (notification tap, new conversation) replaces the screen at the same
                    // stack position: without its own identity SwiftUI keeps the old screen's state
                    // (messages, title, draft) under the new id, so a send would go to another conversation.
                    ConversationView(conversationId: $0).id($0).offlineBanner(live.connectivity.isOffline)
                        // The composer sits at the bottom, where the tab bar would be.
                        .toolbar(.hidden, for: .tabBar)
                }
        }
        #endif
    }

    /// The conversations in the order the list shows them: the search's matches, or the recent ones.
    private var shownConversationIds: [String] {
        if !trimmedQuery.isEmpty {
            return ConversationSearch.results(for: trimmedQuery, items: items, context: list.search).conversations.map(\.id)
        }
        return items.map(\.id)
    }

    /// Opens a conversation: in the Mac's second column, or pushed on the iPhone's stack.
    private func open(_ conversationId: String) {
        if let selection {
            selection.wrappedValue = conversationId
        } else {
            path = [conversationId]
        }
    }

    @ViewBuilder private var conversationList: some View {
        #if os(macOS)
        List(selection: selection ?? .constant(nil)) { listRows }
        #else
        List { listRows }
        #endif
    }

    @ViewBuilder private var listRows: some View {
        // The first row rather than a top inset: an inset hides the large title.
        if live.connectivity.isOffline {
            OfflineBanner()
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
        }
        if !trimmedQuery.isEmpty {
            searchResults
        } else {
            ForEach(items) { conversationRow($0) }
        }
    }

    private var listContent: some View {
        conversationList
            .listStyle(.plain)
            .listSearchable(text: $query, prompt: "Rechercher")
            .onChange(of: query) { _, text in
                let search = messageSearch ?? MessageSearchModel(availability: live.searchAvailability, load: messageSearchLoader)
                if messageSearch == nil { messageSearch = search }
                search.search(text)
                let ask = askAI ?? AskAIModel(availability: live.searchAvailability, load: askLoader)
                if askAI == nil { askAI = ask }
                ask.update(text)
            }
            .onChange(of: messageSearch?.results.messages.map(\.id)) { readMessageAuthorNames() }
            .onChange(of: askAI?.sources.map(\.id)) { readMessageAuthorNames() }
            #if os(macOS)
            .onChange(of: navigator?.searchRequest) { MacSearchField.focus() }
            .onChange(of: navigator?.clearSearchRequest) { query = "" }
            // `initial`: from the Bijoux, the Mac's window first shows this list, then it takes the request.
            .onChange(of: navigator?.stepRequest, initial: true) { _, step in
                guard let step else { return }
                navigator?.stepRequest = nil
                let ids = shownConversationIds
                guard !ids.isEmpty else { return }
                let current = selection?.wrappedValue.flatMap { ids.firstIndex(of: $0) }
                let next = current.map { ($0 + step + ids.count) % ids.count } ?? (step > 0 ? 0 : ids.count - 1)
                open(ids[next])
            }
            .onChange(of: navigator?.positionRequest, initial: true) { _, position in
                guard let position else { return }
                navigator?.positionRequest = nil
                let ids = shownConversationIds
                if ids.indices.contains(position - 1) { open(ids[position - 1]) }
            }
            #endif
            .animation(.default, value: live.connectivity.isOffline)
            .overlay {
                if loaded && items.isEmpty && trimmedQuery.isEmpty {
                    EmptyStateView(systemImage: "bubble.left.and.bubble.right", title: "Pas encore de conversation",
                                   message: "Touche le crayon pour écrire à quelqu'un.")
                }
            }
            .refreshable { await live.syncNow() }
            .navigationTitle("Bije")
            .toolbar {
                // Next to the pencil, so public groups are found where conversations are created.
                ToolbarItem(placement: .trailingBar) {
                    Button { showPublicGroups = true } label: {
                        Image(systemName: "person.3")
                            .overlay(alignment: .topTrailing) {
                                if hasNewPublicGroups { NewDot().offset(x: 6, y: -4) }
                            }
                            .frame(minWidth: Theme.Size.minTapTarget, minHeight: Theme.Size.minTapTarget)
                    }
                    .accessibilityLabel(hasNewPublicGroups ? "Groupes publics, nouveaux groupes" : "Groupes publics")
                    .accessibilityIdentifier("list.publicGroups")
                    #if os(macOS)
                    .help("Groupes publics")
                    #endif
                }
                ToolbarItem(placement: .trailingBar) {
                    Button { showNew = true } label: {
                        Image(systemName: "square.and.pencil").frame(minWidth: Theme.Size.minTapTarget,
                                                                     minHeight: Theme.Size.minTapTarget)
                    }
                    .accessibilityLabel("Nouvelle conversation")
                    .accessibilityIdentifier("list.new")
                    .macKeyboardShortcut("n")
                }
            }
            .sheet(isPresented: $showNew) {
                NewConversationView { id in open(id) }.macSheet()
            }
            .sheet(isPresented: $showPublicGroups) {
                NavigationStack {
                    PublicGroupsView { id in
                        showPublicGroups = false
                        open(id)
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Fermer") { showPublicGroups = false }
                                .accessibilityIdentifier("public.close")
                        }
                    }
                }
                .macSheet()
            }
            .errorAlert($error)
            // A notification tap, also one that launched the app: open only that conversation.
            #if os(macOS)
            // Another conversation selected before the dropped one showed: the drop is forgotten.
            .onChange(of: selection?.wrappedValue ?? nil) { _, id in
                if let drop = navigator?.pendingDrop, drop.conversationId != id { navigator?.pendingDrop = nil }
            }
            #endif
            .onChange(of: navigator?.pendingConversationId, initial: true) { _, id in
                guard let id else { return }
                navigator?.pendingConversationId = nil
                showNew = false
                showPublicGroups = false
                open(id)
            }
            .task {
                let me = live.me
                let observation = ValueObservation.tracking { db in
                    ListContent(items: try Queries.conversationList(db, me: me),
                                search: try Queries.searchContext(db, me: me))
                }
                do {
                    for try await value in observation.values(in: live.store.reader) {
                        list = value
                        loaded = true
                    }
                } catch {}
            }
    }

    /// People first (my direct conversations, then people without one: a tap starts it), then the groups
    /// by name or member, with the members found (#46), then the messages the server found (#31).
    @ViewBuilder private var searchResults: some View {
        let results = ConversationSearch.results(for: trimmedQuery, items: items, context: list.search)
        // « Demander à l'IA » first, even when the words find nothing: that is where it helps most.
        if let ask = askAI, ask.isShown {
            let conversations = conversationsById
            AskAICard(ask: ask, onSource: openMessage, keepsSource: { conversations[$0.conversationId] != nil }) { message in
                messageRow(message, query: "", in: conversations)
            }
        }
        if results.isEmpty && messageSearchFoundNothing {
            Text("Aucun résultat pour « \(trimmedQuery) »")
                .font(Theme.Typography.listPreview)
                .foregroundStyle(Theme.Palette.secondaryText)
                .listRowSeparator(.hidden)
        }
        if !results.directs.isEmpty || !results.people.isEmpty {
            Section("Personnes") {
                ForEach(results.directs) { conversationRow($0) }
                ForEach(results.people, id: \.id) { user in
                    Button { startDirect(with: user.id) } label: {
                        HStack(spacing: Theme.Spacing.m) {
                            AvatarView(user: user, size: Theme.Size.listAvatar)
                            Text(user.displayName).font(Theme.Typography.listTitle).foregroundStyle(Color.primary)
                            Spacer()
                            Image(systemName: "square.and.pencil").foregroundStyle(Theme.Palette.secondaryText)
                        }
                    }
                    .accessibilityHint("Démarrer une conversation")
                    .accessibilityIdentifier("search.person.\(user.id)")
                }
            }
        }
        if !results.groups.isEmpty {
            Section("Groupes") {
                ForEach(results.groups) { conversationRow($0.item, members: $0.members) }
            }
        }
        // « Aucun résultat » stands alone: no empty « Messages » under it.
        if !(results.isEmpty && messageSearchFoundNothing) {
            messageResults
        }
    }

    /// « Messages » (#31): what the server found, a page at a time; its states in place of the rows. Hidden with a
    /// server older than the search (404).
    @ViewBuilder private var messageResults: some View {
        if let search = messageSearch, search.phase != .idle, search.phase != .failed(.unavailable) {
            let conversations = conversationsById
            let messages = shownMessages(search)
            Section(MessageSearch.sectionTitle) {
                ForEach(messages, id: \.id) { message in
                    Button { openMessage(message) } label: {
                        messageRow(message, query: search.query, in: conversations)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search.message.\(message.id)")
                    .onAppear {
                        if message.id == messages.last?.id { search.loadMore() }
                    }
                }
                MessageSearchStatus(search: search, emptyText: MessageSearch.noMessage, nothingShown: messages.isEmpty)
                    .listRowSeparator(.hidden)
                    // No row shown (every result so far of a conversation this device does not hold): no last row to
                    // reach, so the next page at once, as the web does.
                    .task(id: "\(search.query)|\(search.results.messages.count)") {
                        if messages.isEmpty { search.loadMore() }
                    }
            }
        }
    }

    private var conversationsById: [String: ConversationListItem] {
        Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// A message found (or an AI's source, with no `query`: nothing in bold), as the « Messages » section shows it.
    private func messageRow(_ message: MessageDTO, query: String,
                            in conversations: [String: ConversationListItem]) -> MessageSearchRow {
        let conversation = conversations[message.conversationId]
        return MessageSearchRow(
            message: message, query: query, conversation: conversation,
            author: MessageSearch.lineAuthor(isMine: message.authorId == live.me, isGroup: conversation?.isGroup == true,
                                             name: messageAuthorNames[message.conversationId]?[message.authorId]))
    }

    /// The results the section shows: one of a conversation this device does not hold (yet) is left out, as on the
    /// web: it would open on nothing.
    private func shownMessages(_ search: MessageSearchModel) -> [MessageDTO] {
        let known = Set(items.map(\.id))
        return search.results.messages.filter { known.contains($0.conversationId) }
    }

    /// No message to show and none coming: below 2 characters, nothing found, or a server without the search.
    private var messageSearchFoundNothing: Bool {
        guard let search = messageSearch else { return true }
        switch search.phase {
        case .idle, .empty, .failed(.unavailable): return true
        // Results, none of them shown, and no page left to ask.
        case .results: return shownMessages(search).isEmpty && !search.results.hasMore && search.results.failure == nil
        case .searching, .failed: return false
        }
    }

    /// The server's search, or nothing found with the test data (no server there).
    private var messageSearchLoader: MessageSearchLoader {
        #if DEBUG
        if UITestHooks.usesFixtures { return { _, _ in SearchPageDTO(messages: []) } }
        #endif
        let live = live
        return { query, before in try await live.searchMessages(query: query, conversationId: nil, before: before) }
    }

    /// « Demander à l'IA » about all my conversations, or a harmless answer with the test data (no server there).
    private var askLoader: AskAILoader {
        #if DEBUG
        if UITestHooks.usesFixtures { return { question in AskAnswerDTO(answer: AskAI.nothingFound, queries: [question]) } }
        #endif
        let live = live
        return { question in try await live.askAI(question: question, conversationId: nil) }
    }

    private func readMessageAuthorNames() {
        let found = (messageSearch?.results.messages ?? []) + (askAI?.sources ?? [])
        messageAuthorNames = (try? live.store.reader.read { db in try Queries.searchAuthorNames(db, for: found) }) ?? [:]
    }

    /// A message found opens its conversation on it, highlighted, as a notification does: the search stays as it is
    /// for the way back.
    private func openMessage(_ message: MessageDTO) {
        guard let navigator else {
            open(message.conversationId)
            return
        }
        navigator.notifiedMessage = NotifiedMessage(conversationId: message.conversationId, messageId: message.id,
                                                    seq: message.seq)
        navigator.pendingConversationId = message.conversationId
    }

    private func startDirect(with userId: String) {
        run(reportingTo: $error) {
            let id = try await live.createConversation(kind: "direct", title: nil, memberIds: [userId])
            query = ""
            open(id)
        }
    }

    /// `members`: the members a search found in this group, named under its title.
    @ViewBuilder private func conversationRow(_ item: ConversationListItem, members: [String] = []) -> some View {
        rowLink(item, members: members)
            .listRowInsets(EdgeInsets(top: Theme.Spacing.s, leading: Theme.Spacing.l,
                                      bottom: Theme.Spacing.s, trailing: Theme.Spacing.l))
            .swipeActions {
                Button {
                    run(reportingTo: $error) {
                        try await live.mute(conversationId: item.id, until: item.isMuted ? nil : .distantFuture)
                    }
                } label: {
                    Label(item.isMuted ? "Réactiver" : "Sourdine",
                          systemImage: item.isMuted ? "bell" : "bell.slash")
                }
                .tint(Theme.Palette.primary)
            }
            // Swipe right, like WhatsApp: « Non lu » / « Lu ».
            .swipeActions(edge: .leading) {
                if let action = item.readAction {
                    Button { toggleRead(item.id, action) } label: {
                        Label(action == .markRead ? "Lu" : "Non lu",
                              systemImage: action == .markRead ? "checkmark.message" : "message.badge")
                    }
                    .tint(.blue)
                    .accessibilityIdentifier("list.read.\(item.id)")
                }
            }
            .contextMenu {
                if let action = item.readAction {
                    Button { toggleRead(item.id, action) } label: {
                        Label(action == .markRead ? "Marquer comme lu" : "Marquer comme non lu",
                              systemImage: action == .markRead ? "checkmark.message" : "message.badge")
                    }
                }
                #if os(macOS)
                // No swipe with a mouse: the mute action is here too on the Mac.
                Button {
                    run(reportingTo: $error) {
                        try await live.mute(conversationId: item.id, until: item.isMuted ? nil : .distantFuture)
                    }
                } label: {
                    Label(item.isMuted ? "Réactiver" : "Sourdine", systemImage: item.isMuted ? "bell" : "bell.slash")
                }
                #endif
            }
    }

    /// The iPhone pushes the conversation; the Mac's sidebar selects it (shown in the second column).
    @ViewBuilder private func rowLink(_ item: ConversationListItem, members: [String]) -> some View {
        #if os(macOS)
        ConversationRow(item: item, members: members).tag(item.id)
            // A photo, a file or a screenshot's thumbnail dropped on the row: its conversation opens
            // and takes it, as if dropped there (#195).
            .onDrop(of: DroppedItems.types, isTargeted: Binding(
                get: { dropTargetId == item.id },
                set: { targeted in
                    if targeted { dropTargetId = item.id } else if dropTargetId == item.id { dropTargetId = nil }
                })) { providers in
                guard DroppedItems.canLoad(providers) else { return false }
                Task {
                    let dropped = await DroppedItems.load(providers)
                    guard !dropped.isEmpty, let navigator else { return }
                    let drop = PendingDrop(conversationId: item.id, items: dropped)
                    navigator.pendingDrop = navigator.pendingDrop.map { $0.then(drop) } ?? drop
                    open(item.id)
                }
                return true
            }
            .listRowBackground(dropTargetId == item.id
                ? RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.Palette.primary.opacity(0.18))
                    .padding(.horizontal, Theme.Spacing.xs)
                : nil)
        #else
        NavigationLink(value: item.id) { ConversationRow(item: item, members: members) }
        #endif
    }

    private func toggleRead(_ conversationId: String, _ action: ConversationListItem.ListReadAction) {
        run(reportingTo: $error) {
            switch action {
            case .markRead: try await live.markAllRead(conversationId: conversationId)
            case .markUnread: try await live.markUnread(conversationId: conversationId)
            }
        }
    }
}

/// What the list observes, in one read.
private struct ListContent: Equatable {
    var items: [ConversationListItem] = []
    var search = SearchContext()
}

struct ConversationRow: View {
    let item: ConversationListItem
    /// Found by a search in this group: « avec Martin Dupont, Martin Leroy » under the title.
    var members: [String] = []

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            AvatarView(kind: item.isGroup ? .group : .person(name: item.title), mediaId: item.avatarMediaId,
                       emoji: item.avatarEmoji, size: Theme.Size.listAvatar)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                HStack(spacing: Theme.Spacing.xs) {
                    // A lock for a private group, nothing for a public group or a direct message (#15).
                    if let glyph = item.kind.systemImage {
                        Image(systemName: glyph)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.Palette.secondaryText)
                            .accessibilityHidden(true)
                    }
                    // Spoken after the name, so the row still reads « Famille, … » first.
                    Text(item.title).font(Theme.Typography.listTitle).lineLimit(1)
                        .accessibilityLabel("\(item.title), \(item.kind.accessibilityLabel)")
                    if item.isMuted {
                        Image(systemName: "bell.slash.fill").font(.caption).foregroundStyle(Theme.Palette.secondaryText)
                            .accessibilityLabel("en sourdine")
                    }
                    Spacer(minLength: Theme.Spacing.s)
                    if let last = item.lastMessage {
                        Text(DateLabels.listTimestamp(last.date))
                            .font(Theme.Typography.listTime)
                            .foregroundStyle(item.isUnread ? Theme.Palette.primary : Theme.Palette.secondaryText)
                    }
                }
                if !members.isEmpty {
                    Text("avec \(members.joined(separator: ", "))")
                        .font(Theme.Typography.listPreview.weight(.semibold))
                        .lineLimit(1)
                }
                HStack(alignment: .top, spacing: Theme.Spacing.s) {
                    Text(item.lastMessage.map { MessageText.listPreview($0, isGroup: item.isGroup) } ?? "Aucun message")
                        .font(Theme.Typography.listPreview)
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .lineLimit(members.isEmpty ? 2 : 1)
                    Spacer(minLength: 0)
                    if item.unreadCount > 0 { UnreadBadge(count: item.unreadCount) }
                    if item.showsUnreadDot { UnreadDot() }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Conversations") {
    ConversationListView().environment(PreviewData.session())
}

#if os(macOS)
/// ⌘F: the list's search field takes the cursor. Found in the window's views: SwiftUI's
/// `searchFocused` does not reach the sidebar's search field.
@MainActor
private enum MacSearchField {
    static func focus() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow,
              let root = window.contentView?.superview,
              let field = find(in: root) else { return }
        window.makeFirstResponder(field)
    }

    private static func find(in view: NSView) -> NSSearchField? {
        if let field = view as? NSSearchField { return field }
        for subview in view.subviews { if let field = find(in: subview) { return field } }
        return nil
    }
}
#endif

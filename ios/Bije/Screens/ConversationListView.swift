#if os(macOS)
import AppKit
#endif
import BijeKit
import GRDB
import SwiftUI

struct ConversationListView: View {
    /// The Mac's sidebar: the open conversation is this selection (shown in the window's second
    /// column). nil on the iPhone, where the list pushes conversations on its own stack.
    var selection: Binding<ConversationRoute?>? = nil
    @Environment(AccountManager.self) private var accounts
    /// Absent in previews.
    @Environment(AppNavigator.self) private var navigator: AppNavigator?
    @State private var lists = UnifiedConversations()
    @State private var path: [ConversationRoute] = []
    @State private var showNew = false
    /// « Groupes publics », opened from its own toolbar button.
    @State private var showPublicGroups = false
    @State private var error: String?
    /// The search field (pull the list down): a flat list of matches while it holds text.
    @State private var query = ""
    /// The search's « Messages » section (#31): each shown account's server results, from 2 characters, asked in
    /// parallel and grouped by server (multi-server rule 14). Made on the first key.
    @State private var messageSearches: [String: MessageSearchModel] = [:]
    /// The names those results show (#261), by account, then conversation id, then author id (the AI's sources too).
    @State private var messageAuthorNames: [String: [String: [String: String]]] = [:]
    /// « Demander à l'IA » at the top of the search (spec 2026-11-06-ask-ai-search-design.md), of one server only: the
    /// filter's, or the only account's. Made on the first key.
    @State private var askAI: AskAIModel?
    @State private var askAccountId: String?
    #if os(macOS)
    /// The row under a drag of files or images (highlighted).
    @State private var dropTargetId: String?
    #endif

    /// Every account's conversations in one list, by activity, then the filter (multi-server spec).
    private var allRows: [AccountConversation] {
        UnifiedList.merge(accounts.lives.map { entry in
            (accountId: entry.account.id, items: lists.contents[entry.account.id]?.items ?? [])
        })
    }

    private var rows: [AccountConversation] { UnifiedList.filtered(allRows, by: accounts.effectiveFilter) }
    private var items: [ConversationListItem] { rows.map(\.item) }
    private var several: Bool { accounts.hasSeveralAccounts }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The accounts the list shows: the filter's, or all of them.
    private var shownAccountIds: [String] {
        if let id = accounts.effectiveFilter.accountId { return [id] }
        return accounts.lives.map { $0.account.id }
    }

    /// The account « Demander à l'IA » asks: the filter's, or the only account; nil with « Tous » and several (it then
    /// offers to choose the server).
    private var askTargetId: String? {
        accounts.effectiveFilter.accountId ?? (accounts.lives.count == 1 ? accounts.lives.first?.account.id : nil)
    }

    /// The badge a row shows on its avatar, with two accounts or more.
    private func badge(_ accountId: String) -> ServerBadge? {
        several ? accounts.badges[accountId] : nil
    }

    /// The account that holds a conversation (the list knows it): never another account's.
    private func accountId(of conversationId: String) -> String? {
        allRows.first { $0.item.id == conversationId }?.accountId
    }

    /// The dot on « Groupes publics »: a group became public since my last visit of the list.
    private var hasNewPublicGroups: Bool {
        #if DEBUG
        if UITestHooks.usesFixtures { return UITestHooks.publicGroupsDot.isShown }
        #endif
        return accounts.lives.contains { $0.live.hasNewPublicGroups }
    }

    private var isOffline: Bool { accounts.lives.contains { $0.live.connectivity.isOffline } }

    var body: some View {
        #if os(macOS)
        listContent
        #else
        NavigationStack(path: $path) {
            listContent
                .navigationDestination(for: ConversationRoute.self) { route in
                    // `path = [route]` (notification tap, new conversation) replaces the screen at the same
                    // stack position: without its own identity SwiftUI keeps the old screen's state
                    // (messages, title, draft) under the new id, so a send would go to another conversation.
                    ConversationScreen(route: route)
                        // The composer sits at the bottom, where the tab bar would be.
                        .toolbar(.hidden, for: .tabBar)
                }
        }
        #endif
    }

    /// The conversations in the order the list shows them: the search's matches, or the recent ones.
    private var shownRoutes: [ConversationRoute] {
        if !trimmedQuery.isEmpty {
            return searchGroups.flatMap { group in
                group.results.conversations.map { ConversationRoute(accountId: group.accountId, conversationId: $0.id) }
            }
        }
        return rows.map { ConversationRoute(accountId: $0.accountId, conversationId: $0.item.id) }
    }

    /// Opens a conversation: in the Mac's second column, or pushed on the iPhone's stack.
    private func open(_ route: ConversationRoute) {
        if let selection {
            selection.wrappedValue = route
        } else {
            path = [route]
        }
    }

    private func open(_ conversationId: String, accountId: String?) {
        guard let accountId = accountId ?? self.accountId(of: conversationId) else { return }
        open(ConversationRoute(accountId: accountId, conversationId: conversationId))
    }

    @ViewBuilder private var conversationList: some View {
        #if os(macOS)
        List(selection: Binding(
            get: { selection?.wrappedValue.map(Self.tag) },
            set: { tag in selection?.wrappedValue = tag.flatMap(Self.route(tag:)) })) { listRows }
        #else
        List { listRows }
        #endif
    }

    /// The Mac's row tag: account and conversation in one string (a conversation id alone could be on two servers).
    static func tag(_ route: ConversationRoute) -> String { route.accountId + "\u{1F}" + route.conversationId }

    static func route(tag: String) -> ConversationRoute? {
        let parts = tag.components(separatedBy: "\u{1F}")
        guard parts.count == 2 else { return nil }
        return ConversationRoute(accountId: parts[0], conversationId: parts[1])
    }

    @ViewBuilder private var listRows: some View {
        // The first row rather than a top inset: an inset hides the large title.
        if isOffline {
            OfflineBanner()
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
        }
        if several {
            AccountFilterBar(filter: Binding(get: { accounts.effectiveFilter }, set: { accounts.filter = $0 }),
                             unread: UnifiedList.unreadConversations(allRows))
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .selectionDisabled()
        }
        if !trimmedQuery.isEmpty {
            searchResults
        } else {
            ForEach(rows) { conversationRow($0.item, accountId: $0.accountId) }
        }
    }

    private var listContent: some View {
        conversationList
            .listStyle(.plain)
            .listSearchable(text: $query, prompt: "Rechercher")
            .onChange(of: query) { _, text in search(text) }
            // Another filter: the server's search asks another account.
            .onChange(of: accounts.effectiveFilter) {
                messageSearches = [:]
                askAI = nil
                askAccountId = nil
                if !trimmedQuery.isEmpty { search(query) }
            }
            .onChange(of: messageSearches.mapValues { $0.results.messages.map(\.id) }) { readMessageAuthorNames() }
            .onChange(of: askAI?.sources.map(\.id)) { readMessageAuthorNames() }
            // An account gone: its screens close (multi-server rule 13).
            .onChange(of: accounts.accountIds) { _, ids in
                path.removeAll { !ids.contains($0.accountId) }
                if let route = selection?.wrappedValue, !ids.contains(route.accountId) { selection?.wrappedValue = nil }
                messageSearches = messageSearches.filter { ids.contains($0.key) }
                if let askAccountId, !ids.contains(askAccountId) {
                    askAI = nil
                    self.askAccountId = nil
                }
            }
            #if os(macOS)
            .onChange(of: navigator?.searchRequest) { MacSearchField.focus() }
            .onChange(of: navigator?.clearSearchRequest) { query = "" }
            // `initial`: from the Bijoux, the Mac's window first shows this list, then it takes the request.
            .onChange(of: navigator?.stepRequest, initial: true) { _, step in
                guard let step else { return }
                navigator?.stepRequest = nil
                let routes = shownRoutes
                guard !routes.isEmpty else { return }
                let current = selection?.wrappedValue.flatMap { routes.firstIndex(of: $0) }
                let next = current.map { ($0 + step + routes.count) % routes.count } ?? (step > 0 ? 0 : routes.count - 1)
                open(routes[next])
            }
            .onChange(of: navigator?.positionRequest, initial: true) { _, position in
                guard let position else { return }
                navigator?.positionRequest = nil
                let routes = shownRoutes
                if routes.indices.contains(position - 1) { open(routes[position - 1]) }
            }
            #endif
            .animation(.default, value: isOffline)
            .overlay {
                if lists.loaded && rows.isEmpty && trimmedQuery.isEmpty {
                    EmptyStateView(systemImage: "bubble.left.and.bubble.right", title: "Pas encore de conversation",
                                   message: "Touche le crayon pour écrire à quelqu'un.")
                }
            }
            .refreshable {
                for entry in accounts.lives { await entry.live.syncNow() }
            }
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
                // The filter's server, or « Sur quel serveur ? » first (multi-server spec).
                AccountChoiceSheet(initialAccountId: creationAccountId, title: "Nouvelle conversation") { accountId in
                    NewConversationView { id in open(ConversationRoute(accountId: accountId, conversationId: id)) }
                }
                .macSheet()
            }
            .sheet(isPresented: $showPublicGroups) {
                AccountChoiceSheet(initialAccountId: creationAccountId, title: "Groupes publics") { accountId in
                    NavigationStack {
                        PublicGroupsView { id in
                            showPublicGroups = false
                            open(ConversationRoute(accountId: accountId, conversationId: id))
                        }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Fermer") { showPublicGroups = false }
                                    .accessibilityIdentifier("public.close")
                            }
                        }
                    }
                }
                .macSheet()
            }
            .errorAlert($error)
            // A notification tap, also one that launched the app: open only that conversation.
            #if os(macOS)
            // Another conversation selected before the dropped one showed: the drop is forgotten.
            .onChange(of: selection?.wrappedValue ?? nil) { _, route in
                if let drop = navigator?.pendingDrop, drop.conversationId != route?.conversationId { navigator?.pendingDrop = nil }
            }
            #endif
            .onChange(of: navigator?.pendingConversationId, initial: true) { _, id in
                guard let id else { return }
                let accountId = navigator?.pendingAccountId
                navigator?.pendingConversationId = nil
                navigator?.pendingAccountId = nil
                showNew = false
                showPublicGroups = false
                open(id, accountId: accountId)
            }
            .task(id: accounts.lives.map { $0.account.id }) {
                lists.follow(accounts.lives)
            }
    }

    /// The account a new conversation goes to without asking: the filter's, or the only one.
    private var creationAccountId: String? {
        UnifiedList.creationAccount(filter: accounts.filter, accountIds: accounts.lives.map { $0.account.id })
    }

    // MARK: Search

    /// Every shown account's server is searched at once; « Demander à l'IA » asks one server only.
    private func search(_ text: String) {
        for id in shownAccountIds {
            guard let live = accounts.live(for: id) else { continue }
            let search = messageSearches[id] ?? MessageSearchModel(availability: live.searchAvailability,
                                                                   load: messageSearchLoader(live))
            if messageSearches[id] == nil { messageSearches[id] = search }
            search.search(text)
        }
        guard let target = askTargetId, let live = accounts.live(for: target) else {
            askAI = nil
            askAccountId = nil
            return
        }
        let ask = askAccountId == target ? askAI ?? AskAIModel(availability: live.searchAvailability, load: askLoader(live))
                                         : AskAIModel(availability: live.searchAvailability, load: askLoader(live))
        askAI = ask
        askAccountId = target
        ask.update(text)
    }

    /// The matches of each account shown, in the accounts' order (one section per server with several).
    private var searchGroups: [SearchGroup] {
        shownAccountIds.compactMap { id in
            guard let content = lists.contents[id] else { return nil }
            return SearchGroup(accountId: id, results: ConversationSearch.results(for: trimmedQuery, items: content.items,
                                                                                  context: content.search))
        }
    }

    /// People first (my direct conversations, then people without one: a tap starts it), then the groups
    /// by name or member, with the members found (#46), then the messages the server found (#31). With several
    /// servers shown, grouped by server under its badge.
    @ViewBuilder private var searchResults: some View {
        let groups = searchGroups
        let nothing = groups.allSatisfy { $0.results.isEmpty }
        // « Demander à l'IA » first, even when the words find nothing: that is where it helps most.
        if let ask = askAI, ask.isShown, let askId = askAccountId {
            let conversations = conversationsById(askId)
            AskAICard(ask: ask, onSource: { openMessage($0, accountId: askId) },
                      keepsSource: { conversations[$0.conversationId] != nil }) { message in
                messageRow(message, query: "", accountId: askId, in: conversations)
            }
            .environment(\.mediaBaseURL, accounts.live(for: askId)?.serverURL)
        } else if askTargetId == nil, trimmedQuery.count >= 2 {
            askChooseServer
        }
        if nothing && messageSearchFoundNothing {
            Text("Aucun résultat pour « \(trimmedQuery) »")
                .font(Theme.Typography.listPreview)
                .foregroundStyle(Theme.Palette.secondaryText)
                .listRowSeparator(.hidden)
        }
        if groups.count > 1 {
            ForEach(groups.filter { !$0.results.isEmpty }) { group in
                Section {
                    resultRows(group.results, accountId: group.accountId)
                } header: {
                    if let badge = accounts.badges[group.accountId] { ServerNameLabel(badge: badge, font: .subheadline) }
                }
            }
        } else if let group = groups.first {
            let results = group.results
            if !results.directs.isEmpty || !results.people.isEmpty {
                Section("Personnes") {
                    ForEach(results.directs) { conversationRow($0, accountId: group.accountId) }
                    ForEach(results.people, id: \.id) { personRow($0, accountId: group.accountId) }
                }
            }
            if !results.groups.isEmpty {
                Section("Groupes") {
                    ForEach(results.groups) { conversationRow($0.item, accountId: group.accountId, members: $0.members) }
                }
            }
        }
        // « Aucun résultat » stands alone: no empty « Messages » under it.
        if !(nothing && messageSearchFoundNothing) {
            messageResults
        }
    }

    @ViewBuilder private func resultRows(_ results: ConversationSearch.Results, accountId: String) -> some View {
        ForEach(results.directs) { conversationRow($0, accountId: accountId) }
        ForEach(results.people, id: \.id) { personRow($0, accountId: accountId) }
        ForEach(results.groups) { conversationRow($0.item, accountId: accountId, members: $0.members) }
    }

    private func personRow(_ user: UserRecord, accountId: String) -> some View {
        Button { startDirect(with: user.id, accountId: accountId) } label: {
            HStack(spacing: Theme.Spacing.m) {
                AvatarView(user: user, size: Theme.Size.listAvatar)
                    .serverBadge(badge(accountId))
                Text(user.displayName).font(Theme.Typography.listTitle).foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: "square.and.pencil").foregroundStyle(Theme.Palette.secondaryText)
            }
        }
        .environment(\.mediaBaseURL, accounts.live(for: accountId)?.serverURL)
        .accessibilityHint("Démarrer une conversation")
        .accessibilityIdentifier("search.person.\(user.id)")
    }

    /// « Demander à l'IA » with « Tous » and several servers: the AI of one server reads only that server's
    /// conversations, so the server is chosen first (the list then shows it).
    private var askChooseServer: some View {
        Menu {
            ForEach(accounts.lives.map { $0.account }) { account in
                Button(account.serverName) { accounts.filter = .account(account.id) }
            }
        } label: {
            Label("Demander à l'IA… Choisis d'abord le serveur", systemImage: "sparkles")
                .font(Theme.Typography.listPreview)
        }
        .accessibilityIdentifier("search.ask.chooseServer")
    }

    /// « Messages » (#31): what each server found, a page at a time; its states in place of the rows. A server older
    /// than the search (404) shows nothing. With several servers shown, one section per server, under its badge.
    @ViewBuilder private var messageResults: some View {
        let several = shownAccountIds.count > 1
        ForEach(shownAccountIds, id: \.self) { accountId in
            if let search = messageSearches[accountId], search.phase != .idle, search.phase != .failed(.unavailable) {
                let conversations = conversationsById(accountId)
                let messages = shownMessages(search, accountId: accountId)
                Section {
                    ForEach(messages, id: \.id) { message in
                        Button { openMessage(message, accountId: accountId) } label: {
                            messageRow(message, query: search.query, accountId: accountId, in: conversations)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search.message.\(message.id)")
                        .onAppear {
                            if message.id == messages.last?.id { search.loadMore() }
                        }
                    }
                    MessageSearchStatus(search: search, emptyText: MessageSearch.noMessage, nothingShown: messages.isEmpty)
                        .listRowSeparator(.hidden)
                        // No row shown (every result so far of a conversation this device does not hold): no last row
                        // to reach, so the next page at once, as the web does.
                        .task(id: "\(search.query)|\(search.results.messages.count)") {
                            if messages.isEmpty { search.loadMore() }
                        }
                } header: {
                    if several, let badge = accounts.badges[accountId] {
                        HStack(spacing: Theme.Spacing.xs) {
                            ServerNameLabel(badge: badge, font: .subheadline)
                            Text("· \(MessageSearch.sectionTitle)").font(.subheadline)
                        }
                    } else {
                        Text(MessageSearch.sectionTitle)
                    }
                }
                .environment(\.mediaBaseURL, accounts.live(for: accountId)?.serverURL)
            }
        }
    }

    /// The conversations of one account, by id.
    private func conversationsById(_ accountId: String) -> [String: ConversationListItem] {
        let items = lists.contents[accountId]?.items ?? []
        return Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// A message found (or an AI's source, with no `query`: nothing in bold), as the « Messages » section shows it.
    private func messageRow(_ message: MessageDTO, query: String, accountId: String,
                            in conversations: [String: ConversationListItem]) -> MessageSearchRow {
        let conversation = conversations[message.conversationId]
        return MessageSearchRow(
            message: message, query: query, conversation: conversation,
            author: MessageSearch.lineAuthor(isMine: message.authorId == accounts.live(for: accountId)?.me,
                                             isGroup: conversation?.isGroup == true,
                                             name: messageAuthorNames[accountId]?[message.conversationId]?[message.authorId]))
    }

    /// The results a section shows: one of a conversation this device does not hold (yet) is left out, as on the
    /// web: it would open on nothing.
    private func shownMessages(_ search: MessageSearchModel, accountId: String) -> [MessageDTO] {
        let known = Set(conversationsById(accountId).keys)
        return search.results.messages.filter { known.contains($0.conversationId) }
    }

    /// No message to show and none coming from any server: below 2 characters, nothing found, or servers without the
    /// search.
    private var messageSearchFoundNothing: Bool {
        shownAccountIds.allSatisfy { accountId in
            guard let search = messageSearches[accountId] else { return true }
            switch search.phase {
            case .idle, .empty, .failed(.unavailable): return true
            // Results, none of them shown, and no page left to ask.
            case .results:
                return shownMessages(search, accountId: accountId).isEmpty && !search.results.hasMore
                    && search.results.failure == nil
            case .searching, .failed: return false
            }
        }
    }

    /// The server's search, or nothing found with the test data (no server there).
    private func messageSearchLoader(_ live: LiveSession) -> MessageSearchLoader {
        #if DEBUG
        if UITestHooks.usesFixtures { return { _, _ in SearchPageDTO(messages: []) } }
        #endif
        return { query, before in try await live.searchMessages(query: query, conversationId: nil, before: before) }
    }

    /// « Demander à l'IA » about all my conversations, or a harmless answer with the test data (no server there).
    private func askLoader(_ live: LiveSession) -> AskAILoader {
        #if DEBUG
        if UITestHooks.usesFixtures { return { question in AskAnswerDTO(answer: AskAI.nothingFound, queries: [question]) } }
        #endif
        return { question in try await live.askAI(question: question, conversationId: nil) }
    }

    /// Each account's names, read in its own database.
    private func readMessageAuthorNames() {
        var names: [String: [String: [String: String]]] = [:]
        for entry in accounts.lives {
            let id = entry.account.id
            var found = messageSearches[id]?.results.messages ?? []
            if askAccountId == id { found += askAI?.sources ?? [] }
            guard !found.isEmpty else { continue }
            names[id] = (try? entry.live.store.reader.read { db in try Queries.searchAuthorNames(db, for: found) }) ?? [:]
        }
        messageAuthorNames = names
    }

    /// A message found opens its conversation on it, in its account, highlighted, as a notification does: the search
    /// stays as it is for the way back.
    private func openMessage(_ message: MessageDTO, accountId: String) {
        guard let navigator else {
            open(message.conversationId, accountId: accountId)
            return
        }
        navigator.notifiedMessage = NotifiedMessage(conversationId: message.conversationId, messageId: message.id,
                                                    seq: message.seq)
        navigator.pendingAccountId = accountId
        navigator.pendingConversationId = message.conversationId
    }

    private func startDirect(with userId: String, accountId: String) {
        guard let live = accounts.live(for: accountId) else { return }
        run(reportingTo: $error) {
            let id = try await live.createConversation(kind: "direct", title: nil, memberIds: [userId])
            query = ""
            open(ConversationRoute(accountId: accountId, conversationId: id))
        }
    }

    // MARK: Rows

    /// `members`: the members a search found in this group, named under its title.
    @ViewBuilder private func conversationRow(_ item: ConversationListItem, accountId: String,
                                              members: [String] = []) -> some View {
        rowLink(item, accountId: accountId, members: members)
            .environment(\.mediaBaseURL, accounts.live(for: accountId)?.serverURL)
            .listRowInsets(EdgeInsets(top: Theme.Spacing.s, leading: Theme.Spacing.l,
                                      bottom: Theme.Spacing.s, trailing: Theme.Spacing.l))
            .swipeActions {
                Button {
                    mute(item, accountId: accountId)
                } label: {
                    Label(item.isMuted ? "Réactiver" : "Sourdine",
                          systemImage: item.isMuted ? "bell" : "bell.slash")
                }
                .tint(Theme.Palette.primary)
            }
            // Swipe right, like WhatsApp: « Non lu » / « Lu ».
            .swipeActions(edge: .leading) {
                if let action = item.readAction {
                    Button { toggleRead(item.id, accountId: accountId, action) } label: {
                        Label(action == .markRead ? "Lu" : "Non lu",
                              systemImage: action == .markRead ? "checkmark.message" : "message.badge")
                    }
                    .tint(.blue)
                    .accessibilityIdentifier("list.read.\(item.id)")
                }
            }
            .contextMenu {
                if let action = item.readAction {
                    Button { toggleRead(item.id, accountId: accountId, action) } label: {
                        Label(action == .markRead ? "Marquer comme lu" : "Marquer comme non lu",
                              systemImage: action == .markRead ? "checkmark.message" : "message.badge")
                    }
                }
                #if os(macOS)
                // No swipe with a mouse: the mute action is here too on the Mac.
                Button {
                    mute(item, accountId: accountId)
                } label: {
                    Label(item.isMuted ? "Réactiver" : "Sourdine", systemImage: item.isMuted ? "bell" : "bell.slash")
                }
                #endif
            }
    }

    private func mute(_ item: ConversationListItem, accountId: String) {
        guard let live = accounts.live(for: accountId) else { return }
        run(reportingTo: $error) {
            try await live.mute(conversationId: item.id, until: item.isMuted ? nil : .distantFuture)
        }
    }

    /// The iPhone pushes the conversation; the Mac's sidebar selects it (shown in the second column).
    @ViewBuilder private func rowLink(_ item: ConversationListItem, accountId: String, members: [String]) -> some View {
        let route = ConversationRoute(accountId: accountId, conversationId: item.id)
        #if os(macOS)
        ConversationRow(item: item, members: members, badge: badge(accountId)).tag(Self.tag(route))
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
                    open(route)
                }
                return true
            }
            .listRowBackground(dropTargetId == item.id
                ? RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.Palette.primary.opacity(0.18))
                    .padding(.horizontal, Theme.Spacing.xs)
                : nil)
        #else
        NavigationLink(value: route) { ConversationRow(item: item, members: members, badge: badge(accountId)) }
        #endif
    }

    private func toggleRead(_ conversationId: String, accountId: String,
                            _ action: ConversationListItem.ListReadAction) {
        guard let live = accounts.live(for: accountId) else { return }
        run(reportingTo: $error) {
            switch action {
            case .markRead: try await live.markAllRead(conversationId: conversationId)
            case .markUnread: try await live.markUnread(conversationId: conversationId)
            }
        }
    }
}

/// A conversation opened from the unified list: its screen as its account.
struct ConversationScreen: View {
    let route: ConversationRoute
    @Environment(AccountManager.self) private var accounts

    var body: some View {
        ConversationView(conversationId: route.conversationId)
            .id(route)
            .offlineBanner(accounts.live(for: route.accountId)?.connectivity.isOffline ?? false)
            .accountScoped(route.accountId)
    }
}

/// One account's matches of the list's search.
struct SearchGroup: Identifiable {
    let accountId: String
    let results: ConversationSearch.Results
    var id: String { accountId }
}

/// What the list observes of one account, in one read.
struct ListContent: Equatable {
    var items: [ConversationListItem] = []
    var search = SearchContext()
}

/// Every account's list, observed in its own database (one observation per account).
@MainActor
@Observable
final class UnifiedConversations {
    private(set) var contents: [String: ListContent] = [:]
    /// Once every account followed answered once.
    private(set) var loaded = false
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    /// Follows the accounts given, forgets the others.
    func follow(_ lives: [(account: Account, live: LiveSession)]) {
        let ids = Set(lives.map { $0.account.id })
        for (id, task) in tasks where !ids.contains(id) {
            task.cancel()
            tasks[id] = nil
            contents[id] = nil
        }
        for entry in lives where tasks[entry.account.id] == nil {
            let id = entry.account.id
            let me = entry.live.me
            let reader = entry.live.store.reader
            tasks[id] = Task { [weak self] in
                let observation = ValueObservation.tracking { db in
                    ListContent(items: try Queries.conversationList(db, me: me),
                                search: try Queries.searchContext(db, me: me))
                }
                do {
                    for try await value in observation.values(in: reader) {
                        guard let self else { return }
                        self.contents[id] = value
                        self.loaded = ids.allSatisfy { self.contents[$0] != nil }
                    }
                } catch {}
            }
        }
        if lives.isEmpty { loaded = true }
    }
}

struct ConversationRow: View {
    let item: ConversationListItem
    /// Found by a search in this group: « avec Martin Dupont, Martin Leroy » under the title.
    var members: [String] = []
    /// The server's badge on the avatar's corner, with two accounts or more.
    var badge: ServerBadge? = nil

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            AvatarView(kind: item.isGroup ? .group : .person(name: item.title), mediaId: item.avatarMediaId,
                       emoji: item.avatarEmoji, size: Theme.Size.listAvatar)
                .serverBadge(badge)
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
    ConversationListView().environment(PreviewData.session()).environment(PreviewData.accounts())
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

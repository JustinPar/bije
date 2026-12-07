import BijeKit
import GRDB
import SwiftUI

/// Direct message (tap a person, the bot is not offered: the server refuses it in directs, and
/// returns the existing direct if there is one) or group (title + members, bot allowed; a public
/// group may have no member yet). « Rejoindre un groupe public » lists the groups anyone can join. The search has
/// the focus on opening, to type a name at once (#277); the group's name takes it in « Groupe ». « Toi » heads the
/// people: the conversation with myself, created or found by the server like any direct one.
struct NewConversationView: View {
    enum Kind: Hashable { case direct, group }
    enum Field: Hashable { case search, title }

    @Environment(LiveSession.self) private var live
    @Environment(\.dismiss) private var dismiss
    let onCreated: (String) -> Void

    @State private var kind: Kind = .direct
    @State private var users: [UserRecord] = []
    /// My own record, for the avatar of « Toi ».
    @State private var myself: UserRecord?
    @State private var selected: Set<String> = []
    @State private var title = ""
    @State private var isPublic = false
    @State private var busy = false
    @State private var error: String?
    @State private var query = ""
    @FocusState private var focused: Field?

    private var shown: [UserRecord] { kind == .direct ? users.filter(\.isHuman) : users.filter { !$0.isSystem } }
    private var found: [UserRecord] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? shown : shown.filter { ConversationSearch.matches($0.displayName, query: query) }
    }
    /// « Toi » stays while the search is empty or matches it.
    private var showsSelf: Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || ConversationSearch.matches(SelfConversation.title, query: query)
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Type", selection: $kind) {
                    Text("Message direct").tag(Kind.direct)
                    Text("Groupe").tag(Kind.group)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("new.kind")

                Section {
                    NavigationLink {
                        PublicGroupsView { id in
                            dismiss()
                            onCreated(id)
                        }
                    } label: {
                        Label("Rejoindre un groupe public", systemImage: "number")
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("new.browsePublic")
                }

                if kind == .group {
                    Section {
                        TextField("Nom du groupe", text: $title)
                            .focused($focused, equals: .title)
                            .accessibilityIdentifier("new.title")
                        Toggle("Groupe public", isOn: $isPublic)
                            .toggleStyle(.switch)
                            .disabled(busy)
                            .accessibilityIdentifier("new.public")
                    } footer: {
                        Text(GroupVisibility.help(isPublic: isPublic))
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                }

                if kind == .group {
                    Section("Membres") {
                        search
                        MemberPickerList(selected: $selected, humansOnly: false, disabled: busy, query: query,
                                         identifierPrefix: "new.user")
                    }
                } else {
                    Section("Écrire à") {
                        search
                        if showsSelf { selfRow }
                        if found.isEmpty, !showsSelf, let noMatch = Self.noMatch(query) {
                            Text(noMatch).foregroundStyle(Theme.Palette.secondaryText)
                        }
                        ForEach(found, id: \.id) { user in
                            Button { create(kind: "direct", title: nil, members: [user.id]) } label: {
                                HStack(spacing: Theme.Spacing.m) {
                                    AvatarView(user: user, size: 36)
                                    Text(user.displayName).foregroundStyle(Color.primary)
                                    Spacer()
                                }
                                .frame(minHeight: Theme.Size.minTapTarget)
                            }
                            .disabled(busy)
                            .accessibilityIdentifier("new.user.\(user.displayName)")
                        }
                    }
                }
            }
            .overlay {
                // A direct message always offers « Toi ».
                if shown.isEmpty && kind == .group {
                    EmptyStateView(systemImage: "person.2", title: "Personne pour l'instant",
                                   message: "Invite quelqu'un avec la commande du serveur.")
                }
            }
            .navigationTitle("Nouvelle conversation")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                if kind == .group {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Créer") {
                            create(kind: "group", title: title.trimmingCharacters(in: .whitespaces), members: Array(selected),
                                   isPublic: isPublic)
                        }
                        .disabled(busy || !GroupVisibility.canCreate(title: title, memberCount: selected.count, isPublic: isPublic))
                        .accessibilityIdentifier("new.create")
                    }
                }
            }
            .errorAlert($error)
            .onChange(of: kind) { _, kind in focused = kind == .group ? .title : .search }
        }
        .onAppear { focused = .search }
        .task { try? await live.refreshDirectory() }
        .task {
            let me = live.me
            let observation = ValueObservation.tracking { db in try Queries.directory(db, me: me) }
            do {
                for try await value in observation.values(in: live.store.reader) { users = value }
            } catch {}
        }
        .task {
            let me = live.me
            let observation = ValueObservation.tracking { db in try Queries.user(db, id: me) }
            do {
                for try await value in observation.values(in: live.store.reader) { myself = value }
            } catch {}
        }
    }

    /// « Toi », « Notes et rappels perso »: the server returns the conversation with myself, or creates it.
    private var selfRow: some View {
        Button { create(kind: "direct", title: nil, members: [live.me]) } label: {
            HStack(spacing: Theme.Spacing.m) {
                AvatarView(kind: .person(name: myself?.displayName ?? SelfConversation.title),
                           mediaId: myself?.avatarMediaId, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(SelfConversation.title).foregroundStyle(Color.primary)
                    Text(SelfConversation.newConversationSubtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                Spacer()
            }
            .frame(minHeight: Theme.Size.minTapTarget)
        }
        .disabled(busy)
        .accessibilityIdentifier("new.self")
    }

    /// What an empty list says while the search holds text (as the web).
    static func noMatch(_ query: String) -> String? {
        let query = query.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? nil : "Personne ne s'appelle « \(query) »."
    }

    private var search: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.Palette.secondaryText).accessibilityHidden(true)
            TextField("Rechercher une personne", text: $query)
                .autocorrectionDisabled()
                .focused($focused, equals: .search)
                .submitLabel(.search)
                .accessibilityIdentifier("new.search")
        }
    }

    private func create(kind: String, title: String?, members: [String], isPublic: Bool = false) {
        busy = true
        run(reportingTo: $error) {
            defer { busy = false }
            let id = try await live.createConversation(kind: kind, title: title, memberIds: members, isPublic: isPublic)
            dismiss()
            onCreated(id)
        }
    }
}

#Preview("New conversation") {
    NewConversationView { _ in }.environment(PreviewData.session())
}

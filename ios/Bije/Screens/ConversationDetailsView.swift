import BijeKit
import GRDB
import PhotosUI
import SwiftUI

/// A conversation's Infos (spec 2026-10-20-conversation-settings-redesign-design.md): a header edited in place
/// (photo, name, description), the Silence · Classement · Ajouter buttons, the AI zone (instructions, memory,
/// external agents), the group zone, the members, leave. A Bijou's discussion (#228): its name, description, photo,
/// visibility and new members' role come from the Bijou (« Voir le Bijou »), its organizers keep the AI settings;
/// « Inviter » invites to the Bijou, leaving is answering « Non » (not for the owner), and the AI stays.
struct ConversationDetailsView: View {
    let conversationId: String
    @Environment(LiveSession.self) private var live
    #if !os(macOS)
    @Environment(\.dismiss) private var dismiss
    #endif
    /// Absent in previews.
    @Environment(AppNavigator.self) private var navigator: AppNavigator?
    @State private var details: ConversationDetails?
    /// The Bijou of this discussion, from the cache (fetched when missing).
    @State private var bijou: BijouDTO?
    @State private var invitingToBijou = false
    /// The Bijoux born here (spec 2026-11-20-conversation-bijoux-design.md), in the server's order; nil until it
    /// answered. Empty on an error (offline included) or with an older server: the section is hidden.
    @State private var bijoux: [BijouDTO]?
    /// Bumped by a `bijou.changed` of a Bijou shown: the list is asked again.
    @State private var bijouxReload = 0
    /// The conversation `bijoux` belongs to.
    @State private var bijouxConversationId: String?
    /// False until the server answered `GET /quick-reactions` (and with an older server): no entries.
    @State private var quickReactionsSupported = false
    /// My settings, for « Styles des autres »: nil until the server answered `GET /settings` (and with an
    /// older server), then no row; without `conversations` (a server older than the choice), no row either.
    @State private var settings: SettingsDTO?
    @State private var directory: [UserRecord] = []
    /// The people I blocked (#3): « Bloquer » or « Débloquer » on the person of a direct conversation and on members.
    @State private var blockedIds: Set<String> = []
    /// « Bloquer <nom> » asks first.
    @State private var blockRequest: BlockRequest?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var addingMember = false
    /// The group text an admin is editing (description or AI instructions), one at a time.
    @State private var editingText: GroupTextField?
    /// « Toi dans « Famille » »: my nickname and title (#261).
    @State private var editingNickname = false
    /// The visibility the owner just asked for, shown by the switch until the server's answer is synced.
    @State private var requestedPublic: Bool?
    /// The memory switch an admin just asked for, shown until the server's answer is synced.
    @State private var requestedMemory: Bool?
    /// The agents switch just asked for (true = allowed), shown until the server's answer is synced.
    @State private var requestedAgents: Bool?
    @State private var askingBackfill = false
    @State private var confirmingMemoryOff = false
    #if os(macOS)
    @State private var showingMemory = false
    #endif
    @State private var confirmLeave = false
    /// The owner leaving while other humans stay: who becomes owner first.
    @State private var choosingNewOwner = false
    /// « Ne plus être admin » on my own row asks first.
    @State private var confirmStepDown = false
    /// The member the owner is about to name owner (confirmation shown while set).
    @State private var newOwner: MemberRow?
    @State private var error: String?
    /// An avatar photo opened full screen.
    @State private var viewerMediaId: String?
    /// The group photo: chosen in the library or taken with the camera, then uploaded.
    @State private var groupPhotoItem: PhotosPickerItem?
    @State private var showingLibrary = false
    @State private var showingCamera = false
    @State private var cameraDenied = false
    @State private var uploadingPhoto = false
    /// « Choisir un emoji »: the group's emoji in place of a photo.
    @State private var choosingEmoji = false
    /// The group's leaderboard: nil while loading; the Classement button is hidden when the server does not know the route.
    @State private var leaderboard: LeaderboardResponse?
    @State private var leaderboardUnavailable = false
    @State private var leaderboardOffline = false
    @State private var leaderboardUsers: [String: UserRecord] = [:]
    /// My settings: « Enregistrer les photos reçues » of the account and of this conversation (the iPhone's row).
    @State private var autoSave = AutoSaveState()
    /// Turning saving on without the permission to add to Photos: the alert says how to allow it.
    @State private var photosDenied = false
    #if os(macOS)
    /// The Mac's side panel has no navigation stack of its own (a link there pushed over the whole
    /// conversation): a page opens in place, with a back button.
    @State private var macPage: InfoPage?
    @State private var showingFileImporter = false
    #else
    /// The Classement page, pushed by its button (a NavigationLink there would draw a chevron in the tile).
    @State private var pushedPage: InfoPage?
    #endif

    var body: some View {
        content
            // Here rather than on the list: the Mac's page « Voir les N Bijoux » replaces the list, and still follows.
            .task(id: BijouxLoad(conversationId: conversationId, reload: bijouxReload)) { await loadBijoux() }
            .onChange(of: live.bijouRevisions) { old, new in
                if ConversationBijoux.shownChanged(bijoux ?? [], from: old, to: new) { bijouxReload += 1 }
            }
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
        if let macPage {
            VStack(alignment: .leading, spacing: 0) {
                Button { self.macPage = macPage.parent } label: {
                    Label(macPage.parent == nil ? "Infos" : "Réactions rapides", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.vertical, Theme.Spacing.s)
                .accessibilityIdentifier("details.back")
                pageView(macPage)
            }
        } else {
            details_
        }
        #else
        details_
        #endif
    }

    private var details_: some View {
        List {
            if let details {
                Section {
                    header(details)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
                if let bijouId = details.bijouId {
                    Section {
                        Button { navigator?.pendingBijouId = bijouId } label: {
                            Label("Voir le Bijou", systemImage: "calendar")
                        }
                        #if os(macOS)
                        .buttonStyle(.borderless)
                        #endif
                        .accessibilityIdentifier("groupInfo.openBijou")
                    }
                }
                // Spec 2026-10-20-media-links-files-design.md. Saving on its own is the iPhone's (the Mac never does).
                Section {
                    pageButton(.shared) { Label(SharedMedia.rowTitle, systemImage: "photo.on.rectangle") }
                        .accessibilityIdentifier("details.sharedMedia")
                    #if os(iOS)
                    if autoSave.supported { autoSaveRow }
                    #endif
                }
                bijouxSection
                aiSection(details)
                groupSection(details)
                if details.isGroup {
                    membersSection(details)
                }
                blockSection(details)
                if details.canLeave {
                    Section {
                        #if os(macOS)
                        // Wide, centred and red: it reads as the dangerous action it is.
                        Button { startLeaving(details) } label: {
                            Text(details.bijouId == nil ? "Quitter le groupe" : "Quitter la discussion")
                                .fontWeight(.semibold)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        #else
                        Button(details.bijouId == nil ? "Quitter le groupe" : "Quitter la discussion", role: .destructive) {
                            startLeaving(details)
                        }
                        #endif
                    }
                }
            }
        }
        .navigationTitle("Infos")
        .inlineNavigationTitle()
        #if !os(macOS)
        .navigationDestination(item: $pushedPage) { pageView($0) }
        #endif
        .alert("Renommer le groupe", isPresented: $renaming) {
            TextField("Nom du groupe", text: $newTitle)
            Button("Annuler", role: .cancel) {}
            Button("Renommer") {
                let title = newTitle.trimmingCharacters(in: .whitespaces)
                guard !title.isEmpty else { return }
                run(reportingTo: $error) { try await live.rename(conversationId: conversationId, title: title) }
            }
        }
        .confirmationDialog(details?.bijouId == nil ? "Quitter ce groupe ?" : "Quitter la discussion ?",
                            isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Quitter", role: .destructive) { leave() }
        } message: {
            if let bijou, BijouRules.canRespond(bijou, now: live.now()) {
                Text(BijouRules.declineNeedsConfirmation(bijou, me: live.me)
                     ? "Ta réponse passe à « Non ». Tu ne seras plus organisateur de ce Bijou."
                     : "Ta réponse au Bijou passe à « Non ».")
            }
        }
        .sheet(isPresented: $invitingToBijou) {
            if let bijou { BijouInviteSheet(bijou: bijou).macSheet(width: 420, height: 560) }
        }
        .task(id: details?.bijouId) {
            guard let bijouId = details?.bijouId else { return }
            let observation = ValueObservation.tracking { db in try Queries.bijou(db, id: bijouId) }
            var fetched = false
            do {
                for try await value in observation.values(in: live.store.reader) {
                    bijou = value
                    if value == nil && !fetched {
                        fetched = true
                        Task { _ = try? await live.refreshBijou(id: bijouId) }
                    }
                }
            } catch {}
        }
        .confirmationDialog(AiMemoryText.backfillQuestion, isPresented: $askingBackfill, titleVisibility: .visible) {
            Button(AiMemoryText.readHistory) { setAiMemory(true, backfill: true) }
            Button(AiMemoryText.startNow) { setAiMemory(true, backfill: false) }
            Button(AiMemoryText.cancel, role: .cancel) {}
        }
        .confirmationDialog(AiMemoryText.disableMessage, isPresented: $confirmingMemoryOff, titleVisibility: .visible) {
            Button(AiMemoryText.disableConfirm, role: .destructive) { setAiMemory(false, backfill: false) }
            Button(AiMemoryText.cancel, role: .cancel) {}
        }
        #if os(macOS)
        .sheet(isPresented: $showingMemory) {
            NavigationStack { AiMemoryView(conversationId: conversationId) }
                .macSheet(height: 560)
        }
        #endif
        .confirmationDialog("Ne plus être admin ?", isPresented: $confirmStepDown, titleVisibility: .visible) {
            Button("Ne plus être admin", role: .destructive) { setRole(.member, of: live.me) }
        } message: {
            Text("Un autre admin pourra te nommer à nouveau.")
        }
        .confirmationDialog(newOwner.map { "Nommer \($0.displayName) propriétaire ?" } ?? "",
                            isPresented: Binding(get: { newOwner != nil }, set: { if !$0 { newOwner = nil } }),
                            titleVisibility: .visible, presenting: newOwner) { member in
            Button("Nommer propriétaire") {
                run(reportingTo: $error) { try await live.transferOwner(conversationId: conversationId, to: member.id) }
            }
            .accessibilityIdentifier("groupInfo.confirmOwner")
        } message: { member in
            Text(verbatim: "\(member.displayName) deviendra propriétaire du groupe. Tu resteras admin.")
        }
        .sheet(isPresented: $choosingNewOwner) {
            NewOwnerSheet(candidates: details?.ownerCandidates ?? []) { member in
                run(reportingTo: $error) { try await live.leave(conversationId: conversationId, newOwner: member.id) }
            }
            .macSheet(height: 520)
        }
        .sheet(isPresented: $addingMember) { addMemberSheet.macSheet(height: 520) }
        .sheet(isPresented: $editingNickname) {
            if let details {
                NicknameSheet(live: live, conversationId: conversationId, groupTitle: details.title,
                              nickname: details.me?.nickname, title: details.me?.title)
            }
        }
        .sheet(item: $editingText) { field in
            if let details {
                GroupAboutSheet(live: live, conversationId: conversationId, field: field,
                                description: details.conversation.description,
                                aiInstructions: details.conversation.aiInstructions)
                    .macSheet(height: field == .description ? 340 : 440)
            }
        }
        .photosPicker(isPresented: $showingLibrary, selection: $groupPhotoItem, matching: .images)
        .sheet(isPresented: $choosingEmoji) {
            EmojiPickerSheet(title: "Emoji du groupe") { emoji in
                run(reportingTo: $error) { try await live.setGroupEmoji(conversationId: conversationId, emoji: emoji) }
            }
            .macSheet(width: 360, height: 260)
        }
        #if os(macOS)
        .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            setGroupPhoto {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try Data(contentsOf: url)
            }
        }
        #endif
        .cameraCapture(isPresented: $showingCamera, denied: $cameraDenied) { image in
            setGroupPhoto { await Task.detached(priority: .userInitiated) { image.jpegData(compressionQuality: 0.95) }.value }
        }
        .onChange(of: groupPhotoItem) { _, item in
            guard let item else { return }
            groupPhotoItem = nil
            setGroupPhoto { try await item.loadTransferable(type: Data.self) }
        }
        .errorAlert($error)
        .blockConfirmation($blockRequest) { setBlocked(true, userId: $0.userId) }
        .task {
            let observation = ValueObservation.tracking { db in try Queries.blockedUserIds(db) }.removeDuplicates()
            do {
                for try await value in observation.values(in: live.store.reader) { blockedIds = value }
            } catch {}
        }
        .coverOrSheet(item: Binding(get: { viewerMediaId.map(AvatarPhoto.init) }, set: { viewerMediaId = $0?.id })) {
            PhotoViewer(mediaId: $0.id)
        }
        .task { await loadLeaderboard() }
        .task {
            let me = live.me
            let id = conversationId
            let observation = ValueObservation.tracking { db in try Queries.conversationDetails(db, conversationId: id, me: me) }
            do {
                for try await value in observation.values(in: live.store.reader) {
                    // Left or removed: close Infos. ConversationView below pops itself on the same nil.
                    // Not on the Mac: Infos is an inspector there, not a presentation, and dismiss()
                    // would close the window; the inspector goes away with the conversation.
                    #if !os(macOS)
                    if value == nil && details != nil { dismiss() }
                    #endif
                    details = value ?? details
                }
            } catch {}
        }
        .task {
            let observation = ValueObservation.tracking { db in try Queries.quickReactionsSupported(db) }
            do {
                for try await value in observation.values(in: live.store.reader) { quickReactionsSupported = value }
            } catch {}
        }
        .task {
            let observation = ValueObservation.tracking { db -> SettingsDTO? in
                guard try Queries.settingsSupported(db) else { return nil }
                return try Queries.settings(db)
            }
            do {
                for try await value in observation.values(in: live.store.reader) { settings = value }
            } catch {}
        }
        .task {
            let id = conversationId
            let observation = ValueObservation.tracking { db -> AutoSaveState in
                let settings = try Queries.settings(db)
                return AutoSaveState(account: settings.autoSavePhotos, conversation: settings.autoSavePhotos(in: id),
                                     supported: try Queries.settingsSupported(db))
            }
            do {
                for try await value in observation.values(in: live.store.reader) { autoSave = value }
            } catch {}
        }
        .photosAccessAlert($photosDenied)
    }

    #if os(iOS)
    /// « Enregistrer les photos reçues » here: « Par défaut (Non|Oui) » after the account's setting, « Toujours »,
    /// « Jamais ». A menu, like « Rôle des nouveaux membres ».
    private var autoSaveRow: some View {
        let selection = Binding(get: { autoSave.choice }, set: { (choice: SavePhotos.Choice) in setAutoSave(choice) })
        return Menu {
            Picker(SavePhotos.settingTitle, selection: selection) {
                ForEach(SavePhotos.Choice.allCases, id: \.self) { choice in
                    Text(choice.title(account: autoSave.account)).tag(choice)
                }
            }
        } label: {
            LabeledContent(SavePhotos.settingTitle, value: autoSave.choice.title(account: autoSave.account))
        }
        .accessibilityIdentifier("details.autoSavePhotos")
    }

    /// Written at once, restored if the server refuses. Saving from now on asks for the permission to add to Photos
    /// (the saves themselves never ask); refused, the choice stays and the alert says how to allow it.
    private func setAutoSave(_ choice: SavePhotos.Choice) {
        guard choice != autoSave.choice else { return }
        run(reportingTo: $error) {
            #if DEBUG
            if UITestHooks.usesFixtures {
                try UITestHooks.setConversationAutoSaveLocally(store: live.store, conversationId: conversationId,
                                                               value: choice.value)
                return
            }
            #endif
            try await live.setConversationAutoSave(conversationId: conversationId, value: choice.value)
        }
        if choice.value ?? autoSave.account {
            Task { if !(await PhotoSaver.requestAddAccess()) { photosDenied = true } }
        }
    }
    #endif

    // MARK: Header

    /// Photo (a menu for the group's admins), name with its pencil, « Groupe privé · N membres », the description
    /// with its pencil, then the action buttons.
    private func header(_ details: ConversationDetails) -> some View {
        VStack(spacing: Theme.Spacing.s) {
            headerAvatar(details)
                .overlay { if uploadingPhoto { ProgressView() } }
            HStack(spacing: Theme.Spacing.xs) {
                Text(details.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                if details.canEditGroup {
                    pencil("Renommer le groupe", identifier: "groupInfo.rename") { startRenaming(details) }
                }
            }
            if details.isGroup {
                Text(verbatim: "\(GroupInfoText.visibility(isPublic: details.kind == .publicGroup)) · \(MessageText.memberCount(details.members.count))")
                    .foregroundStyle(.secondary)
                description(details)
            }
            if details.bijouId != nil {
                Text("Le nom, la description et la photo viennent du Bijou.")
                    .font(.footnote)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("groupInfo.fromBijou")
            }
            actionButtons(details)
                .padding(.top, Theme.Spacing.s)
            if details.isMuted() {
                Text(verbatim: "En silence : \(muteLabel(details))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("info.muteState")
            }
        }
    }

    @ViewBuilder private func description(_ details: ConversationDetails) -> some View {
        if let text = details.conversation.description {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text(verbatim: text)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("groupInfo.description")
                if details.canEditGroup {
                    pencil("Modifier la description", identifier: "info.editDescription") { editingText = .description }
                }
            }
            .padding(.top, Theme.Spacing.xs)
        } else if details.canEditGroup {
            Button("Ajouter une description") { editingText = .description }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("info.editDescription")
        }
    }

    /// A small pencil beside what it edits. Borderless: in a List row, a default-styled button fires on a tap
    /// anywhere in the row.
    private func pencil(_ label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "pencil") }
            .buttonStyle(.borderless)
            .help(label)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
    }

    /// Silence for everyone; Classement in a group (unless the server has no stats); Ajouter for the group's admins
    /// (Inviter in a Bijou's discussion).
    private func actionButtons(_ details: ConversationDetails) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            Menu {
                Button("Activées") { mute(until: nil) }
                Button("Silence pendant 8 heures") { mute(until: Date().addingTimeInterval(8 * 3600)) }
                Button("Silence pendant 1 semaine") { mute(until: Date().addingTimeInterval(7 * 86_400)) }
                Button("Toujours en silence") { mute(until: .distantFuture) }
            } label: {
                InfoActionLabel(title: details.isMuted() ? "En silence" : "Silence",
                                systemImage: details.isMuted() ? "bell.slash.fill" : "bell")
            }
            .menuOrder(.fixed)
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .accessibilityValue(muteLabel(details))
            .accessibilityIdentifier("info.action.mute")
            if details.isGroup && !leaderboardUnavailable {
                pageButton(.leaderboard) { InfoActionLabel(title: "Classement", systemImage: "trophy") }
                    .accessibilityIdentifier("info.action.leaderboard")
            }
            if details.bijouId != nil {
                // Inviting follows the Bijou's rights (public, organizer, or a guest where guests may invite).
                if let bijou, BijouRules.canInvite(bijou, me: live.me, now: live.now()) {
                    Button { invitingToBijou = true } label: { InfoActionLabel(title: "Inviter", systemImage: "person.badge.plus") }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("groupInfo.inviteToBijou")
                }
            } else if details.isGroup && details.amAdmin {
                Button { addingMember = true } label: { InfoActionLabel(title: "Ajouter", systemImage: "person.badge.plus") }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("info.action.add")
            }
        }
        .frame(maxWidth: 360)
    }

    // MARK: AI zone

    /// Instructions, memory and external agents: what is set and what I may change. Hidden when empty.
    @ViewBuilder private func aiSection(_ details: ConversationDetails) -> some View {
        let instructions = details.isGroup && (details.conversation.aiInstructions != nil || details.canManageAi)
        let memory = details.isGroup && details.conversation.aiMemoryEnabled.map { details.canManageAi || $0 } == true
        if instructions || memory || details.agentsState != nil {
            Section {
                if instructions { instructionsRow(details) }
                if memory { memoryRows(details) }
                if let state = details.agentsState { agentsRow(details, state) }
            } header: {
                Text("IA")
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    if memory && details.canManageAi {
                        Text(AiMemoryText.help)
                    }
                    if let state = details.agentsState,
                       let footer = AgentsText.footer(state, isGroup: details.isGroup,
                                                      canSwitch: details.canSwitchAgents, other: details.title,
                                                      isSelf: details.isSelf) {
                        Text(footer)
                    }
                }
                .foregroundStyle(Theme.Palette.secondaryText)
            }
        }
    }

    @ViewBuilder private func instructionsRow(_ details: ConversationDetails) -> some View {
        if let text = details.conversation.aiInstructions {
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text("Consigne de @ia").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: text)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("groupInfo.aiInstructions")
                }
                Spacer(minLength: 0)
                if details.canManageAi {
                    pencil("Modifier la consigne", identifier: "info.editAiInstructions") { editingText = .aiInstructions }
                }
            }
        } else {
            Button { editingText = .aiInstructions } label: { Label("Ajouter une consigne", systemImage: "sparkles") }
                #if os(macOS)
                .buttonStyle(.borderless)
                #endif
                .accessibilityIdentifier("info.editAiInstructions")
        }
    }

    /// The AI memory (spec 2026-10-15): admins switch it, every member opens what it remembers.
    @ViewBuilder private func memoryRows(_ details: ConversationDetails) -> some View {
        let isOn = requestedMemory ?? (details.conversation.aiMemoryEnabled == true)
        if details.canManageAi {
            Toggle(isOn: Binding(get: { isOn }, set: { on in
                if on { askingBackfill = true } else { confirmingMemoryOff = true }
            })) {
                Label(AiMemoryText.title, systemImage: "brain")
            }
            .toggleStyle(.switch)
            .disabled(requestedMemory != nil)
            .accessibilityIdentifier("details.aiMemory")
        }
        if isOn { memoryLink }
    }

    /// Admins of a group, or either side of a direct conversation, switch it; a group's members read it.
    @ViewBuilder private func agentsRow(_ details: ConversationDetails, _ state: AgentsState) -> some View {
        if details.canSwitchAgents {
            let allowed = requestedAgents ?? AgentsText.switchIsOn(state)
            Toggle(isOn: Binding(get: { allowed }, set: { setAgents(allowed: $0) })) {
                Label(AgentsText.title, systemImage: "puzzlepiece.extension")
            }
            .toggleStyle(.switch)
            .disabled(requestedAgents != nil)
            .accessibilityIdentifier("info.agents")
        } else {
            LabeledContent {
                Text(state == .allowed ? "Autorisés" : "Bloqués")
            } label: {
                Label(AgentsText.title, systemImage: "puzzlepiece.extension")
            }
            .accessibilityIdentifier("info.agents")
        }
    }

    /// Pushed on the iPhone; a sheet on the Mac (its side panel has no navigation stack of its own).
    @ViewBuilder private var memoryLink: some View {
        #if os(macOS)
        Button { showingMemory = true } label: {
            HStack {
                Label(AiMemoryText.row, systemImage: "list.bullet.rectangle")
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("details.aiMemory.open")
        #else
        NavigationLink { AiMemoryView(conversationId: conversationId) } label: {
            Label(AiMemoryText.row, systemImage: "list.bullet.rectangle")
        }
        .accessibilityIdentifier("details.aiMemory.open")
        #endif
    }

    // MARK: Group zone

    /// Group: public (the owner), role of new members (admins), quick reactions, others' styles. Direct:
    /// quick reactions, others' styles.
    @ViewBuilder private func groupSection(_ details: ConversationDetails) -> some View {
        let isPublic = requestedPublic ?? (details.kind == .publicGroup)
        let role = details.isGroup && details.amAdmin && details.bijouId == nil ? details.newMemberRole : nil
        // A Bijou's discussion keeps the styles row: it is my choice, not the group's.
        let styles = settings.flatMap { $0.supportsConversationChoices ? $0 : nil }
        if details.canChangeVisibility || role != nil || quickReactionsSupported || styles != nil {
            Section {
                if details.canChangeVisibility {
                    Toggle(isOn: Binding(get: { isPublic }, set: { setVisibility(isPublic: $0) })) {
                        Label("Groupe public", systemImage: "number")
                    }
                    .toggleStyle(.switch)
                    .disabled(requestedPublic != nil)
                    .accessibilityIdentifier("details.public")
                }
                if let role { newMemberRoleRow(role) }
                if quickReactionsSupported {
                    pageButton(.quickReactions) { Label("Réactions rapides", systemImage: "face.smiling") }
                        .accessibilityIdentifier("info.quickReactions")
                }
                if let styles { othersStylesRow(styles) }
            } header: {
                Text(details.isGroup ? "Groupe" : "Conversation")
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    if details.canChangeVisibility {
                        Text(GroupVisibility.help(isPublic: isPublic))
                    }
                    if role != nil {
                        Text("Rôle donné aux personnes ajoutées au groupe. Les IA restent membres.")
                    }
                    if styles != nil {
                        Text("Styles des autres : les couleurs et la police que les autres choisissent pour leurs bulles. Personne d'autre ne voit ce choix.")
                    }
                }
                .foregroundStyle(Theme.Palette.secondaryText)
            }
        }
    }

    /// « Styles des autres » (spec 2026-10-20): my own choice for this conversation, direct or group, or
    /// « Comme dans Réglages » (my general setting, recalled in the label). Nobody else sees it.
    /// A menu picker on the Mac, a menu whose row shows the current choice on the iPhone.
    @ViewBuilder private func othersStylesRow(_ settings: SettingsDTO) -> some View {
        let general = settings.showOthersStyles
        let current = OthersStylesChoice(settings.othersStylesChoice(in: conversationId))
        let selection = Binding(get: { current }, set: { (choice: OthersStylesChoice) in
            guard choice != current else { return }
            setOthersStyles(choice)
        })
        #if os(macOS)
        Picker(selection: selection) {
            ForEach(OthersStylesChoice.allCases, id: \.self) { Text($0.label(general: general)).tag($0) }
        } label: {
            Label(OthersStylesChoice.title, systemImage: "paintpalette")
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("details.othersStyles")
        #else
        Menu {
            Picker(OthersStylesChoice.title, selection: selection) {
                ForEach(OthersStylesChoice.allCases, id: \.self) { Text($0.label(general: general)).tag($0) }
            }
        } label: {
            LabeledContent {
                Text(current.label(general: general))
            } label: {
                Label(OthersStylesChoice.title, systemImage: "paintpalette")
            }
        }
        .accessibilityIdentifier("details.othersStyles")
        #endif
    }

    /// Shown at once; the store follows, and goes back (with the menu) if the server refuses.
    private func setOthersStyles(_ choice: OthersStylesChoice) {
        settings?.setOthersStylesChoice(choice.choice, in: conversationId)
        let id = conversationId
        run(reportingTo: $error) {
            #if DEBUG
            if UITestHooks.usesFixtures {
                try UITestHooks.setConversationSettingsLocally(
                    store: live.store, ConversationSettingsRequest(showOthersStyles: choice.choice), conversationId: id)
                return
            }
            #endif
            try await live.setShowOthersStyles(choice.choice, conversationId: id)
        }
    }

    // MARK: Pages

    /// The leaderboard since the group began, opened by the Classement button.
    private var leaderboardPage: some View {
        List {
            Section {
                if let leaderboard {
                    if leaderboard.entries.isEmpty {
                        Text("Pas encore de réactions.").foregroundStyle(.secondary)
                    }
                    ForEach(leaderboard.entries) { entry in
                        let user = leaderboardUsers[entry.userId]
                        HStack(spacing: Theme.Spacing.m) {
                            AvatarView(user: user, size: 28).crowned(entry.userId == leaderboard.kingUserId)
                            Text(ReactionStats.displayName(user))
                            Spacer()
                            Text("\(entry.score)").monospacedDigit().foregroundStyle(.secondary)
                                .accessibilityIdentifier("leaderboard.score.\(entry.userId)")
                        }
                    }
                } else if leaderboardOffline {
                    Text("Classement indisponible hors ligne").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            } header: {
                Text("Depuis le début")
            }
        }
        .navigationTitle("Classement")
        .inlineNavigationTitle()
    }

    /// Mine here, and the group's for its admins: each opens its editor.
    private var quickReactionsPage: some View {
        List {
            Section {
                pageButton(.quick(.mineIn(conversationId: conversationId))) {
                    Label("Mes réactions rapides ici", systemImage: "face.smiling")
                }
                .accessibilityIdentifier("details.quickReactions")
                if details?.isGroup == true && details?.amAdmin == true {
                    pageButton(.quick(.group(conversationId: conversationId))) {
                        Label("Réactions rapides du groupe", systemImage: "person.2")
                    }
                    .accessibilityIdentifier("details.groupQuickReactions")
                }
            } footer: {
                Text("Les emojis du menu d'appui long sur un message.")
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
        }
        .navigationTitle("Réactions rapides")
        .inlineNavigationTitle()
    }

    /// Type-erased: a page holds buttons opening pages.
    private func pageView(_ page: InfoPage) -> AnyView {
        switch page {
        case .leaderboard: AnyView(leaderboardPage)
        case .quickReactions: AnyView(quickReactionsPage)
        case .quick(let scope): AnyView(QuickReactionsView(scope: scope))
        case .shared: AnyView(SharedMediaView(conversationId: conversationId))
        case .bijoux: AnyView(bijouxPage)
        }
    }

    // MARK: Bijoux (spec 2026-11-20-conversation-bijoux-design.md)

    /// The Bijoux born here, 3 at most, then « Voir les N Bijoux »; nothing while none came.
    @ViewBuilder private var bijouxSection: some View {
        if let section = ConversationBijoux.section(bijoux) {
            Section {
                ForEach(section.rows) { bijouButton($0) }
                if let seeAll = section.seeAll {
                    pageButton(.bijoux) { Text(seeAll) }
                        .accessibilityIdentifier("details.bijoux.all")
                }
            } header: {
                Text(ConversationBijoux.title)
            }
        }
    }

    /// « Voir les N Bijoux »: every row, in the same order.
    private var bijouxPage: some View {
        List {
            ForEach(bijoux ?? []) { bijouButton($0) }
        }
        .navigationTitle(ConversationBijoux.title)
        .inlineNavigationTitle()
        .accessibilityIdentifier("details.bijoux.page")
    }

    /// The row of the Bijoux tab; a tap opens the Bijou as the tab does (like « Voir le Bijou »).
    private func bijouButton(_ bijou: BijouDTO) -> some View {
        Button { navigator?.pendingBijouId = bijou.id } label: { BijouRow(bijou: bijou, now: live.now()) }
            .buttonStyle(.plain)
    }

    /// The list from the server. A new conversation (the Mac reuses the panel) hides the previous one's at once; an
    /// error or an older server's 404 hides the section.
    private func loadBijoux() async {
        if bijouxConversationId != conversationId {
            bijoux = nil
            bijouxConversationId = conversationId
        }
        do {
            let list = try await live.conversationBijoux(conversationId: conversationId)
            guard !Task.isCancelled else { return }
            bijoux = list
        } catch {
            // A newer request (a reload, another conversation) took over: it decides.
            guard !Task.isCancelled else { return }
            bijoux = []
        }
    }

    /// Opens a page: pushed on the iPhone, in place in the Mac's side panel.
    @ViewBuilder private func pageButton<Label: View>(_ page: InfoPage, @ViewBuilder label: () -> Label) -> some View {
        #if os(macOS)
        Button { macPage = page } label: {
            if case .leaderboard = page {
                label()
            } else {
                HStack {
                    label()
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        #else
        if case .leaderboard = page {
            Button { pushedPage = page } label: { label() }
                .buttonStyle(.borderless)
        } else {
            NavigationLink { pageView(page) } label: { label() }
        }
        #endif
    }

    // MARK: Actions

    private func setAiMemory(_ on: Bool, backfill: Bool) {
        requestedMemory = on
        run(reportingTo: $error) {
            defer { requestedMemory = nil }
            try await live.setAiMemory(conversationId: conversationId, enabled: on, backfill: backfill)
        }
    }

    private func setAgents(allowed: Bool) {
        requestedAgents = allowed
        run(reportingTo: $error) {
            defer { requestedAgents = nil }
            try await live.setAgentsBlocked(conversationId: conversationId, blocked: !allowed)
        }
    }

    private func setVisibility(isPublic: Bool) {
        requestedPublic = isPublic
        run(reportingTo: $error) {
            defer { requestedPublic = nil }
            try await live.setVisibility(conversationId: conversationId, isPublic: isPublic)
        }
    }

    private func loadLeaderboard() async {
        #if DEBUG
        if UITestHooks.usesFixtures {
            guard UITestHooks.statsFixtures else { leaderboardOffline = true; return }
            await show(UITestHooks.leaderboardFixture)
            return
        }
        #endif
        do {
            await show(try await live.leaderboard(conversationId: conversationId))
        } catch FeatureUnavailable.stats {
            leaderboardUnavailable = true
        } catch {
            leaderboardOffline = true
        }
    }

    private func show(_ board: LeaderboardResponse) async {
        let ids = board.entries.map(\.userId)
        leaderboardUsers = (try? await live.store.reader.read { db in
            try UserRecord.fetchAll(db, keys: ids)
        }).map { Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) }) } ?? [:]
        leaderboard = board
    }

    private var addMemberSheet: some View {
        let memberIds = Set(details?.members.map(\.member.userId) ?? [])
        return NavigationStack {
            List(directory.filter { !memberIds.contains($0.id) }, id: \.id) { user in
                Button {
                    addingMember = false
                    Task { @MainActor in
                        do {
                            try await live.addMember(conversationId: conversationId, userId: user.id)
                        } catch let failure {
                            // 403 `blocked`: that person blocked me (#3), said without telling it.
                            error = UserFacingError.addMemberMessage(for: failure)
                        }
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.m) {
                        AvatarView(user: user, size: 36)
                        Text(user.displayName).foregroundStyle(Color.primary)
                        if user.isBot { BotTag() }
                    }
                    .frame(minHeight: Theme.Size.minTapTarget)
                }
            }
            .navigationTitle("Ajouter un membre")
            .inlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { addingMember = false } } }
        }
        .task {
            try? await live.refreshDirectory()
            directory = (try? await live.store.reader.read { [me = live.me] db in try Queries.directory(db, me: me) }) ?? []
        }
    }

    private func startRenaming(_ details: ConversationDetails) {
        newTitle = details.title
        renaming = true
    }

    // MARK: Members and roles

    #if os(macOS)
    private static let memberActionsHint = "Clic droit sur un membre pour changer son rôle."
    #else
    private static let memberActionsHint = "Appui long sur un membre pour changer son rôle."
    #endif

    private func membersSection(_ details: ConversationDetails) -> some View {
        Section {
            // In a group, my own row comes first: it opens my nickname and title (#261).
            ForEach(details.isGroup ? details.members.filter { $0.id == live.me } + details.members.filter { $0.id != live.me }
                                    : details.members) { member in
                memberRow(member, in: details)
            }
        } header: {
            Text(MessageText.memberCount(details.members.count))
        } footer: {
            if details.members.contains(where: { details.actions(for: $0).contains { $0 != .remove } }) {
                Text(Self.memberActionsHint)
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
        }
    }

    /// A member with their role on the right; an admin changes it from the row's menu (long press on
    /// the iPhone, right click on the Mac). Removing also stays a swipe.
    private func memberRow(_ member: MemberRow, in details: ConversationDetails) -> some View {
        let actions = details.actions(for: member)
        return HStack(spacing: Theme.Spacing.m) {
            AvatarView(user: member.user, size: 36)
                .crowned(details.isGroup && details.conversation.kingUserId == member.member.userId)
                .opensPhoto(AvatarViewer.mediaId(for: member.user),
                            label: "Photo de profil de \(member.displayName)") { viewerMediaId = $0 }
            memberNames(member, in: details)
            if member.isBot { BotTag() } else if member.isSystem { SystemTag() }
            Spacer()
            if details.isOwner(member.id) {
                Text("Propriétaire").font(.caption).foregroundStyle(.secondary)
            } else if member.member.isAdmin {
                Text("Admin").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: Theme.Size.minTapTarget)
        .contentShape(Rectangle())
        .onTapGesture { if isMyGroupRow(member, in: details) { editingNickname = true } }
        .accessibilityAddTraits(isMyGroupRow(member, in: details) ? .isButton : [])
        .accessibilityIdentifier(isMyGroupRow(member, in: details) ? "details.me" : "details.member")
        .modifier(MemberActionsMenu(actions: actions, block: blockItem(for: member)) { perform($0, on: member) })
        .swipeActions {
            if actions.contains(.remove) {
                Button("Retirer", role: .destructive) { perform(.remove, on: member) }
            }
        }
    }

    /// « Bloquer <nom> » or « Débloquer <nom> » in a member's menu (#3): a person's account other than mine.
    private func blockItem(for member: MemberRow) -> MemberBlockItem? {
        guard Blocking.canBlock(member.user, me: live.me) else { return nil }
        let name = member.displayName
        if blockedIds.contains(member.id) {
            return MemberBlockItem(title: Blocking.unblockTitle(name), blocks: false) { setBlocked(false, userId: member.id) }
        }
        return MemberBlockItem(title: Blocking.blockTitle(name), blocks: true) {
            blockRequest = BlockRequest(userId: member.id, name: name)
        }
    }

    /// The person of a direct conversation (#3): « Bloquer <nom> » (with a confirmation) or « Débloquer <nom> ».
    @ViewBuilder private func blockSection(_ details: ConversationDetails) -> some View {
        if !details.isGroup, !details.isSelf, let person = details.directPerson, Blocking.canBlock(person, me: live.me) {
            Section {
                if blockedIds.contains(person.id) {
                    Button(Blocking.unblockTitle(person.displayName)) { setBlocked(false, userId: person.id) }
                        .accessibilityIdentifier("details.unblock")
                } else {
                    Button(Blocking.blockTitle(person.displayName), role: .destructive) {
                        blockRequest = BlockRequest(userId: person.id, name: person.displayName)
                    }
                    .accessibilityIdentifier("details.block")
                }
            } footer: {
                if blockedIds.contains(person.id) {
                    Text("Ni toi ni \(person.displayName) ne pouvez écrire dans cette conversation.")
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
            }
            #if os(macOS)
            .buttonStyle(.borderless)
            #endif
        }
    }

    private func setBlocked(_ blocked: Bool, userId: String) {
        run(reportingTo: $error) { try await live.setBlocked(blocked, userId: userId) }
    }

    private func isMyGroupRow(_ member: MemberRow, in details: ConversationDetails) -> Bool {
        details.isGroup && member.id == live.me
    }

    /// The name, then in grey `@real name · title` (#261); my own row in a group says what I chose, or invites to.
    @ViewBuilder private func memberNames(_ member: MemberRow, in details: ConversationDetails) -> some View {
        let name = details.isGroup ? member.name : .real(member.displayName)
        VStack(alignment: .leading, spacing: 1) {
            if member.id == live.me {
                Text("\(member.displayName) (toi)")
                if details.isGroup {
                    let subtitle = NicknameForm.ownSubtitle(nickname: member.member.nickname, title: member.member.title)
                    Text(subtitle).font(.footnote)
                        .foregroundStyle(subtitle == NicknameForm.addPrompt ? Theme.Palette.accent : Theme.Palette.secondaryText)
                }
            } else {
                Text(name.primary)
                if let subtitle = name.memberSubtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(Theme.Palette.secondaryText)
                }
            }
        }
    }

    private func perform(_ action: MemberAction, on member: MemberRow) {
        let userId = member.id
        switch action {
        case .makeAdmin: setRole(.admin, of: userId)
        case .removeAdmin: setRole(.member, of: userId)
        case .stepDown: confirmStepDown = true
        case .makeOwner: newOwner = member
        case .remove:
            run(reportingTo: $error) { try await live.removeMember(conversationId: conversationId, userId: userId) }
        }
    }

    private func setRole(_ role: MemberRole, of userId: String) {
        run(reportingTo: $error) { try await live.setMemberRole(conversationId: conversationId, userId: userId, role: role) }
    }

    /// Admins choose (a picker on the Mac, a menu on the iPhone).
    @ViewBuilder private func newMemberRoleRow(_ role: MemberRole) -> some View {
        let title = "Rôle des nouveaux membres"
        let selection = Binding(get: { role }, set: { (choice: MemberRole) in
            guard choice != role else { return }
            run(reportingTo: $error) { try await live.setNewMemberRole(conversationId: conversationId, role: choice) }
        })
        #if os(macOS)
        Picker(title, selection: selection) {
            ForEach(MemberRole.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("groupInfo.newMemberRole")
        #else
        Menu {
            Picker(title, selection: selection) {
                ForEach(MemberRole.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            LabeledContent(title, value: role.title)
        }
        .accessibilityIdentifier("groupInfo.newMemberRole")
        #endif
    }

    /// The owner names the next owner first while other humans stay (the server refuses otherwise).
    private func startLeaving(_ details: ConversationDetails) {
        if details.leaveNeedsNewOwner { choosingNewOwner = true } else { confirmLeave = true }
    }

    /// Leaving a Bijou's discussion is answering « Non » while the Bijou takes answers; once it is over or cancelled,
    /// leaving only drops the membership (the answer stays). A group: the usual departure.
    private func leave() {
        run(reportingTo: $error) {
            if let bijou, details?.bijouId != nil, BijouRules.canRespond(bijou, now: live.now()) {
                try await live.respond(bijou, .declined)
                await live.syncNow()
            } else {
                try await live.leave(conversationId: conversationId)
            }
        }
    }

    /// The big avatar. A group's admin gets a menu (see, take or choose a photo, choose an emoji, remove either)
    /// with a camera badge; anyone else opens the photo (an emoji opens nothing).
    @ViewBuilder private func headerAvatar(_ details: ConversationDetails) -> some View {
        let emoji = details.avatarEmoji
        let avatar = AvatarView(kind: details.isGroup ? .group : .person(name: details.title),
                                mediaId: details.avatarMediaId, emoji: emoji, size: Theme.Size.profileAvatar)
        let photo = AvatarViewer.conversationMediaId(isGroup: details.isGroup, groupPhoto: details.avatarMediaId,
                                                     other: details.directPerson)
        if details.canEditGroup {
            Menu {
                if let photo {
                    Button("Voir la photo", systemImage: "eye") { viewerMediaId = photo }
                }
                #if os(iOS)
                if CameraPicker.isAvailable {
                    Button("Prendre une photo", systemImage: "camera") {
                        CameraPicker.requestOpen(open: { showingCamera = true }, explainDenied: { cameraDenied = true })
                    }
                }
                #endif
                Button("Choisir dans la photothèque", systemImage: "photo.on.rectangle") { showingLibrary = true }
                #if os(macOS)
                Button("Choisir un fichier…", systemImage: "folder") { showingFileImporter = true }
                #endif
                Button("Choisir un emoji", systemImage: "face.smiling") { choosingEmoji = true }
                    .accessibilityIdentifier("groupInfo.chooseEmoji")
                // Removes the photo or the emoji, whichever is set.
                if details.avatarMediaId != nil || emoji != nil {
                    Button(emoji == nil ? "Retirer la photo" : "Retirer l'emoji", systemImage: "trash", role: .destructive) {
                        run(reportingTo: $error) { try await live.removeGroupPhoto(conversationId: conversationId) }
                    }
                    .accessibilityIdentifier("groupInfo.removePhoto")
                }
            } label: {
                avatar.overlay(alignment: .bottomTrailing) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Theme.Palette.accent, in: Circle())
                }
            }
            .menuOrder(.fixed)
            #if os(macOS)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            #else
            .buttonStyle(.borderless)
            #endif
            .disabled(uploadingPhoto)
            .help("Changer la photo du groupe")
            .accessibilityLabel("Photo du groupe")
            .accessibilityIdentifier("groupInfo.changePhoto")
        } else {
            avatar.opensPhoto(photo, label: "Photo de \(details.title)") { viewerMediaId = $0 }
        }
    }

    /// No data (an unreadable library item, a photo that cannot be encoded): the error alert, never silence.
    private func setGroupPhoto(loading load: @escaping @MainActor () async throws -> Data?) {
        uploadingPhoto = true
        run(reportingTo: $error) {
            defer { uploadingPhoto = false }
            guard let data = try await load() else { throw ImagePreparationError.unreadable }
            try await live.setGroupPhoto(conversationId: conversationId, data)
        }
    }

    private func muteLabel(_ details: ConversationDetails) -> String {
        guard details.isMuted(), let until = details.me?.mutedUntil else { return "Non" }
        if until > Date().addingTimeInterval(365 * 86_400) { return "Toujours" }
        return DateLabels.mutedUntil(until)
    }

    private func mute(until: Date?) {
        run(reportingTo: $error) { try await live.mute(conversationId: conversationId, until: until) }
    }
}

/// A page of Infos (Classement, Réactions rapides and their editors, « Médias, liens et fichiers », the Bijoux).
private enum InfoPage: Hashable {
    case leaderboard
    case quickReactions
    case quick(QuickReactions.Scope)
    case shared
    case bijoux

    /// Where the Mac's back button goes: an editor back to « Réactions rapides », the rest back to Infos.
    var parent: InfoPage? {
        if case .quick = self { return .quickReactions }
        return nil
    }
}

/// What the Bijoux of a conversation's Infos are loaded for: the conversation, and each reload asked.
private struct BijouxLoad: Equatable {
    let conversationId: String
    let reload: Int
}

/// « Enregistrer les photos reçues » as the details read it: the account's setting, my choice for this conversation,
/// and whether the server has settings (the row is hidden otherwise).
private struct AutoSaveState: Equatable, Sendable {
    var account = SettingsDTO().autoSavePhotos
    var conversation: Bool?
    var supported = false

    var choice: SavePhotos.Choice { SavePhotos.Choice(conversation) }
}

/// One of the Silence · Classement · Ajouter buttons under the header.
private struct InfoActionLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        VStack(spacing: Theme.Spacing.xs) {
            Image(systemName: systemImage).font(.system(size: 18)).frame(height: 22)
            Text(title).font(.caption)
        }
        .foregroundStyle(Theme.Palette.accent)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(Theme.Palette.raisedFill, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Texts of the external agents switch (spec 2026-10-20).
enum AgentsText {
    static let title = "Agents IA externes"

    /// My switch is on while I do not refuse them: a direct conversation blocked by the other side keeps it on.
    static func switchIsOn(_ state: AgentsState) -> Bool {
        switch state {
        case .allowed, .blockedByOther: true
        case .blockedByGroup, .blockedByMe: false
        }
    }

    /// `isSelf`: the conversation with myself (« Toi »), where only my own agent could read.
    static func footer(_ state: AgentsState, isGroup: Bool, canSwitch: Bool, other: String, isSelf: Bool = false) -> String? {
        if isGroup {
            if canSwitch {
                return "Désactivé : les agents (Claude, ChatGPT…) branchés par les membres ne voient plus cette conversation. @ia n'est pas concernée."
            }
            return state == .allowed ? nil
                : "Bloqués par un admin : les agents branchés par les membres ne voient pas cette conversation."
        }
        if isSelf {
            return state == .blockedByMe ? "Ton agent ne voit pas cette conversation."
                : "Désactivé : ton agent ne verra pas cette conversation."
        }
        switch state {
        case .allowed, .blockedByGroup:
            return "Désactivé : ni ton agent ni celui de \(other) ne verront cette conversation."
        case .blockedByMe:
            return "Ni ton agent ni celui de \(other) ne voient cette conversation."
        case .blockedByOther(let name):
            return "\(name) a bloqué les agents IA externes : ni ton agent ni le sien ne voient cette conversation."
        }
    }
}

/// « Groupe privé » / « Groupe public », under the group's name.
private enum GroupInfoText {
    static func visibility(isPublic: Bool) -> String { isPublic ? "Groupe public" : "Groupe privé" }
}


private struct AvatarPhoto: Identifiable {
    let id: String
}

/// « Bloquer <nom> » or « Débloquer <nom> » at the end of a member's menu (#3).
private struct MemberBlockItem {
    let title: String
    /// Blocks (destructive, asks first) rather than unblocks.
    let blocks: Bool
    let perform: () -> Void
}

/// A member's menu: long press on the iPhone, right click on the Mac; none without any action.
private struct MemberActionsMenu: ViewModifier {
    let actions: [MemberAction]
    var block: MemberBlockItem? = nil
    let perform: (MemberAction) -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if actions.isEmpty && block == nil {
            content
        } else {
            content.contextMenu {
                ForEach(actions, id: \.self) { action in
                    Button(role: action == .remove ? .destructive : nil) { perform(action) } label: {
                        Label(action.title, systemImage: action.systemImage)
                    }
                    .accessibilityIdentifier("groupInfo.memberActions.\(action)")
                }
                if let block {
                    if !actions.isEmpty { Divider() }
                    Button(role: block.blocks ? .destructive : nil, action: block.perform) {
                        Label(block.title, systemImage: block.blocks ? "hand.raised" : "hand.raised.slash")
                    }
                    .accessibilityIdentifier("groupInfo.memberActions.block")
                }
            }
        }
    }
}

/// « Quitter le groupe » of the owner while other humans stay: they pick who becomes owner, confirm,
/// then the group is handed over and left.
private struct NewOwnerSheet: View {
    let candidates: [MemberRow]
    let leave: (MemberRow) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: MemberRow?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(candidates) { member in
                        Button { picked = member } label: {
                            HStack(spacing: Theme.Spacing.m) {
                                AvatarView(user: member.user, size: 36)
                                Text(member.displayName).foregroundStyle(Color.primary)
                                Spacer()
                                // Grey, not the button's tint.
                                if member.member.isAdmin { Text("Admin").font(.caption).foregroundStyle(Color.secondary) }
                            }
                            .frame(minHeight: Theme.Size.minTapTarget)
                            .contentShape(Rectangle())
                        }
                        #if os(macOS)
                        .buttonStyle(.plain)
                        #endif
                        .accessibilityIdentifier("groupInfo.newOwner.\(member.id)")
                    }
                } header: {
                    Text("Avant de quitter le groupe, choisis qui en devient propriétaire.")
                        .textCase(nil)
                }
            }
            .navigationTitle("Nouveau propriétaire")
            .inlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
            .confirmationDialog("Quitter le groupe ?",
                                isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }),
                                titleVisibility: .visible, presenting: picked) { member in
                Button("Quitter", role: .destructive) {
                    dismiss()
                    leave(member)
                }
            } message: { member in
                Text(verbatim: "\(member.displayName) deviendra propriétaire du groupe.")
            }
        }
    }
}

private extension MemberRole {
    var title: String {
        switch self {
        case .admin: "Admin"
        case .member: "Membre"
        }
    }
}

private extension MemberAction {
    var title: String {
        switch self {
        case .makeAdmin: "Nommer admin"
        case .removeAdmin: "Retirer le rôle d'admin"
        case .makeOwner: "Nommer propriétaire"
        case .remove: "Retirer du groupe"
        case .stepDown: "Ne plus être admin"
        }
    }

    var systemImage: String {
        switch self {
        case .makeAdmin: "checkmark.shield"
        case .removeAdmin, .stepDown: "shield.slash"
        case .makeOwner: "key"
        case .remove: "person.badge.minus"
        }
    }
}

#Preview("Details") {
    NavigationStack { ConversationDetailsView(conversationId: "famille") }.environment(PreviewData.session())
}

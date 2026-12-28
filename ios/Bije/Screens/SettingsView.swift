import BijeKit
import GRDB
import PhotosUI
import SwiftUI

/// « Réglages »: with one account, its settings as before plus « Ajouter un serveur »; with several (multi-server
/// spec), « Comptes » first (each account opens its own settings), then what is common to the app.
struct SettingsView: View {
    /// A sheet (the Mac) has « OK » and a small title; the iPhone's « Réglages » tab has neither.
    var inSheet = true
    @Environment(AccountManager.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @State private var addingServer = false

    var body: some View {
        NavigationStack {
            Group {
                if accounts.hasSeveralAccounts {
                    AccountsOverview(addingServer: $addingServer)
                } else if let first = accounts.lives.first {
                    AccountSettingsView(single: true, addingServer: $addingServer).accountScoped(first.account.id)
                }
            }
            .navigationTitle("Réglages")
            #if os(iOS)
            .navigationBarTitleDisplayMode(inSheet ? .inline : .large)
            #endif
            .toolbar {
                if inSheet { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            }
            .sheet(isPresented: $addingServer) { AddServerSheet().macSheet(width: 480, height: 680) }
        }
    }
}

/// « Comptes » (pastille, the server's name, « Moi : <nom> · <adresse> », its unread messages), « Ajouter un serveur »,
/// then the settings common to the app.
private struct AccountsOverview: View {
    @Binding var addingServer: Bool
    @Environment(AccountManager.self) private var accounts

    var body: some View {
        Form {
            Section("Comptes") {
                ForEach(accounts.accounts) { account in
                    NavigationLink {
                        AccountSettingsView(single: false, addingServer: $addingServer)
                            .accountScoped(account.id)
                            .navigationTitle(account.serverName)
                    } label: {
                        AccountRow(account: account, badge: accounts.badges[account.id],
                                   unread: accounts.unread[account.id] ?? 0)
                    }
                    .accessibilityIdentifier("settings.account.\(account.id)")
                }
                AddServerRow(addingServer: $addingServer)
            }
            AppSection()
        }
    }
}

/// « L'app » (multi-server rule 12): what lives on this device only, for every server at once. What is saved on a
/// server stays in that account's settings.
private struct AppSection: View {
    #if os(macOS)
    @AppStorage("replySuggestions.enabled") private var replySuggestionsEnabled = false
    #endif

    var body: some View {
        #if os(macOS)
        ReplySuggestionsSection(enabled: $replySuggestionsEnabled)
        #else
        Section {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            } label: {
                Label("Autorisations de l'app", systemImage: "gearshape")
            }
            .accessibilityIdentifier("settings.app.permissions")
        } header: {
            Text("L'app")
        } footer: {
            Text("Sur \(DeviceInfo.thisDevice), pour tous tes serveurs : notifications, photos, micro, agenda.")
                .foregroundStyle(Theme.Palette.secondaryText)
        }
        #endif
    }
}

private struct AccountRow: View {
    let account: Account
    let badge: ServerBadge?
    let unread: Int

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            if let badge { ServerBadgeView(badge: badge, size: 36) }
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(account.serverName).font(Theme.Typography.listTitle).lineLimit(1)
                Text("Moi : \(account.displayName ?? "…") · \(ServerKey.host(of: account.serverURL))")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: Theme.Spacing.s)
            if unread > 0 { UnreadBadge(count: Int64(unread)) }
        }
    }
}

private struct AddServerRow: View {
    @Binding var addingServer: Bool
    @Environment(AccountManager.self) private var accounts

    var body: some View {
        Button { addingServer = true } label: {
            Label("Ajouter un serveur", systemImage: "plus.circle")
        }
        .disabled(accounts.list.isFull)
        .accessibilityIdentifier("settings.addServer")
    }
}

#if os(macOS)
private struct ReplySuggestionsSection: View {
    @Binding var enabled: Bool

    var body: some View {
        if LocalReplyModel.isAvailable {
            Section {
                Toggle(isOn: $enabled) {
                    HStack(spacing: Theme.Spacing.s) {
                        Text("Suggestions de réponse")
                        Text("Expérimental")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Theme.Palette.secondaryText.opacity(0.15)))
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
                .accessibilityIdentifier("settings.replySuggestions")
            } header: {
                Text("L'app")
            } footer: {
                Text("Une réponse proposée par l'IA de cet appareil. Rien n'est envoyé au serveur. Tab pour la reprendre.")
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
        }
    }
}
#endif

/// One account's settings: profile (name, avatar), « Inviter quelqu'un », message style, my reminders, the Agenda
/// Bije, devices (list, revoke), « Sur cet appareil », « Mon serveur » for its administrator, help, logout, account
/// deletion. With a single account it is the whole « Réglages » screen, « Ajouter un serveur » and the app's own
/// settings included.
struct AccountSettingsView: View {
    /// The only account: the app's own settings and « Ajouter un serveur » are here too.
    let single: Bool
    @Binding var addingServer: Bool
    @Environment(LiveSession.self) private var live
    @Environment(SessionController.self) private var session
    @Environment(AccountManager.self) private var accounts
    @Environment(\.accountId) private var accountId
    @State private var me: UserRecord?
    @State private var name = ""
    @State private var devices: [DeviceDTO] = []
    @State private var avatarItem: PhotosPickerItem?
    @State private var busy = false
    @State private var confirmLogout = false
    @State private var deletingAccount = false
    @State private var error: String?
    /// False until the server answered `GET /quick-reactions` (and with an older server): no entry.
    @State private var quickReactionsSupported = false
    /// « Enregistrer les photos reçues » (the iPhone's), hidden until the server answered `GET /settings`.
    @State private var autoSave = AutoSavePhotosSetting()
    /// Turned on without the permission to add to Photos: the alert says how to allow it.
    @State private var photosDenied = false
    /// « Notifications de ce serveur » while the server answers.
    @State private var notificationsBusy = false

    private var account: Account? { accountId.flatMap { accounts.account(id: $0) } }

    /// « Se déconnecter de Asso du quartier » with several accounts.
    private var logoutTitle: String {
        guard accounts.hasSeveralAccounts, let account else { return "Se déconnecter" }
        return "Se déconnecter de \(account.serverName)"
    }

    var body: some View {
            Form {
                if single {
                    Section { AddServerRow(addingServer: $addingServer) }
                }
                Section("Profil") {
                    HStack(spacing: Theme.Spacing.l) {
                        AvatarView(user: me, size: Theme.Size.profileAvatar)
                        // Borderless: in a Form row, default-styled buttons all fire on a tap anywhere in the
                        // row, so « Changer la photo » used to also trigger « Retirer la photo ».
                        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                            PhotosPicker("Changer la photo", selection: $avatarItem, matching: .images)
                                .buttonStyle(.borderless)
                            if me?.avatarMediaId != nil {
                                Button("Retirer la photo", role: .destructive) { perform { try await live.removeAvatar() } }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    TextField("Ton nom", text: $name)
                        .autocorrectionDisabled()
                        .onSubmit(saveName)
                    if name.trimmingCharacters(in: .whitespaces) != (me?.displayName ?? "") && !name.isEmpty {
                        Button("Enregistrer le nom", action: saveName).disabled(busy)
                    }
                }

                // « Inviter quelqu'un », always offered (spec 2026-12-27-one-click-server-design.md): on an
                // older server, `InviteView` says so at its first call.
                Section {
                    NavigationLink {
                        InviteView()
                            .accountScoped(accountId)
                    } label: {
                        Label(Invites.title, systemImage: "person.badge.plus")
                    }
                    .accessibilityIdentifier("settings.invite")
                }

                Section("Mes messages") {
                    NavigationLink {
                        MessageStyleView()
                            .accountScoped(accountId)
                    } label: {
                        Label("Style de mes bulles", systemImage: "paintpalette")
                    }
                    .accessibilityIdentifier("settings.messageStyle")
                    if quickReactionsSupported {
                        NavigationLink {
                            QuickReactionsView(scope: .mine)
                                .accountScoped(accountId)
                        } label: {
                            Label("Mes réactions rapides", systemImage: "face.smiling")
                        }
                        .accessibilityIdentifier("settings.quickReactions")
                    }
                    NavigationLink {
                        MyStatsView()
                            .accountScoped(accountId)
                    } label: {
                        Label("Mes stats", systemImage: "chart.bar")
                    }
                    .accessibilityIdentifier("settings.myStats")
                    NavigationLink {
                        MyRemindersView()
                            .accountScoped(accountId)
                    } label: {
                        Label("Mes rappels", systemImage: "alarm")
                    }
                    .accessibilityIdentifier("settings.reminders")
                    // #3: the people I blocked, each with « Débloquer ».
                    NavigationLink {
                        BlockedPeopleView()
                            .accountScoped(accountId)
                    } label: {
                        Label(Blocking.blockedPeopleTitle, systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("settings.blockedPeople")
                }

                #if os(iOS)
                // The phones only (spec 2026-10-20-media-links-files-design.md): the Mac never saves on its own.
                if autoSave.supported {
                    Section {
                        Toggle(SavePhotos.settingTitle, isOn: Binding(get: { autoSave.on }, set: { setAutoSavePhotos($0) }))
                            .accessibilityIdentifier("settings.autoSavePhotos")
                        // Under the photos' (#358): the conversations whose photos save themselves, on the Wi-Fi.
                        Toggle(SavePhotos.videoSettingTitle,
                               isOn: Binding(get: { autoSave.videos }, set: { setAutoSaveVideos($0) }))
                            .accessibilityIdentifier("settings.autoSaveVideos")
                    } header: {
                        Text("Photos")
                    } footer: {
                        Text(SavePhotos.settingHelp)
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
                #endif

                Section {
                    NavigationLink {
                        CalendarFeedView()
                            .accountScoped(accountId)
                    } label: {
                        Label("Agenda Bije", systemImage: "calendar")
                    }
                    .accessibilityIdentifier("settings.calendarFeed")
                } header: {
                    Text("Bijoux")
                } footer: {
                    Text(CalendarFeedView.help).foregroundStyle(Theme.Palette.secondaryText)
                }

                Section {
                    ForEach(devices) { device in
                        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                            HStack {
                                Text(device.name ?? "Appareil sans nom")
                                if device.current { Text("· cet appareil").foregroundStyle(Theme.Palette.secondaryText) }
                            }
                            Text("Vu \(DateLabels.listTimestamp(device.lastSeenAt)) · push \(device.hasPush ? "activé" : "désactivé")")
                                .font(.caption).foregroundStyle(Theme.Palette.secondaryText)
                        }
                        .swipeActions {
                            Button("Révoquer", role: .destructive) { revoke(device) }
                        }
                        #if os(macOS)
                        .contextMenu {
                            Button("Révoquer", role: .destructive) { revoke(device) }
                        }
                        #endif
                    }
                } header: {
                    Text("Appareils")
                } footer: {
                    Text(Self.revokeHint)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }

                // Multi-server rule 10: off, this server stops sending to this device (and nothing of it shows).
                if let account {
                    Section {
                        Toggle("Notifications de ce serveur", isOn: Binding(
                            get: { account.notificationsEnabled },
                            set: { setNotifications($0, accountId: account.id) }))
                            .disabled(notificationsBusy)
                            .accessibilityIdentifier("settings.serverNotifications")
                    } header: {
                        Text("Notifications")
                    } footer: {
                        Text("Seulement sur \(DeviceInfo.thisDevice). Tes autres serveurs continuent de t'avertir.")
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                }

                if single { AppSection() }

                Section("Serveur") {
                    Text(live.serverURL.absoluteString).foregroundStyle(Theme.Palette.secondaryText).textSelection(.enabled)
                    // The administrator: the server's name, colour and logo, for all its members.
                    if let account, account.serverAdmin {
                        NavigationLink {
                            MyServerView(accountId: account.id)
                                .accountScoped(account.id)
                        } label: {
                            Label("Mon serveur", systemImage: "server.rack")
                        }
                        .accessibilityIdentifier("settings.myServer")
                    }
                }

                // My own badge for this server, on this device only.
                if accounts.hasSeveralAccounts, let account {
                    DeviceAppearanceSection(account: account)
                }

                Section("Aide") {
                    Link(destination: AppConfig.privacyURL(for: live.serverURL)) {
                        Label("Confidentialité", systemImage: "hand.raised")
                    }
                    .linkCursor()
                    .accessibilityIdentifier("settings.privacy")
                    Link(destination: AppConfig.termsURL(for: live.serverURL)) {
                        Label(Blocking.termsTitle, systemImage: "doc.text")
                    }
                    .linkCursor()
                    .accessibilityIdentifier("settings.terms")
                    Link(destination: AppConfig.supportURL(for: live.serverURL)) {
                        Label("Assistance", systemImage: "questionmark.circle")
                    }
                    .linkCursor()
                    .accessibilityIdentifier("settings.support")
                }

                Section {
                    Button(logoutTitle, role: .destructive) { confirmLogout = true }
                        .accessibilityIdentifier("settings.logout")
                }

                Section {
                    Button("Supprimer mon compte", role: .destructive) { deletingAccount = true }
                        .accessibilityIdentifier("settings.deleteAccount")
                }
            }
            .confirmationDialog(accounts.hasSeveralAccounts ? "\(logoutTitle) ?" : "Se déconnecter de Bije ?",
                                isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("Se déconnecter", role: .destructive) { Task { await session.logout() } }
            } message: {
                Text("Les messages en cache sur \(DeviceInfo.thisDevice) seront effacés.")
            }
            .errorAlert($error)
            .sheet(isPresented: $deletingAccount) { DeleteAccountView() }
            .onChange(of: avatarItem) { _, item in
                guard let item else { return }
                avatarItem = nil
                perform {
                    guard let data = try await item.loadTransferable(type: Data.self) else { return }
                    try await live.setAvatar(data)
                }
            }
            .task { devices = (try? await live.devices()) ?? [] }
            .task {
                let observation = ValueObservation.tracking { db in try Queries.quickReactionsSupported(db) }
                do {
                    for try await value in observation.values(in: live.store.reader) { quickReactionsSupported = value }
                } catch {}
            }
            .task {
                let observation = ValueObservation.tracking { db -> AutoSavePhotosSetting in
                    let settings = try Queries.settings(db)
                    return AutoSavePhotosSetting(on: settings.autoSavePhotos, videos: settings.autoSaveVideos,
                                                 supported: try Queries.settingsSupported(db))
                }
                do {
                    for try await value in observation.values(in: live.store.reader) { autoSave = value }
                } catch {}
            }
            .photosAccessAlert($photosDenied)
            .task {
                let id = live.me
                let observation = ValueObservation.tracking { db in try Queries.user(db, id: id) }
                do {
                    for try await value in observation.values(in: live.store.reader) {
                        me = value
                        if name.isEmpty { name = value?.displayName ?? "" }
                    }
                } catch {}
            }
    }

    #if os(macOS)
    private static let revokeHint = "Clic droit sur un appareil pour le déconnecter."
    #else
    private static let revokeHint = "Balaye un appareil vers la gauche pour le déconnecter."
    #endif

    private func setNotifications(_ enabled: Bool, accountId: String) {
        notificationsBusy = true
        run(reportingTo: $error) {
            defer { notificationsBusy = false }
            try await accounts.setNotifications(accountId: accountId, enabled: enabled)
        }
    }

    private func revoke(_ device: DeviceDTO) {
        perform {
            try await live.revoke(device: device)
            devices = try await live.devices()
        }
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let problem = OnboardingValidation.displayNameError(trimmed) {
            error = problem
            return
        }
        perform { try await live.updateDisplayName(trimmed) }
    }

    /// `run(reportingTo:)` with the busy flag held for the duration.
    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        run(reportingTo: $error) {
            defer { busy = false }
            try await action()
        }
    }

    #if os(iOS)
    /// Shown at once; the store follows, and goes back (with the switch) if the server refuses. On, it asks for the
    /// permission to add to Photos (the saves themselves never ask); refused, the setting stays (it is the
    /// account's, a second phone may have it) and the alert says how to allow it.
    private func setAutoSavePhotos(_ on: Bool) {
        autoSave.on = on
        let change = UpdateSettingsRequest(autoSavePhotos: on)
        run(reportingTo: $error) {
            #if DEBUG
            if UITestHooks.usesFixtures {
                try UITestHooks.setSettingsLocally(store: live.store, change)
                return
            }
            #endif
            try await live.updateSettings(change)
        }
        if on {
            Task { if !(await PhotoSaver.requestAddAccess()) { photosDenied = true } }
        }
    }

    /// « Enregistrer aussi les vidéos (en Wi-Fi) » (#358), like the photos' switch.
    private func setAutoSaveVideos(_ on: Bool) {
        autoSave.videos = on
        let change = UpdateSettingsRequest(autoSaveVideos: on)
        run(reportingTo: $error) {
            #if DEBUG
            if UITestHooks.usesFixtures {
                try UITestHooks.setSettingsLocally(store: live.store, change)
                return
            }
            #endif
            try await live.updateSettings(change)
        }
        if on {
            Task { if !(await PhotoSaver.requestAddAccess()) { photosDenied = true } }
        }
    }
    #endif
}

/// « Enregistrer les photos reçues » and « Enregistrer aussi les vidéos (en Wi-Fi) » as the settings read them, in one
/// observation.
private struct AutoSavePhotosSetting: Equatable, Sendable {
    var on = SettingsDTO().autoSavePhotos
    var videos = SettingsDTO().autoSaveVideos
    var supported = false
}

#Preview("Settings") {
    SettingsView().environment(PreviewData.accounts())
}

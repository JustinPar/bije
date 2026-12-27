import BijeKit
import GRDB
import PhotosUI
import SwiftUI

/// Profile (name, avatar), « Inviter quelqu'un », message style, my reminders, the Agenda Bije, devices (list, revoke), server, help, logout, account deletion.
struct SettingsView: View {
    /// A sheet (the Mac) has « OK » and a small title; the iPhone's « Réglages » tab has neither.
    var inSheet = true
    @Environment(LiveSession.self) private var live
    @Environment(SessionController.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var me: UserRecord?
    @State private var name = ""
    @State private var devices: [DeviceDTO] = []
    @State private var avatarItem: PhotosPickerItem?
    @State private var busy = false
    @State private var confirmLogout = false
    @State private var deletingAccount = false
    @State private var error: String?
    /// « Inviter quelqu'un »: offered unless the server answered it has no invitations (spec
    /// 2026-12-27-one-click-server-design.md).
    @State private var invitesSupported = true
    /// False until the server answered `GET /quick-reactions` (and with an older server): no entry.
    @State private var quickReactionsSupported = false
    /// « Enregistrer les photos reçues » (the iPhone's), hidden until the server answered `GET /settings`.
    @State private var autoSave = AutoSavePhotosSetting()
    /// Turned on without the permission to add to Photos: the alert says how to allow it.
    @State private var photosDenied = false
    #if os(macOS)
    @AppStorage("replySuggestions.enabled") private var replySuggestionsEnabled = false
    #endif

    var body: some View {
        NavigationStack {
            Form {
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

                if invitesSupported {
                    Section {
                        NavigationLink {
                            InviteView()
                        } label: {
                            Label(Invites.title, systemImage: "person.badge.plus")
                        }
                        .accessibilityIdentifier("settings.invite")
                    }
                }

                Section("Mes messages") {
                    NavigationLink {
                        MessageStyleView()
                    } label: {
                        Label("Style de mes bulles", systemImage: "paintpalette")
                    }
                    .accessibilityIdentifier("settings.messageStyle")
                    if quickReactionsSupported {
                        NavigationLink {
                            QuickReactionsView(scope: .mine)
                        } label: {
                            Label("Mes réactions rapides", systemImage: "face.smiling")
                        }
                        .accessibilityIdentifier("settings.quickReactions")
                    }
                    NavigationLink {
                        MyStatsView()
                    } label: {
                        Label("Mes stats", systemImage: "chart.bar")
                    }
                    .accessibilityIdentifier("settings.myStats")
                    NavigationLink {
                        MyRemindersView()
                    } label: {
                        Label("Mes rappels", systemImage: "alarm")
                    }
                    .accessibilityIdentifier("settings.reminders")
                    // #3: the people I blocked, each with « Débloquer ».
                    NavigationLink {
                        BlockedPeopleView()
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

                #if os(macOS)
                if LocalReplyModel.isAvailable {
                    Section {
                        Toggle(isOn: $replySuggestionsEnabled) {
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
                    } footer: {
                        Text("Une réponse proposée par l'IA de cet appareil. Rien n'est envoyé au serveur. Tab pour la reprendre.")
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
                #endif

                Section("Serveur") {
                    Text(live.serverURL.absoluteString).foregroundStyle(Theme.Palette.secondaryText).textSelection(.enabled)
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
                    Button("Se déconnecter", role: .destructive) { confirmLogout = true }
                }

                Section {
                    Button("Supprimer mon compte", role: .destructive) { deletingAccount = true }
                        .accessibilityIdentifier("settings.deleteAccount")
                }
            }
            .navigationTitle("Réglages")
            #if os(iOS)
            .navigationBarTitleDisplayMode(inSheet ? .inline : .large)
            #endif
            .toolbar {
                if inSheet { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            }
            .confirmationDialog("Se déconnecter de Bije ?", isPresented: $confirmLogout, titleVisibility: .visible) {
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
            .task { invitesSupported = await live.invitesSupported() }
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
    }

    #if os(macOS)
    private static let revokeHint = "Clic droit sur un appareil pour le déconnecter."
    #else
    private static let revokeHint = "Balaye un appareil vers la gauche pour le déconnecter."
    #endif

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
    SettingsView().environment(PreviewData.session()).environment(PreviewData.controller())
}

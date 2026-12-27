import BijeKit
import PhotosUI
import SwiftUI

/// « Sur cet appareil » (an account's settings, several accounts): my short name, colour or image for this server, on
/// this device only. « Rétablir l'apparence du serveur » goes back to the official one.
struct DeviceAppearanceSection: View {
    let account: Account
    @Environment(AccountManager.self) private var accounts
    @State private var shortName = ""
    @State private var imageItem: PhotosPickerItem?
    @State private var error: String?

    var body: some View {
        Section {
            HStack(spacing: Theme.Spacing.m) {
                if let badge = accounts.badges[account.id] { ServerBadgeView(badge: badge, size: 44) }
                TextField(account.server?.shortName ?? account.shortName, text: $shortName)
                    .autocorrectionDisabled()
                    .onSubmit(saveShortName)
                    .onChange(of: shortName) { _, value in
                        if value.count > 12 { shortName = String(value.prefix(12)) }
                    }
                    .accessibilityIdentifier("appearance.shortName")
            }
            if shortName.trimmingCharacters(in: .whitespaces) != (account.custom.shortName ?? "") {
                Button("Enregistrer le nom court", action: saveShortName)
            }
            PaletteRow(selected: account.custom.color) { color in
                accounts.setCustomization(accountId: account.id, shortName: account.custom.shortName, color: color)
            }
            PhotosPicker(account.custom.hasImage ? "Changer l'image" : "Choisir une image", selection: $imageItem,
                         matching: .images)
                .buttonStyle(.borderless)
            if !account.custom.isEmpty {
                Button("Rétablir l'apparence du serveur") {
                    accounts.resetAppearance(accountId: account.id)
                    shortName = ""
                }
                .accessibilityIdentifier("appearance.reset")
            }
        } header: {
            Text("Sur cet appareil")
        } footer: {
            Text("Ta pastille pour ce serveur, seulement sur \(DeviceInfo.thisDevice). Rien n'est envoyé au serveur.")
                .foregroundStyle(Theme.Palette.secondaryText)
        }
        .onAppear { shortName = account.custom.shortName ?? "" }
        .onChange(of: imageItem) { _, item in
            guard let item else { return }
            imageItem = nil
            run(reportingTo: $error) {
                guard let data = try await item.loadTransferable(type: Data.self) else { return }
                try await accounts.setCustomImage(accountId: account.id, data)
            }
        }
        .errorAlert($error)
    }

    private func saveShortName() {
        accounts.setCustomization(accountId: account.id, shortName: shortName, color: account.custom.color)
    }
}

/// The 8 colours of the palette (the same on the server and every app), the chosen one ringed; « Aucune » first when
/// `allowsNone`.
struct PaletteRow: View {
    let selected: String?
    var allowsNone = true
    let choose: (String?) -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            if allowsNone {
                swatch(nil)
            }
            ForEach(ServerPalette.colors, id: \.self) { swatch($0) }
        }
        .padding(.vertical, Theme.Spacing.xs)
    }

    private func swatch(_ color: String?) -> some View {
        let isSelected = ServerPalette.normalized(selected) == color
        return Button { choose(color) } label: {
            ZStack {
                if let color {
                    Circle().fill(ServerBadgeView.color(color))
                } else {
                    Circle().strokeBorder(Theme.Palette.secondaryText, lineWidth: 1)
                    Image(systemName: "nosign").font(.caption).foregroundStyle(Theme.Palette.secondaryText)
                }
                if isSelected {
                    Circle().strokeBorder(Color.primary, lineWidth: 2).padding(-3)
                }
            }
            .frame(width: 26, height: 26)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ServerPalette.name(of: color) ?? ServerPalette.noneName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// « Mon serveur », for the server's administrator: its logo (« Choisir une photo » / « Retirer »), name, short name and
/// colour, with a preview of the badge as its members see it.
struct MyServerView: View {
    let accountId: String
    @Environment(LiveSession.self) private var live
    @Environment(AccountManager.self) private var accounts
    @State private var name = ""
    @State private var shortName = ""
    @State private var color: String?
    @State private var logoItem: PhotosPickerItem?
    @State private var busy = false
    @State private var error: String?
    @State private var filled = false

    private var account: Account? { accounts.account(id: accountId) }

    /// The badge with the fields as typed, as the members will see it (none of my own choices).
    private var preview: ServerBadge? {
        guard let account else { return nil }
        var official = account
        official.custom = AccountCustomization()
        official.addedAt = .distantPast
        official.server = ServerInfoDTO(name: name.isEmpty ? account.serverName : name,
                                        shortName: shortName.isEmpty ? account.shortName : shortName,
                                        color: color, iconUrl: account.server?.iconUrl)
        return ServerBadges.resolve([official])[account.id]
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: Theme.Spacing.l) {
                    if let preview { ServerBadgeView(badge: preview, size: 64) }
                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        PhotosPicker("Choisir une photo", selection: $logoItem, matching: .images)
                            .buttonStyle(.borderless)
                        if account?.server?.iconUrl != nil {
                            Button("Retirer", role: .destructive) {
                                perform { try await live.removeServerIcon() }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            } header: {
                Text("Logo")
            }

            Section {
                TextField("Nom", text: $name)
                    .accessibilityIdentifier("myServer.name")
                TextField("Nom court (12 caractères)", text: $shortName)
                    .onChange(of: shortName) { _, value in
                        if value.count > 12 { shortName = String(value.prefix(12)) }
                    }
                    .accessibilityIdentifier("myServer.shortName")
            } header: {
                Text("Nom")
            }

            Section {
                PaletteRow(selected: color) { color = $0 }
            } header: {
                Text("Couleur")
            }

            Section {
                if let preview {
                    HStack(spacing: Theme.Spacing.m) {
                        ServerBadgeView(badge: preview, size: 28)
                        Text(preview.shortName).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("chez les membres").font(.caption).foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
                Button("Enregistrer") { save() }
                    .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty
                              || shortName.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("myServer.save")
            } footer: {
                Text("Ces réglages sont visibles par tous ses membres.")
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
        }
        .navigationTitle("Mon serveur")
        .onAppear(perform: fill)
        .onChange(of: logoItem) { _, item in
            guard let item else { return }
            logoItem = nil
            perform {
                guard let data = try await item.loadTransferable(type: Data.self) else { return nil }
                return try await live.setServerIcon(data)
            }
        }
        .errorAlert($error)
    }

    private func fill() {
        guard !filled, let account else { return }
        filled = true
        name = account.server?.name ?? account.serverName
        shortName = account.server?.shortName ?? account.shortName
        color = ServerPalette.normalized(account.server?.color)
    }

    private func save() {
        let change = ServerInfoChange(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                      shortName: shortName.trimmingCharacters(in: .whitespacesAndNewlines),
                                      color: color.map { .set($0) } ?? .remove)
        perform { try await live.updateServerInfo(change) }
    }

    /// The server's answer is shown at once (the members get `server.updated`).
    private func perform(_ action: @escaping @MainActor () async throws -> ServerInfoDTO?) {
        busy = true
        let accountId = accountId
        run(reportingTo: $error) {
            defer { busy = false }
            if let info = try await action() { accounts.applyServerInfo(info, accountId: accountId) }
        }
    }
}

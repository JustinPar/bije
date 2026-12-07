import BijeKit
import GRDB
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Creating or editing a Bijou (docs/superpowers/specs/2026-10-20-bijoux-design.md, « Créer et modifier »): banner,
/// name, start (and an optional end), place, description, « Public », « Les invités peuvent inviter », and, when
/// creating, my groups (« Conversations », #248) and the guests (the origin conversation's members first, with
/// « Inviter tous les membres de <nom> »). The errors show under their field after the first « Créer ». One
/// `client_id` per sheet: a double tap or a retry makes one Bijou. The edit sends what changed only, and ends with
/// « Gérer les organisateurs » and « Annuler le Bijou » (like a contact's « Supprimer » at the bottom of its edit
/// screen).
struct BijouComposerSheet: View {
    enum Mode {
        /// From the Bijoux tab (no origin), a conversation's « + » menu, or a « Qui est chaud ? » suggestion.
        case create(origin: String?, suggestion: BijouSuggestionDTO?)
        case edit(BijouDTO)
    }

    let mode: Mode
    /// What followed « /bijou » in the composer (#267): the name the form starts with.
    var initialTitle = ""
    /// The start the server found in the « /bijou » text (#319); nil: the usual default.
    var initialStart: Date? = nil
    var onDone: (BijouDTO) -> Void = { _ in }

    @Environment(LiveSession.self) private var live
    @Environment(\.dismiss) private var dismiss
    @State private var clientId = BijouForm.newClientId()
    @State private var prepared = false
    @State private var title = ""
    @State private var startsAt = Date()
    @State private var hasEnd = false
    @State private var endsAt = Date()
    @State private var location = ""
    @State private var description = ""
    @State private var isPublic = false
    @State private var guestsCanInvite = false
    @State private var inviteAll = true
    @State private var invitees: Set<String> = []
    /// The humans of the origin conversation, me left out, and its name.
    @State private var originMembers: [String] = []
    @State private var originTitle: String?
    /// My groups, whose members a tap checks (« Conversations », #248).
    @State private var groupCandidates: [BijouInviteGroups.Candidate] = []
    /// A photo just chosen; `removeBanner`: the edit drops the current one.
    @State private var bannerData: Data?
    @State private var removeBanner = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showingLibrary = false
    @State private var showingFileImporter = false
    /// « Créer » was pressed once: the errors show from then on.
    @State private var attempted = false
    @State private var sending = false
    @State private var confirmCancel = false
    @State private var error: String?

    private var editing: BijouDTO? {
        if case .edit(let bijou) = mode { return bijou }
        return nil
    }

    private var origin: String? {
        switch mode {
        case .create(let origin, let suggestion): origin ?? suggestion?.conversationId
        case .edit: nil
        }
    }

    private var suggestion: BijouSuggestionDTO? {
        if case .create(_, let suggestion) = mode { return suggestion }
        return nil
    }

    private var errors: [BijouRules.FormError] {
        BijouRules.validate(title: title, startsAt: startsAt, endsAt: hasEnd ? endsAt : nil, location: location,
                            description: description, originalStartsAt: editing?.startsAt, now: live.now())
    }

    var body: some View {
        NavigationStack {
            Form {
                bannerSection
                Section {
                    field([.titleEmpty, .titleTooLong]) {
                        HStack(alignment: .firstTextBaseline) {
                            TextField("Nom du Bijou", text: $title)
                                .font(.headline)
                                .accessibilityIdentifier("bijouForm.title")
                            Text("\(length(title))/\(BijouRules.maxTitle)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(length(title) > BijouRules.maxTitle ? Theme.Palette.failure
                                                                                   : Theme.Palette.secondaryText)
                                .accessibilityHidden(true)
                        }
                    }
                }
                whenSection
                Section {
                    field([.locationTooLong]) {
                        TextField("Lieu", text: $location)
                            .accessibilityIdentifier("bijouForm.location")
                    }
                    field([.descriptionTooLong]) {
                        TextField("Description", text: $description, axis: .vertical)
                            .lineLimit(3...8)
                            .accessibilityIdentifier("bijouForm.description")
                        if length(description) > BijouRules.maxDescription * 9 / 10 {
                            Text("\(length(description))/\(BijouRules.maxDescription)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.Palette.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
                Section {
                    Toggle("Public", isOn: $isPublic)
                        .accessibilityIdentifier("bijouForm.public")
                    if !isPublic {
                        Toggle("Les invités peuvent inviter", isOn: $guestsCanInvite)
                            .accessibilityIdentifier("bijouForm.guestsCanInvite")
                    }
                } footer: {
                    Text(isPublic ? "Tout le monde sur Bije peut le voir et y répondre."
                                  : "Seules les personnes invitées le voient.")
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                if let bijou = editing { manageSections(bijou) } else { inviteesSection }
            }
            .formStyle(.grouped)
            .bijouInviteGroups($groupCandidates, active: editing == nil)
            .navigationTitle(editing == nil ? "Nouveau Bijou" : "Modifier le Bijou")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                        .disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(editing == nil ? "Créer" : "Enregistrer", action: submit)
                            .fontWeight(.semibold)
                            .accessibilityIdentifier("bijouForm.submit")
                    }
                }
            }
            .interactiveDismissDisabled(sending)
            .errorAlert($error)
        }
        .photosPicker(isPresented: $showingLibrary, selection: $photoItem, matching: .images)
        .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { setBanner(data) }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task { if let data = try? await item.loadTransferable(type: Data.self) { setBanner(data) } }
        }
        .task { prepare() }
    }

    // MARK: Sections

    private var hasBanner: Bool { bannerData != nil || (editing?.banner != nil && !removeBanner) }

    @ViewBuilder private var bannerSection: some View {
        Section {
            Group {
                #if os(macOS)
                bannerMenu
                #else
                if hasBanner {
                    bannerMenu
                } else {
                    Button { showingLibrary = true } label: { bannerPreview }
                        .buttonStyle(.plain)
                }
                #endif
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .accessibilityLabel(hasBanner ? "Changer la bannière" : "Ajouter une bannière")
            .accessibilityIdentifier("bijouForm.banner")
        }
    }

    private var bannerMenu: some View {
        Menu {
            Button("Choisir dans la photothèque", systemImage: "photo.on.rectangle") { showingLibrary = true }
            #if os(macOS)
            Button("Choisir un fichier…", systemImage: "folder") { showingFileImporter = true }
            #endif
            if hasBanner {
                Button("Retirer la photo", systemImage: "trash", role: .destructive) {
                    bannerData = nil
                    removeBanner = true
                }
            }
        } label: {
            bannerPreview
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        #if os(macOS)
        .menuIndicator(.hidden)
        #endif
    }

    private var bannerPreview: some View {
        ZStack {
            if let bannerData, let image = PlatformImage(data: bannerData) {
                Image(platformImage: image).resizable().scaledToFill()
            } else if let banner = editing?.banner, !removeBanner {
                MediaImage(mediaId: banner.id)
            } else {
                Rectangle().fill(Theme.brandGradient)
            }
            if !hasBanner {
                Label("Ajouter une photo", systemImage: "camera.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.Palette.onBrand)
                    .padding(.horizontal, Theme.Spacing.m)
                    .padding(.vertical, Theme.Spacing.s)
                    .background(.black.opacity(0.25), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 140)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if hasBanner {
                Image(systemName: "pencil")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.Palette.onBrand)
                    .frame(width: 30, height: 30)
                    .background(.black.opacity(0.45), in: Circle())
                    .padding(Theme.Spacing.s)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private var whenSection: some View {
        Section {
            field([.startMissing, .startPast, .startTooFar]) {
                DatePicker("Début", selection: startBinding, displayedComponents: [.date, .hourAndMinute])
                    .accessibilityIdentifier("bijouForm.start")
            }
            if hasEnd {
                field([.endBeforeStart, .endTooFar]) {
                    DatePicker("Fin", selection: $endsAt, displayedComponents: [.date, .hourAndMinute])
                        .accessibilityIdentifier("bijouForm.end")
                }
                Button("Retirer la fin", role: .destructive) { hasEnd = false }
                    .accessibilityIdentifier("bijouForm.removeEnd")
            } else {
                Button {
                    endsAt = startsAt.addingTimeInterval(2 * 3600)
                    hasEnd = true
                } label: {
                    Label("Ajouter une fin", systemImage: "plus")
                }
                .accessibilityIdentifier("bijouForm.addEnd")
            }
        }
    }

    /// Moving the start moves the end with it (same length). Only the picker does it: `prepare()` sets both as they are.
    private var startBinding: Binding<Date> {
        Binding(get: { startsAt }, set: { new in
            if hasEnd { endsAt = endsAt.addingTimeInterval(new.timeIntervalSince(startsAt)) }
            startsAt = new
        })
    }

    /// « Conversations » first (the origin left out: it has its switch), then the people.
    @ViewBuilder private var inviteesSection: some View {
        let locked = inviteAll ? Set(originMembers) : []
        BijouGroupPickerSection(candidates: groupCandidates, selected: $invitees, excluded: [live.me],
                                skipped: origin.map { [$0] } ?? [], locked: locked, disabled: sending,
                                identifierPrefix: "bijouForm.group")
        Section {
            if let originTitle, !originMembers.isEmpty {
                Toggle("Inviter tous les membres de \(originTitle)", isOn: $inviteAll)
                    .accessibilityIdentifier("bijouForm.inviteAll")
            }
            MemberPickerList(selected: $invitees, leading: originMembers, excluded: [live.me], locked: locked,
                             disabled: sending, identifierPrefix: "bijouForm.guest")
        } header: {
            Text("Invités")
        } footer: {
            Text("Ils reçoivent une invitation et répondent quand ils veulent.")
                .foregroundStyle(Theme.Palette.secondaryText)
        }
    }

    /// The edit's last rows: the discussion's Infos, where organizers are named (its admins), then cancelling.
    @ViewBuilder private func manageSections(_ bijou: BijouDTO) -> some View {
        Section {
            NavigationLink {
                ConversationDetailsView(conversationId: bijou.conversationId)
            } label: {
                Text("Gérer les organisateurs")
            }
            .disabled(sending)
            .accessibilityIdentifier("bijouForm.organizers")
        }
        Section {
            cancelButton
                .disabled(sending)
                .accessibilityIdentifier("bijouForm.cancelBijou")
                .confirmationDialog("Annuler le Bijou ?", isPresented: $confirmCancel, titleVisibility: .visible) {
                    Button("Annuler le Bijou", role: .destructive) { cancel(bijou) }
                    Button("Ne pas annuler", role: .cancel) {}
                } message: {
                    Text("Les invités ne pourront plus répondre.")
                }
        }
    }

    @ViewBuilder private var cancelButton: some View {
        #if os(macOS)
        // Wide, centred and red, like « Quitter la discussion »: the dangerous action it is.
        Button { confirmCancel = true } label: {
            Text("Annuler le Bijou")
                .fontWeight(.semibold)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        #else
        Button("Annuler le Bijou", role: .destructive) { confirmCancel = true }
        #endif
    }

    /// Characters as the server counts them (code points, trimmed).
    private func length(_ text: String) -> Int {
        text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
    }

    /// A field with the messages of its errors, red, under it in the same row (after the first « Créer »).
    private func field<Content: View>(_ kinds: [BijouRules.FormError],
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            content()
            if attempted {
                ForEach(errors.filter(kinds.contains), id: \.self) { error in
                    Text(error.message)
                        .font(.footnote)
                        .foregroundStyle(Theme.Palette.failure)
                        .accessibilityIdentifier("bijouForm.error.\(error.rawValue)")
                }
            }
        }
    }

    // MARK: Actions

    private func prepare() {
        guard !prepared else { return }
        prepared = true
        if let bijou = editing {
            title = bijou.title
            startsAt = bijou.startsAt
            if let end = bijou.endsAt {
                endsAt = end
                hasEnd = true
            }
            location = bijou.location ?? ""
            description = bijou.description ?? ""
            isPublic = bijou.visibility == .public_
            guestsCanInvite = bijou.guestsCanInvite
            return
        }
        startsAt = BijouRules.defaultStart(now: live.now())
        title = initialTitle
        if let initialStart { startsAt = initialStart }
        if let suggestion {
            title = suggestion.title
            if let start = suggestion.startsAt { startsAt = start }
            location = suggestion.location ?? ""
            // Those who said yes are checked; the whole conversation is not invited.
            invitees = Set(suggestion.yesUserIds)
            inviteAll = false
        }
        if let origin {
            let me = live.me
            let details = try? live.store.reader.read { db in
                try Queries.conversationDetails(db, conversationId: origin, me: me)
            }
            originTitle = details?.title
            originMembers = details?.members.filter { !$0.isBot && !$0.isSystem && $0.id != me }.map(\.id) ?? []
        }
    }

    private func setBanner(_ data: Data) {
        bannerData = data
        removeBanner = false
    }

    private func submit() {
        attempted = true
        guard errors.isEmpty, !sending else { return }
        if let bijou = editing { save(bijou) } else { create() }
    }

    private func create() {
        func text(_ value: String) -> String? {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let lockedIds = inviteAll ? Set(originMembers) : []
        let ids = invitees.subtracting(lockedIds).sorted()
        let form = BijouForm(clientId: clientId, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                             description: text(description), location: text(location), startsAt: startsAt,
                             endsAt: hasEnd ? endsAt : nil, visibility: isPublic ? .public_ : .private_,
                             guestsCanInvite: isPublic ? nil : guestsCanInvite, originConversationId: origin,
                             inviteUserIds: Array(ids.prefix(200)),
                             inviteOriginMembers: origin == nil ? nil : inviteAll && !originMembers.isEmpty,
                             suggestionId: suggestion?.id)
        let banner = bannerData
        sending = true
        Task {
            defer { sending = false }
            do {
                // The same `client_id`: a retry after a failed invitation finds the Bijou already made.
                let bijou = try await live.createBijou(form, banner: banner)
                // At most 200 guests per call: the rest are invited once the Bijou exists (a failure keeps the sheet).
                if ids.count > 200 { try await live.invite(bijou.id, userIds: Array(ids.dropFirst(200))) }
                dismiss()
                onDone(bijou)
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }

    private func save(_ bijou: BijouDTO) {
        let banner: BannerChange
        if let bannerData { banner = .set(bannerData) } else if removeBanner && bijou.banner != nil { banner = .remove } else {
            banner = .keep
        }
        let form = BijouRules.editForm(bijou, title: title, description: description, location: location,
                                       startsAt: startsAt, endsAt: hasEnd ? endsAt : nil,
                                       visibility: isPublic ? .public_ : .private_, guestsCanInvite: guestsCanInvite)
        guard form != nil || !isKeep(banner) else {
            dismiss()
            return
        }
        sending = true
        Task {
            defer { sending = false }
            do {
                let saved = try await live.updateBijou(id: bijou.id, form ?? BijouForm(clientId: nil), banner: banner)
                dismiss()
                onDone(saved)
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }

    /// Cancelled: the sheet closes on the page, now « Annulé ». A Bijou gone meanwhile closes the page itself.
    private func cancel(_ bijou: BijouDTO) {
        sending = true
        Task {
            defer { sending = false }
            do {
                try await live.cancelBijou(bijou.id)
                dismiss()
            } catch BijouError.unavailable {
                dismiss()
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }

    private func isKeep(_ change: BannerChange) -> Bool {
        if case .keep = change { return true }
        return false
    }
}

#Preview("New Bijou") {
    BijouComposerSheet(mode: .create(origin: "famille", suggestion: nil))
        .environment(PreviewData.session())
}

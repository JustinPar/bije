import BijeKit
import SwiftUI

/// Invite link (or code) + name + password; "J'ai déjà un compte" switches to login.
/// No server is built in (#5). « Adresse du serveur » is always visible and is the only source of the server: pasting a
/// full invite link fills it with the link's server, so the person sees (and may correct) the address that receives the
/// name and password; it starts with the last server used. Before a session, the footer links go to the showcase site.
struct OnboardingView: View {
    enum Mode { case register, login }

    @Environment(SessionController.self) private var session
    @State private var mode: Mode = .register
    @State private var invite = ""
    @State private var name = ""
    @State private var password = ""
    @State private var server = ""
    /// « J'accepte les conditions d'utilisation » (#3): « Créer mon compte » waits for it.
    @State private var acceptedTerms = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                VStack(spacing: Theme.Spacing.m) {
                    Image("Logo")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220)
                        .accessibilityLabel("Bije")
                    Text(mode == .register ? "Rejoins tes proches sur Bije." : "Content de te revoir.")
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.l)
                .listRowBackground(Color.clear)
            }

            Section {
                if mode == .register {
                    HStack {
                        // A full link or the bare code: InviteCode.parse (BijeKit) reads both.
                        TextField("Lien ou code d'invitation", text: $invite)
                            .noAutocapitalization()
                            .autocorrectionDisabled()
                            .urlKeyboard()
                            .accessibilityIdentifier("onboarding.invite")
                        PasteButton(payloadType: String.self) { strings in
                            Task { @MainActor in invite = strings.first ?? invite }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.capsule)
                        .tint(Theme.Palette.primary)   // filled, white glyph
                    }
                }
                TextField("Ton nom", text: $name)
                    .textContentType(.username)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("onboarding.name")
                // `.password`, not `.newPassword`: the latter's strong-password sheet swallows typing.
                SecureField("Mot de passe (8 caractères minimum)", text: $password)
                    .textContentType(.password)
                    .accessibilityIdentifier("onboarding.password")
            } footer: {
                if mode == .register {
                    Text("Ton nom est aussi ton identifiant de connexion.")
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
            }

            Section {
                // A neutral example, never a real server (#5).
                TextField("bije.exemple.fr", text: $server)
                    .noAutocapitalization()
                    .autocorrectionDisabled()
                    .urlKeyboard()
                    .accessibilityIdentifier("onboarding.server")
            } header: {
                Text("Adresse du serveur")
            } footer: {
                // Only when the field still holds the link's server: once edited, it is the person's own address.
                Text(fieldMatchesInviteLink
                     ? "Remplie d'après ton lien d'invitation."
                     : "L'adresse du serveur Bije de tes proches, par exemple bije.exemple.fr.")
                    .foregroundStyle(Theme.Palette.secondaryText)
            }

            if mode == .register {
                Section {
                    Toggle(Blocking.termsCheckbox, isOn: $acceptedTerms)
                        .accessibilityIdentifier("onboarding.terms")
                    // The terms of the server in the field when it is valid, else the showcase site's (#5).
                    Link("Lire les conditions d'utilisation", destination: AppConfig.termsURL(for: fieldServerURL))
                        .font(.footnote)
                        .linkCursor()
                        .accessibilityIdentifier("onboarding.termsLink")
                }
            }

            if let error {
                Section {
                    // Label-colored text: the Failure red is AA on white but not on dark cells.
                    Label {
                        Text(error).foregroundStyle(Color.primary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.Palette.failure)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("onboarding.error")
                }
            }

            Section {
                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView().tint(Theme.Palette.onBrand) }
                        Text(mode == .register ? "Créer mon compte" : "Se connecter").font(.headline)
                        Spacer()
                    }
                    .frame(minHeight: Theme.Size.minTapTarget)
                }
                .listRowBackground(Theme.Palette.primary)
                .foregroundStyle(Theme.Palette.onBrand)
                .disabled(busy || (mode == .register && !acceptedTerms))
                .macDefaultAction()
                .accessibilityIdentifier("onboarding.submit")
            }

            Section {
                Button(mode == .register ? "J'ai déjà un compte" : "J'ai une invitation") {
                    mode = mode == .register ? .login : .register
                    error = nil
                }
                .frame(maxWidth: .infinity, minHeight: Theme.Size.minTapTarget)
                .listRowBackground(Color.clear)   // a link under the form, not a field
                .accessibilityIdentifier("onboarding.switch")
                // No server yet: the app's own pages, on the showcase site (#5).
                HStack(spacing: Theme.Spacing.l) {
                    Link("Confidentialité", destination: AppConfig.privacyURL(for: nil))
                        .accessibilityIdentifier("onboarding.privacy")
                    Link("Assistance", destination: AppConfig.supportURL(for: nil))
                        .accessibilityIdentifier("onboarding.support")
                    Link("Conditions", destination: AppConfig.termsURL(for: nil))
                        .accessibilityIdentifier("onboarding.conditions")
                }
                .font(.footnote)
                .linkCursor()
                .buttonStyle(.borderless)   // each link its own tap target inside the row
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                // No server at all (spec 2026-12-27-one-click-server-design.md): how to host one, on the showcase
                // site, in the browser.
                Link(AppConfig.hostingPrompt, destination: AppConfig.hostingURL)
                    .font(.footnote)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .linkCursor()
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("onboarding.hosting")
            }
        }
        // The last server used (kept after a logout, and by an existing installation).
        .onAppear { if server.isEmpty, let last = session.serverURL { server = last.absoluteString } }
        // A full invite link names its server: it replaces the field, which the session then uses. A crafted link
        // (refused by `AppConfig.normalizedServerURL`) gives no server and leaves the field alone.
        .onChange(of: invite) { _, newValue in
            if let linked = InviteCode.serverURL(newValue) { server = linked.absoluteString }
        }
    }

    /// The server named by a full invite link, nil for a bare code or in login mode.
    private var inviteServerURL: URL? { mode == .register ? InviteCode.serverURL(invite) : nil }

    /// The field's address once canonical, nil when empty or unusable.
    private var fieldServerURL: URL? { AppConfig.normalizedServerURL(server) }

    /// The field holds exactly the invite link's server.
    private var fieldMatchesInviteLink: Bool {
        guard let linked = inviteServerURL else { return false }
        return fieldServerURL == linked
    }

    private func submit() async {
        error = nil
        if let problem = OnboardingValidation.displayNameError(name) ?? OnboardingValidation.passwordError(password) {
            error = problem
            return
        }
        busy = true
        defer { busy = false }
        do {
            // The field is the server; the session normalizes it (AppConfig), rejects an unusable one, and falls back
            // on the invite link's server only when the field is empty (nil).
            let raw = server.trimmingCharacters(in: .whitespacesAndNewlines)
            var url: URL?
            if !raw.isEmpty {
                guard let typed = URL(string: raw) else { throw OnboardingError.invalidServerURL }
                url = typed
            }
            switch mode {
            case .register:
                try await session.register(serverURL: url, invite: invite, displayName: name, password: password,
                                           deviceName: DeviceInfo.name, acceptedTerms: acceptedTerms)
            case .login:
                try await session.login(serverURL: url, displayName: name, password: password,
                                        deviceName: DeviceInfo.name)
            }
        } catch {
            self.error = mode == .register ? UserFacingError.registrationMessage(for: error)
                                           : UserFacingError.message(for: error)
        }
    }
}

#Preview("Onboarding") {
    OnboardingView().environment(PreviewData.controller())
}

import BijeKit
import SwiftUI

/// Invite link (or code) + name + password; "J'ai déjà un compte" switches to login.
/// The server field is collapsed under "Serveur".
struct OnboardingView: View {
    enum Mode { case register, login }

    @Environment(SessionController.self) private var session
    @State private var mode: Mode = .register
    @State private var invite = ""
    @State private var name = ""
    @State private var password = ""
    @State private var server = ""
    @State private var showServer = false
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
                DisclosureGroup("Serveur", isExpanded: $showServer) {
                    TextField("https://bije.pariente.org", text: $server)
                        .noAutocapitalization()
                        .autocorrectionDisabled()
                        .urlKeyboard()
                }
            }

            if mode == .register {
                Section {
                    Toggle(Blocking.termsCheckbox, isOn: $acceptedTerms)
                        .accessibilityIdentifier("onboarding.terms")
                    Link("Lire les conditions d'utilisation", destination: AppConfig.termsURL(for: typedServerURL))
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
                Link("Confidentialité", destination: AppConfig.privacyURL(for: typedServerURL))
                    .font(.footnote)
                    .linkCursor()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("onboarding.privacy")
            }
        }
        .onAppear { if server.isEmpty { server = session.serverURL.absoluteString } }
    }

    /// The « Serveur » field once normalized, else the default: where the legal pages are read.
    private var typedServerURL: URL { AppConfig.normalizedServerURL(server) ?? session.serverURL }

    private func submit() async {
        error = nil
        if let problem = OnboardingValidation.displayNameError(name) ?? OnboardingValidation.passwordError(password) {
            error = problem
            return
        }
        busy = true
        defer { busy = false }
        do {
            // The session normalizes the address (AppConfig) and rejects an unusable one.
            let raw = server.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = raw.isEmpty ? session.serverURL : URL(string: raw) else {
                throw OnboardingError.invalidServerURL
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
            if error as? OnboardingError == .invalidServerURL { showServer = true }
            self.error = mode == .register ? UserFacingError.registrationMessage(for: error)
                                           : UserFacingError.message(for: error)
        }
    }
}

#Preview("Onboarding") {
    OnboardingView().environment(PreviewData.controller())
}

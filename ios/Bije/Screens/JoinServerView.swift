import BijeKit
import SwiftUI

/// « Rejoindre <nom> » (multi-server spec, « Ajouter un serveur »): an invitation link of a server where I have no
/// account yet. The server's badge and name, then my name, a password and that server's terms; the account joins the
/// others, nobody is logged out.
struct JoinServerView: View {
    let link: String
    let serverURL: URL
    @Environment(AccountManager.self) private var accounts
    @Environment(AppNavigator.self) private var navigator: AppNavigator?
    @Environment(\.dismiss) private var dismiss
    @State private var controller: SessionController?
    @State private var info: ServerInfoDTO?
    /// `GET /auth/invite/{code}` (rule 11): who invites me, or that the link no longer works. Nil before the answer and
    /// from an older server (the address is shown).
    @State private var invite: InviteCheckDTO?
    @State private var name = ""
    @State private var password = ""
    @State private var acceptedTerms = false
    @State private var busy = false
    @State private var error: String?

    /// The badge as the list will show it: the server's appearance, else its letter on the colour of its address.
    private var badge: ServerBadge? {
        let preview = Account(id: "join", serverURL: serverURL, userId: "", server: info)
        return ServerBadges.resolve([preview])["join"]
    }

    private var serverName: String { info?.name ?? ServerKey.host(of: serverURL) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: Theme.Spacing.m) {
                        if let badge { ServerBadgeView(badge: badge, size: 64) }
                        Text(serverName).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                        if let inviter = invite?.inviterName, !inviter.isEmpty {
                            Text("\(inviter) t'invite sur ce serveur Bije.")
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                                .accessibilityIdentifier("join.inviter")
                        } else {
                            Text(ServerKey.canonical(serverURL))
                                .font(.footnote)
                                .foregroundStyle(Theme.Palette.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.m)
                    .listRowBackground(Color.clear)
                }

                if controller == nil {
                    Section {
                        Text(OnboardingError.accountLimitText)
                    }
                } else if invite?.valid == false {
                    Section {
                        Text("Ce lien d'invitation n'est plus valable.")
                            .accessibilityIdentifier("join.invalid")
                    }
                } else {
                    Section {
                        TextField("Ton nom", text: $name)
                            .textContentType(.username)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("join.name")
                        SecureField("Mot de passe (8 caractères minimum)", text: $password)
                            .textContentType(.password)
                            .accessibilityIdentifier("join.password")
                    } footer: {
                        Text("Ton nom est aussi ton identifiant de connexion sur ce serveur.")
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }

                    Section {
                        Toggle(Blocking.termsCheckbox, isOn: $acceptedTerms)
                            .accessibilityIdentifier("join.terms")
                        // This server's terms, not another one's.
                        Link("Lire les conditions d'utilisation", destination: AppConfig.termsURL(for: serverURL))
                            .font(.footnote)
                            .linkCursor()
                    }

                    if let error {
                        Section {
                            Label {
                                Text(error).foregroundStyle(Color.primary)
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.Palette.failure)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("join.error")
                        }
                    }

                    Section {
                        Button {
                            Task { await join() }
                        } label: {
                            HStack {
                                Spacer()
                                if busy { ProgressView().tint(Theme.Palette.onBrand) }
                                Text("Rejoindre").font(.headline)
                                Spacer()
                            }
                            .frame(minHeight: Theme.Size.minTapTarget)
                        }
                        .listRowBackground(Theme.Palette.primary)
                        .foregroundStyle(Theme.Palette.onBrand)
                        .disabled(busy || !acceptedTerms)
                        .macDefaultAction()
                        .accessibilityIdentifier("join.submit")
                    } footer: {
                        Text("Tes autres serveurs restent connectés.")
                            .foregroundStyle(Theme.Palette.secondaryText)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle("Rejoindre \(serverName)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        accounts.cancelAdding()
                        dismiss()
                    }
                }
            }
        }
        .onAppear { if controller == nil { controller = accounts.beginAdding() } }
        .task {
            // Public: the server's name and logo before any account.
            let api = HTTPAPIClient(baseURL: serverURL, tokens: InMemoryTokenStore())
            info = try? await api.serverInfo()
        }
        .task(id: controller == nil) {
            // Public too: who invites me (an older server answers 404: the address stays).
            guard let controller, let code = InviteCode.parse(link) else { return }
            invite = try? await controller.checkInvite(serverURL: serverURL, code: code)
        }
    }

    private func join() async {
        guard let controller else { return }
        error = nil
        if let problem = OnboardingValidation.displayNameError(name) ?? OnboardingValidation.passwordError(password) {
            error = problem
            return
        }
        busy = true
        defer { busy = false }
        do {
            try await controller.register(serverURL: serverURL, invite: link, displayName: name, password: password,
                                          deviceName: DeviceInfo.name, acceptedTerms: acceptedTerms)
        } catch {
            self.error = UserFacingError.registrationMessage(for: error)
            return
        }
        switch accounts.lastAddOutcome {
        case .duplicate(let accountId)?:
            navigator?.alreadyMember = accounts.account(id: accountId)?.serverName ?? serverName
        case .limitReached?:
            error = OnboardingError.accountLimitText
            return
        case .added?, nil:
            break
        }
        accounts.clearAddOutcome()
        dismiss()
    }
}

/// « Ajouter un serveur » (Réglages › Comptes): the welcome screen's form (an invitation link, or a server's address
/// for an account I already have), in a sheet, for a new account beside the others.
struct AddServerSheet: View {
    @Environment(AccountManager.self) private var accounts
    @Environment(AppNavigator.self) private var navigator: AppNavigator?
    @Environment(\.dismiss) private var dismiss
    @State private var controller: SessionController?
    @State private var started = false

    var body: some View {
        NavigationStack {
            Group {
                if let controller {
                    OnboardingView().environment(controller)
                } else if started {
                    ContentUnavailableView(OnboardingError.accountLimitText, systemImage: "server.rack")
                }
            }
            .navigationTitle("Ajouter un serveur")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        accounts.cancelAdding()
                        dismiss()
                    }
                    .accessibilityIdentifier("addServer.cancel")
                }
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            accounts.clearAddOutcome()
            controller = accounts.beginAdding()
        }
        .onChange(of: accounts.lastAddOutcome) { _, outcome in
            guard let outcome else { return }
            if case .duplicate(let accountId) = outcome {
                navigator?.alreadyMember = accounts.account(id: accountId)?.serverName
            }
            accounts.clearAddOutcome()
            dismiss()
        }
    }
}

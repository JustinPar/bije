import BijeKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// « Réglages » › « Inviter quelqu'un » (spec docs/superpowers/specs/2026-12-27-one-click-server-design.md): a link for
/// one person (1 sign-up) or several (10), valid 7 days, sent with the system's share sheet (« Rejoins-moi sur Bije :
/// <lien> »); below, my invitations in progress, each with « Copier » and « Retirer » (no confirmation). Read from the
/// server each time, never kept on the device. A server older than the invitations: a message in place of the screen.
struct InviteView: View {
    @Environment(LiveSession.self) private var live
    @State private var audience: Invites.Audience = .one
    @State private var invites: [InviteDTO]?
    @State private var failed = false
    @State private var unsupported = false
    @State private var creating = false
    /// The link just created: the share sheet (iPhone) and the « Partager » button stay for it.
    @State private var created: InviteDTO?
    #if os(iOS)
    @State private var sharing: InviteDTO?
    #endif
    /// The code whose link was just copied (« Lien copié » on its row).
    @State private var copiedCode: String?
    @State private var error: String?

    var body: some View {
        Group {
            if unsupported {
                ContentUnavailableView(InviteFailure.unsupported.text, systemImage: "person.badge.plus")
            } else {
                form
            }
        }
        .navigationTitle(Invites.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sharing) { invite in
            ActivityView(text: Invites.shareText(link: invite.link)) { sharing = nil }
                .presentationDetents([.medium, .large])
        }
        #endif
        .errorAlert($error)
        .task { if invites == nil { await load() } }
    }

    private var form: some View {
        Form {
            Section {
                Picker(Invites.title, selection: $audience) {
                    ForEach(Invites.Audience.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("invite.audience")
                Button {
                    create()
                } label: {
                    HStack {
                        Label(Invites.create, systemImage: "link.badge.plus")
                        if creating {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(creating)
                .accessibilityIdentifier("invite.create")
            } footer: {
                Text(Invites.help).foregroundStyle(Theme.Palette.secondaryText)
            }

            if let created {
                Section {
                    Text(created.link)
                        .font(.callout)
                        .textSelection(.enabled)
                        .lineLimit(2)
                    ShareLink(item: Invites.shareText(link: created.link)) {
                        Label("Partager le lien", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("invite.share")
                    copyButton(created)
                }
            }

            Section(Invites.current) {
                if let invites {
                    if invites.isEmpty {
                        Text(Invites.empty).foregroundStyle(Theme.Palette.secondaryText)
                    } else {
                        ForEach(invites) { invite in
                            row(invite)
                        }
                    }
                } else if failed {
                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        Text("Impossible de charger tes invitations.").foregroundStyle(Theme.Palette.secondaryText)
                        Button("Réessayer") { Task { await load() } }
                            .buttonStyle(.borderless)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func row(_ invite: InviteDTO) -> some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            Text(Invites.row(invite))
                .font(.callout)
            Spacer(minLength: 0)
            // Borderless: in a Form row, default-styled buttons all fire on a tap anywhere in the row.
            copyButton(invite)
                .labelStyle(.titleOnly)
            Button(Invites.revoke, role: .destructive) { revoke(invite) }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("invite.revoke")
        }
        .accessibilityElement(children: .contain)
    }

    private func copyButton(_ invite: InviteDTO) -> some View {
        Button {
            Pasteboard.copy(invite.link)
            copiedCode = invite.code
        } label: {
            Label(copiedCode == invite.code ? Invites.copied : Invites.copy,
                  systemImage: copiedCode == invite.code ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("invite.copy")
    }

    private func load() async {
        failed = false
        do {
            invites = try await live.loadInvites()
        } catch is CancellationError {
        } catch {
            if Invites.isUnsupported(error) {
                unsupported = true
            } else {
                failed = true
            }
        }
    }

    private func create() {
        creating = true
        Task {
            defer { creating = false }
            do {
                let invite = try await live.createInvite(for: audience)
                created = invite
                invites = Invites.adding(invite, to: invites ?? [])
                #if os(iOS)
                sharing = invite
                #endif
            } catch {
                if Invites.isUnsupported(error) {
                    unsupported = true
                } else {
                    self.error = UserFacingError.message(for: error)
                }
            }
        }
    }

    private func revoke(_ invite: InviteDTO) {
        Task {
            do {
                try await live.revokeInvite(code: invite.code)
                invites = Invites.removing(invite.code, from: invites ?? [])
                if created?.code == invite.code { created = nil }
                if copiedCode == invite.code { copiedCode = nil }
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }
}

#if os(iOS)
/// The system's share sheet for a text, opened as soon as the link is created (`ShareLink` needs a tap).
private struct ActivityView: UIViewControllerRepresentable {
    let text: String
    /// Sent or cancelled: the sheet goes.
    let onDone: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onDone() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif

#Preview("Inviter quelqu'un") {
    NavigationStack { InviteView() }
        .environment(PreviewData.session())
}

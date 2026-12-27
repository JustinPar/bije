import BijeKit
import GRDB
import SwiftUI

// Reporting a message, blocking a person, the terms of use (#3, docs/superpowers/specs/2026-12-26-report-block-design.md).

/// What « Signaler » is opened on.
struct ReportTarget: Identifiable {
    let messageId: String
    let authorId: String
    /// The author's name in this conversation.
    let authorName: String
    /// « Bloquer aussi <nom> » is offered: a person's account (not the AI, bije_app) that I have not blocked yet.
    let offersBlock: Bool
    var id: String { messageId }
}

/// « Signaler » : an optional reason and « Bloquer aussi <nom> », then the report. Its caller says « Merci, le
/// message a été signalé. » once it is gone.
struct ReportSheet: View {
    let target: ReportTarget
    /// The reason as typed, and whether to block the author too. Throws only when the report failed.
    let submit: (String, Bool) async throws -> ReportOutcome
    /// The report went through (`blockError`: « Bloquer aussi » failed after it, said by the caller).
    let onReported: (ReportOutcome) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var alsoBlock = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(Blocking.reasonPrompt, text: $reason, axis: .vertical)
                        .lineLimit(3...6)
                        .onChange(of: reason) { _, text in
                            // Code points, as the server counts.
                            if text.unicodeScalars.count > Blocking.reasonLimit { reason = Blocking.cut(text) }
                        }
                        .accessibilityIdentifier("report.reason")
                } footer: {
                    Text(Blocking.reportIntro)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                if target.offersBlock {
                    Section {
                        Toggle(Blocking.alsoBlockTitle(target.authorName), isOn: $alsoBlock)
                            .accessibilityIdentifier("report.alsoBlock")
                    } footer: {
                        Text(Blocking.blockedPeopleHelp)
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.Palette.failure)
                    }
                }
            }
            .navigationTitle(Blocking.reportSheetTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else {
                        Button(Blocking.reportTitle) { send() }
                            .accessibilityIdentifier("report.submit")
                    }
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    private func send() {
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let outcome = try await submit(reason, target.offersBlock && alsoBlock)
                onReported(outcome)
                dismiss()
            } catch let failure {
                error = UserFacingError.message(for: failure)
            }
        }
    }
}

/// « Bloquer <nom> », waiting for its confirmation.
struct BlockRequest: Identifiable {
    let userId: String
    let name: String
    var id: String { userId }
}

extension View {
    /// The confirmation of « Bloquer <nom> » (#3): what blocking does, then `block`.
    func blockConfirmation(_ request: Binding<BlockRequest?>, block: @escaping (BlockRequest) -> Void) -> some View {
        confirmationDialog(request.wrappedValue.map { Blocking.blockConfirmationTitle($0.name) } ?? "",
                           isPresented: Binding(get: { request.wrappedValue != nil },
                                                set: { if !$0 { request.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: request.wrappedValue) { shown in
            Button("Bloquer", role: .destructive) { block(shown) }
                .accessibilityIdentifier("block.confirm")
            Button("Annuler", role: .cancel) {}
        } message: { _ in
            Text(Blocking.blockedPeopleHelp)
        }
    }
}

/// In place of the composer of a direct conversation with someone I blocked: « Tu as bloqué <nom>. » and « Débloquer ».
struct BlockedComposerBar: View {
    let name: String
    let onUnblock: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Text(Blocking.blockedByMeText(name))
                .foregroundStyle(Theme.Palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(Blocking.unblockButton, action: onUnblock)
                .buttonStyle(.borderedProminent)
                .tint(Theme.Palette.primary)
                .accessibilityIdentifier("conversation.unblock")
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.m)
        .frame(minHeight: Theme.Size.minTapTarget)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation.blocked")
    }
}

/// Above the composer after a send came back 403 `blocked` while I blocked nobody: never says who.
struct CannotWriteNotice: View {
    var body: some View {
        Label(Blocking.cannotWriteText, systemImage: "hand.raised")
            .font(.footnote)
            .foregroundStyle(Theme.Palette.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.vertical, Theme.Spacing.s)
            .accessibilityIdentifier("conversation.cannotWrite")
    }
}

/// A group message of someone I blocked: a grey line; a tap shows it, for this visit only.
struct HiddenMessageRow: View {
    let onShow: () -> Void

    var body: some View {
        Button(action: onShow) {
            Text(Blocking.hiddenMessageText)
                .font(Theme.Typography.daySeparator)
                .italic()
                .foregroundStyle(Theme.Palette.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.vertical, Theme.Spacing.s)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Afficher le message")
        .accessibilityIdentifier("conversation.hiddenMessage")
    }
}

/// Réglages → « Personnes bloquées »: the list, each with « Débloquer ».
struct BlockedPeopleView: View {
    @Environment(LiveSession.self) private var live
    @State private var people: [BlockedPerson] = []
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                if people.isEmpty {
                    Text(Blocking.noBlockedPeopleText).foregroundStyle(Theme.Palette.secondaryText)
                }
                ForEach(people) { person in
                    HStack(spacing: Theme.Spacing.m) {
                        AvatarView(user: person.user, size: 36)
                        Text(person.name)
                        Spacer()
                        Button(Blocking.unblockButton) {
                            run(reportingTo: $error) { try await live.setBlocked(false, userId: person.id) }
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("blockedPeople.unblock")
                    }
                    .frame(minHeight: Theme.Size.minTapTarget)
                }
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Text(Blocking.blockedPeopleHelp).foregroundStyle(Theme.Palette.secondaryText)
                    Link(Blocking.termsTitle, destination: AppConfig.termsURL(for: live.serverURL))
                        .linkCursor()
                        .accessibilityIdentifier("blockedPeople.terms")
                }
            }
        }
        .navigationTitle(Blocking.blockedPeopleTitle)
        .inlineNavigationTitle()
        .errorAlert($error)
        .task {
            let observation = ValueObservation.tracking { db in try Queries.blockedPeople(db) }
            do {
                for try await value in observation.values(in: live.store.reader) { people = value }
            } catch {}
        }
    }
}

/// The blocking « Conditions d'utilisation » sheet, over the whole app while my settings say I have not accepted
/// them (an account made before #3, or by an older app). Accepted once, for every device of the account. With several
/// accounts, each its own (`TermsGates` in RootView).
enum TermsGate {
    /// Whether that account's terms are accepted, at each change. Only once the server answered `GET /settings`: the
    /// defaults say « accepted ».
    @MainActor
    static func acceptance(of live: LiveSession) -> AsyncStream<Bool> {
        let reader = live.store.reader
        return AsyncStream { continuation in
            let task = Task {
                let observation = ValueObservation.tracking { db -> Bool in
                    guard try Queries.settingsSupported(db) else { return true }
                    return try Queries.settings(db).termsAccepted
                }
                .removeDuplicates()
                do {
                    for try await value in observation.values(in: reader) { continuation.yield(value) }
                } catch {}
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

struct TermsSheet: View {
    let live: LiveSession
    /// « Sur <nom du serveur> » under the title, with two accounts or more (multi-server rule 15).
    var serverName: String? = nil
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let serverName {
                    Section {
                        Text("Sur \(serverName)")
                            .font(.headline)
                            .accessibilityIdentifier("terms.server")
                    }
                }
                Section {
                    Text(Blocking.termsSummary)
                    Link(Blocking.termsLink, destination: AppConfig.termsURL(for: live.serverURL))
                        .linkCursor()
                        .accessibilityIdentifier("terms.link")
                }
                if let error {
                    Section { Text(error).foregroundStyle(Theme.Palette.failure) }
                }
                Section {
                    Button {
                        accept()
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView().tint(Theme.Palette.onBrand) }
                            Text(Blocking.termsAcceptButton).font(.headline)
                            Spacer()
                        }
                        .frame(minHeight: Theme.Size.minTapTarget)
                    }
                    .listRowBackground(Theme.Palette.primary)
                    .foregroundStyle(Theme.Palette.onBrand)
                    .disabled(busy)
                    .macDefaultAction()
                    .accessibilityIdentifier("terms.accept")
                }
            }
            .navigationTitle(Blocking.termsTitle)
            .inlineNavigationTitle()
        }
    }

    private func accept() {
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                try await live.acceptTerms()
            } catch let failure {
                error = UserFacingError.message(for: failure)
            }
        }
    }
}

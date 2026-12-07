import BijeKit
import GRDB
import SwiftUI

/// Réglages > Style de mes bulles: bubble and text colours, typeface, live preview. Those who show the
/// others' styles see my bubbles with it; saving is refused below the AA contrast. Also the switch
/// showing the other members' styles (off by default), one of my settings (the same on all my devices);
/// each conversation can override it in its Infos (`ConversationDetailsView`).
struct MessageStyleView: View {
    @Environment(LiveSession.self) private var live
    @Environment(\.dismiss) private var dismiss
    @State private var bubble = Color(MessageStyle.presets[0].bubble)
    @State private var text = Color(MessageStyle.presets[0].text)
    @State private var typeface = MessageStyle.Typeface.standard
    @State private var hasCustomStyle = false
    @State private var loaded = false
    @State private var busy = false
    @State private var error: String?
    /// « Afficher les styles des autres » (see `MessageStyle.displayed`), mirrored from the store.
    @State private var settings = SettingsState()

    private var draft: MessageStyle { MessageStyle(bubble: RGB(bubble), text: RGB(text), typeface: typeface) }

    var body: some View {
        Form {
            Section { preview }
            Section("Modèles") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Spacing.m) {
                        ForEach(Array(MessageStyle.presets.enumerated()), id: \.offset) { index, preset in
                            Button { apply(preset) } label: {
                                Text("Aa")
                                    .font(.headline)
                                    .fontDesign(preset.typeface.design)
                                    .foregroundStyle(Color(preset.text))
                                    .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
                                    .background(Color(preset.bubble), in: Circle())
                                    .overlay(Circle().stroke(Color.primary.opacity(0.15)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Modèle \(index + 1)")
                        }
                    }
                    .padding(.vertical, Theme.Spacing.xs)
                }
            }
            Section("Couleurs") {
                ColorPicker("Fond de la bulle", selection: $bubble, supportsOpacity: false)
                ColorPicker("Texte", selection: $text, supportsOpacity: false)
            }
            Section("Police") {
                Picker("Police", selection: $typeface) {
                    ForEach(MessageStyle.Typeface.allCases, id: \.self) { face in
                        Text(face.label).fontDesign(face.design).tag(face)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section {
                if !draft.isReadable {
                    Text("Contraste insuffisant : choisis un texte plus clair ou plus foncé que le fond.")
                        .foregroundStyle(Theme.Palette.failure)
                }
                Button("Enregistrer") { save(draft) }
                    .disabled(busy || !draft.isReadable)
                    .accessibilityIdentifier("messageStyle.save")
                if hasCustomStyle {
                    Button("Revenir au style par défaut", role: .destructive) { save(nil) }.disabled(busy)
                }
            } footer: {
                Text("Tes messages gardent ce style chez ceux qui affichent les styles des autres.")
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
            // Hidden until the server answered `GET /settings` (an older server has no settings).
            if settings.supported {
                Section {
                    Toggle("Afficher les styles des autres", isOn: Binding(
                        get: { settings.showOthersStyles },
                        set: { setShowOthersStyles($0) }))
                        .accessibilityIdentifier("messageStyle.showOthers")
                } footer: {
                    Text("Désactivé par défaut. Chaque conversation peut avoir son propre choix, dans ses infos.")
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
            }
        }
        .navigationTitle("Style de mes bulles")
        .inlineNavigationTitle()
        .errorAlert($error)
        .task {
            let observation = ValueObservation.tracking { db in
                SettingsState(showOthersStyles: try Queries.settings(db).showOthersStyles,
                              supported: try Queries.settingsSupported(db))
            }
            do {
                for try await value in observation.values(in: live.store.reader) { settings = value }
            } catch {}
        }
        .task {
            guard !loaded else { return }
            loaded = true
            let id = live.me
            let me = (try? live.store.reader.read { db in try Queries.user(db, id: id) }) ?? nil
            if let me, let current = MessageStyle(user: me) {
                apply(current)
                hasCustomStyle = true
            }
        }
    }

    private var preview: some View {
        Text(InlineMarkdown.attributed("Coucou, on se voit **samedi** ?"))
            .font(Theme.Typography.messageBody)
            .fontDesign(typeface.design)
            .foregroundStyle(text)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .background(bubble, in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("Aperçu : Coucou, on se voit samedi ?")
    }

    private func apply(_ style: MessageStyle) {
        bubble = Color(style.bubble)
        text = Color(style.text)
        typeface = style.typeface
    }

    /// Shown at once; the store follows, and goes back (with the switch) if the server refuses.
    private func setShowOthersStyles(_ on: Bool) {
        settings.showOthersStyles = on
        let change = UpdateSettingsRequest(showOthersStyles: on)
        run(reportingTo: $error) {
            #if DEBUG
            if UITestHooks.usesFixtures {
                try UITestHooks.setSettingsLocally(store: live.store, change)
                return
            }
            #endif
            try await live.updateSettings(change)
        }
    }

    /// Errors go through `messageStyleMessage(for:)`: a refused style and an old server read differently.
    private func save(_ style: MessageStyle?) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                try await live.setMessageStyle(style)
                dismiss()
            } catch {
                self.error = UserFacingError.messageStyleMessage(for: error)
            }
        }
    }
}

/// What the screen observes, in one read.
private struct SettingsState: Equatable {
    var showOthersStyles = SettingsDTO().showOthersStyles
    var supported = false
}

#Preview("Style") {
    NavigationStack { MessageStyleView() }.environment(PreviewData.session())
}

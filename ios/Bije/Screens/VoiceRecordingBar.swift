import BijeKit
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The composer while a voice message is recorded (#14): « Supprimer », a red dot, the running
/// time, « ⏸ » (then « ▶︎ » to listen to the take) and « Envoyer ».
struct VoiceRecordingBar: View {
    let phase: VoiceRecorder.Phase
    let elapsedMs: Int
    var isListening = false
    let onDiscard: () -> Void
    let onPause: () -> Void
    let onListen: () -> Void
    let onSend: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            button("trash", label: "Supprimer", id: "voice.discard", action: onDiscard)
                .foregroundStyle(Theme.Palette.failure)
            Circle()
                .fill(phase == .recording ? Color.red : Color.secondary)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Text(Voice.duration(ms: elapsedMs))
                .monospacedDigit()
                .accessibilityIdentifier("voice.elapsed")
            Spacer()
            if phase == .recording {
                button("pause.circle", label: "Pause", id: "voice.pause", action: onPause)
            } else {
                button(isListening ? "pause.circle" : "play.circle", label: isListening ? "Pause" : "Écouter",
                       id: "voice.listen", action: onListen)
            }
            Button(action: onSend) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.Palette.primary)
            .accessibilityLabel("Envoyer")
            .accessibilityIdentifier("voice.send")
        }
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.vertical, Theme.Spacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice.recording")
    }

    private func button(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2)
                .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

extension View {
    /// « Accès au micro refusé »: how to allow it, with a button to the system settings.
    func microphoneDeniedAlert(_ isPresented: Binding<Bool>) -> some View {
        alert("Accès au micro refusé", isPresented: isPresented) {
            Button(MicrophoneSettings.buttonTitle) { MicrophoneSettings.open() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(MicrophoneSettings.explanation)
        }
    }
}

private enum MicrophoneSettings {
    #if os(iOS)
    static let buttonTitle = "Ouvrir les Réglages"
    static let explanation = "Pour enregistrer un vocal, autorise Bije à utiliser le micro dans Réglages > Bije > Micro."
    @MainActor static func open() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
    #else
    static let buttonTitle = "Ouvrir les Réglages Système"
    static let explanation = "Pour enregistrer un vocal, autorise Bije à utiliser le micro dans Réglages Système > Confidentialité et sécurité > Micro."
    @MainActor static func open() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }
    #endif
}

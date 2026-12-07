import BijeKit
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// « Réagir » sheet (or « Ajouter un emoji », see `title`): a text field that opens on the emoji keyboard (when the user has it enabled;
/// otherwise the globe key switches to it). The first emoji typed is the reaction.
struct EmojiPickerSheet: View {
    var title = "Réagir"
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Spacing.l) {
                Text(EmojiTextField.hint)
                    .foregroundStyle(Theme.Palette.secondaryText)
                EmojiTextField(text: $text)
                    .frame(height: 64)
                Spacer()
            }
            .padding(Theme.Spacing.l)
            .navigationTitle(title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        .onChange(of: text) { _, value in
            guard !value.isEmpty else { return }
            if let emoji = EmojiInput.lastEmoji(in: value) {
                onPick(emoji)
                dismiss()
            } else {
                text = ""                                        // letters typed by mistake
            }
        }
    }
}

#if os(iOS)
/// UITextField asking for the emoji keyboard: SwiftUI's TextField cannot choose the keyboard.
struct EmojiTextField: UIViewRepresentable {
    static let hint = "Choisis un emoji sur le clavier."
    @Binding var text: String

    final class Field: UITextField {
        override var textInputMode: UITextInputMode? {
            UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
        }
    }

    final class Coordinator: NSObject {
        let text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        @objc func changed(_ field: UITextField) { text.wrappedValue = field.text ?? "" }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.textAlignment = .center
        field.font = .systemFont(ofSize: 44)
        field.tintColor = .clear
        field.accessibilityLabel = "Emoji"
        field.accessibilityIdentifier = "emojiPicker.field"
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        DispatchQueue.main.async { field.becomeFirstResponder() }
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        if field.text != text { field.text = text }
    }
}
#else
/// On the Mac: a focused field, with the system's emoji palette opened over it.
struct EmojiTextField: View {
    static let hint = "Choisis un emoji dans la palette (ou tape-le)."
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Emoji", text: $text)
            .font(.system(size: 44))
            .multilineTextAlignment(.center)
            .textFieldStyle(.plain)
            .focused($focused)
            .accessibilityIdentifier("emojiPicker.field")
            .onAppear {
                focused = true
                DispatchQueue.main.async { NSApp.orderFrontCharacterPalette(nil) }
            }
    }
}
#endif

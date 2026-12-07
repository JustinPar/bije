import Foundation

/// A user's own bubble style (Réglages > Style de mes bulles), seen in that user's bubbles by those
/// who show the others' styles (`displayed(for:isMine:showOthers:)`), and always by that user. Colours
/// are absolute (the same in light and dark mode), so the only readability rule is the contrast
/// between the two: WCAG AA (4.5:1), checked here and by the server.
public struct MessageStyle: Equatable, Sendable {
    public enum Typeface: String, CaseIterable, Sendable {
        /// The raw values are the server's `font` keys.
        case standard = "default"
        case rounded
        case serif
        case monospaced

        public var label: String {
            switch self {
            case .standard: "Standard"
            case .rounded: "Arrondie"
            case .serif: "Serif"
            case .monospaced: "Machine à écrire"
            }
        }
    }

    public var bubble: RGB
    public var text: RGB
    public var typeface: Typeface

    public init(bubble: RGB, text: RGB, typeface: Typeface = .standard) {
        self.bubble = bubble
        self.text = text
        self.typeface = typeface
    }

    /// The user's style, nil when they have none, or when the stored pair is malformed or unreadable
    /// (then the default bubble is drawn).
    public init?(user: UserRecord) {
        guard let bubble = user.bubbleColor.flatMap(RGB.init(hex:)),
              let text = user.textColor.flatMap(RGB.init(hex:)) else { return nil }
        self.init(bubble: bubble, text: text, typeface: user.font.flatMap(Typeface.init(rawValue:)) ?? .standard)
        guard isReadable else { return nil }
    }

    /// The style a bubble is drawn with: the author's, except someone else's while the others' styles
    /// are hidden in this conversation (then nil, the default bubble). My own bubble always keeps my style.
    /// `showOthers` is `SettingsDTO.showsOthersStyles(in:)`: my choice for the conversation, else
    /// « Afficher les styles des autres » (Réglages > Style de mes bulles, off by default). Both are my
    /// settings, the same on all my devices; nobody else sees them.
    public static func displayed(for authorStyle: MessageStyle?, isMine: Bool, showOthers: Bool) -> MessageStyle? {
        isMine || showOthers ? authorStyle : nil
    }

    /// Computed on the colours as they are stored (#RRGGBB, rounded to the byte), like the server:
    /// a picker value just above 4.5:1 can round to a stored pair under it.
    public var contrast: Double { Contrast.ratio(bubble.stored, text.stored) }
    public var isReadable: Bool { contrast >= Contrast.aaText }

    /// Ready-made styles offered first in the settings (all AA, checked by MessageStyleTests).
    public static let presets: [MessageStyle] = [
        preset("#1F4FFF", "#FFFFFF", .standard),
        preset("#FFD60A", "#1C1C1E", .rounded),
        preset("#34C759", "#000000", .standard),
        preset("#1C1C1E", "#FFFFFF", .serif),
        preset("#FF6B6B", "#000000", .rounded),
        preset("#6E3AFF", "#FFFFFF", .standard),
        preset("#E8F0FE", "#0B3D91", .monospaced),
    ]

    private static func preset(_ bubble: String, _ text: String, _ typeface: Typeface) -> MessageStyle {
        guard let bubble = RGB(hex: bubble), let text = RGB(hex: text) else { preconditionFailure("bad preset hex") }
        return MessageStyle(bubble: bubble, text: text, typeface: typeface)
    }
}

extension RGB {
    /// "#1F4FFF", the server's format (components clamped to 0...1).
    public var hex: String {
        func byte(_ component: Double) -> Int { Int((min(max(component, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    /// This colour as the server stores it (rounded through `hex`).
    var stored: RGB { RGB(hex: hex) ?? self }
}

/// « Styles des autres » in a conversation's Infos (spec 2026-10-20): my own choice for that conversation,
/// or none (« Comme dans Réglages »: my general setting applies). The same three choices on every client.
public enum OthersStylesChoice: Hashable, CaseIterable, Sendable {
    case general
    case shown
    case hidden

    public static let title = "Styles des autres"

    /// From `SettingsDTO.othersStylesChoice(in:)`.
    public init(_ choice: Bool?) {
        switch choice {
        case .none: self = .general
        case .some(true): self = .shown
        case .some(false): self = .hidden
        }
    }

    /// What `PATCH /conversations/{id}/settings` sends: nil removes my choice.
    public var choice: Bool? {
        switch self {
        case .general: return nil
        case .shown: return true
        case .hidden: return false
        }
    }

    /// The first choice recalls what my general setting (`general`) gives.
    public func label(general: Bool) -> String {
        switch self {
        case .general: general ? "Comme dans Réglages (affichés)" : "Comme dans Réglages (masqués)"
        case .shown: "Affichés"
        case .hidden: "Masqués"
        }
    }
}

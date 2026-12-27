import SwiftUI
import BijeKit

/// Design tokens. Screens use these, never raw colors, sizes or fonts.
/// Colors live in Assets.xcassets (light and dark variants, contrast checked by
/// BijeKitTests/BrandColorTests); everything else is system: SF Pro with Dynamic Type, SF Symbols.
enum Theme {
    enum Palette {
        /// Accent, unread badges, links. #1F4FFF light, #4466FF dark.
        static let primary = Color("BrandPrimary")
        /// App-wide tint for text buttons and links (the asset catalog's AccentColor): BrandPrimary in
        /// light, a lighter #7A90FF in dark so tinted text stays AA on dark grouped and sheet cells.
        /// Filled controls with white content use `primary` instead (white on #7A90FF is not AA).
        static let accent = Color("AccentColor")
        /// Bot avatar, reply bars on incoming bubbles. #5F73FF light, #6F82FF dark.
        static let secondary = Color("BrandSecondary")
        /// Outgoing bubble background (white text). #1F4FFF light, #2F5BFF dark.
        static let bubbleOutgoing = Color("BubbleOutgoing")
        /// Incoming bubble background (same as secondarySystemBackground: #F2F2F7 light, #1C1C1E dark).
        static let bubbleIncoming = Color("IncomingBubble")
        /// Footer and deleted-message text on incoming bubbles. #5F5F66 light, #A0A0A8 dark.
        static let incomingMeta = Color("IncomingMeta")
        /// Secondary text on screen backgrounds and list/form rows (previews, times, captions):
        /// the IncomingMeta color, AA on white, black and grouped cells (system `.secondary` is
        /// only 3.4:1 on white).
        static let secondaryText = Color("IncomingMeta")
        static let onBrand = Color.white
        static let failure = Color("Failure")
        /// Tints behind label-colored text (BotTag, initials); the pairs are checked by BrandColorTests.
        static let tagTintOpacity = 0.18
        static let avatarTintOpacity = 0.15
        /// Surface of a link card on an incoming bubble: raised, white in light, #2C2C2E in dark
        /// (IncomingMeta and label text stay AA on both).
        static let cardOnIncoming = Color(light: RGB(red: 1, green: 1, blue: 1),
                                          dark: RGB(red: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255))
        /// « À répondre » and the weekday of a Bijou's date pill: pink, the tag tones of `BijouRules.TagTone`
        /// (AA on their tint in both modes, BijouRulesTests).
        static let invitePink = bijouTag(.invite)
        static func bijouTag(_ tone: BijouRules.TagTone) -> Color {
            Color(light: tone.colors.light, dark: tone.colors.dark)
        }
        /// The date pill over a banner: white in light, raised grey in dark.
        static let pillSurface = cardOnIncoming
        /// The dot of something new on a toolbar button (« Groupes publics »): the system red, #FF3B30 light,
        /// #FF453A dark, like a notification.
        static let newDot = Color.red
        #if os(iOS)
        /// The screen's own background (a ring around overlapping faces).
        static let screen = Color(uiColor: .systemBackground)
        static let placeholder = Color(uiColor: .tertiarySystemFill)
        /// Behind a selected control (my reaction in the message menu).
        static let selectedFill = Color(uiColor: .systemFill)
        /// Behind the toolbar's buttons: the ring that detaches a dot from the icon it sits on.
        static let barBackground = Color(uiColor: .systemBackground)
        /// A tile raised on a grouped list's background (the Infos action buttons).
        static let raisedFill = Color(uiColor: .secondarySystemGroupedBackground)
        #else
        static let screen = Color(nsColor: .windowBackgroundColor)
        static let placeholder = Color(nsColor: .quaternaryLabelColor)
        static let selectedFill = Color(nsColor: .tertiaryLabelColor).opacity(0.35)
        static let barBackground = Color(nsColor: .windowBackgroundColor)
        static let raisedFill = Color(nsColor: .quaternaryLabelColor).opacity(0.5)
        #endif
    }

    /// A Bijou without a banner photo: the brand's two blues, diagonal.
    static let brandGradient = LinearGradient(colors: [Palette.primary, Palette.secondary],
                                              startPoint: .topLeading, endPoint: .bottomTrailing)

    /// A Bijou without a banner photo in a list: one of these, picked by its id, so the rows differ.
    static let bijouGradients: [LinearGradient] = [
        brandGradient,
        gradient("#FF8A5C", "#E8467C", "#7A3CFF"),
        gradient("#40C9A2", "#2A7DE1"),
        gradient("#F7C948", "#F0803C"),
    ]

    static func bijouGradient(_ seed: String) -> LinearGradient {
        bijouGradients[AuthorColor.index(for: seed) % bijouGradients.count]
    }

    private static func gradient(_ hexes: String...) -> LinearGradient {
        LinearGradient(colors: hexes.compactMap(RGB.init(hex:)).map { Color($0) },
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        /// Between bubbles of one run (same author, < 2 min).
        static let inRun: CGFloat = 2
        /// Before the first bubble of a run.
        static let betweenRuns: CGFloat = 10
    }

    enum Radius {
        static let bubble: CGFloat = 18
        static let thumbnail: CGFloat = 14
        /// A card inside a bubble (link preview).
        static let card: CGFloat = 12
        static let field: CGFloat = 20
    }

    enum Size {
        static let listAvatar: CGFloat = 52
        static let bubbleAvatar: CGFloat = 28
        static let headerAvatar: CGFloat = 32
        static let profileAvatar: CGFloat = 88
        static let minTapTarget: CGFloat = 44
        static let thumbnailMaxWidth: CGFloat = 240
        static let thumbnailMaxHeight: CGFloat = 320
        static let bubbleSideInset: CGFloat = 48
        /// A Bijou's thumbnail in the list.
        static let bijouThumbnail: CGFloat = 56
    }

    enum Typography {
        static let messageBody = Font.body
        static let messageMeta = Font.caption2
        static let author = Font.caption.weight(.semibold)
        /// `@real name` after a nickname (#261): same size as the name, not bold.
        static let authorReal = Font.caption
        static let listTitle = Font.headline
        static let listPreview = Font.subheadline
        static let listTime = Font.caption
        static let badge = Font.caption.weight(.bold).monospacedDigit()
        static let daySeparator = Font.caption.weight(.medium)
        static let tag = Font.caption2.weight(.bold)
        /// A Bijou's list tag (« À répondre », « ✓ J'y vais »).
        static let bijouTag = Font.caption.weight(.semibold)
        /// The date pill: a small calendar leaf (fixed sizes, it is drawn over a picture).
        static let pillSmall = Font.system(size: 10, weight: .bold)
        static let pillWeekdayLarge = Font.system(size: 12, weight: .bold)
        static let pillDayLarge = Font.system(size: 24, weight: .bold)
    }
}

extension EnvironmentValues {
    /// Server base URL for `GET /media/*`; nil in previews (images show a placeholder).
    @Entry var mediaBaseURL: URL? = nil
    /// The account of the screen (multi-server): set with its session by `accountScoped`.
    @Entry var accountId: String? = nil
    /// Whether others' styles show in this conversation (my choice there, else « Afficher les styles des
    /// autres », both among my settings): observed once by the conversation screen for all its bubbles,
    /// rather than by each bubble.
    @Entry var showOthersMessageStyles: Bool = SettingsDTO().showOthersStyles
}

extension Theme.Palette {
    /// Stable per-person colour of author names in groups (AuthorColorTests checks AA on the screen
    /// background in both modes).
    static func author(_ userId: String) -> Color {
        let pair = AuthorColor.pair(for: userId)
        return Color(light: pair.light, dark: pair.dark)
    }
}

extension Color {
    /// A colour that follows the light or dark appearance.
    init(light: RGB, dark: RGB) {
        #if os(iOS)
        self.init(uiColor: UIColor { traits in
            UIColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            NSColor(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
        #endif
    }
}

#if os(iOS)
extension UIColor {
    convenience init(_ rgb: RGB) {
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }
}
#else
extension NSColor {
    convenience init(_ rgb: RGB) {
        self.init(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }
}
#endif

extension Color {
    init(_ rgb: RGB) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

extension MessageStyle.Typeface {
    var design: Font.Design {
        switch self {
        case .standard: .default
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }
}

extension RGB {
    /// sRGB components of `color` in the current appearance, clamped (ColorPicker may give Display P3).
    init(_ color: Color) {
        func clamp(_ component: CGFloat) -> Double { min(max(Double(component), 0), 1) }
        #if os(iOS)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.init(red: clamp(red), green: clamp(green), blue: clamp(blue))
        #else
        // The Mac's ColorPicker can give any colour space: convert to sRGB before reading components.
        let srgb = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(red: clamp(srgb.redComponent), green: clamp(srgb.greenComponent), blue: clamp(srgb.blueComponent))
        #endif
    }
}

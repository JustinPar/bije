import Foundation

/// The French texts of GIFs (#13), shared by the picker, the bubble and the previews.
public enum GifText {
    public static let menuItem = "GIF"
    public static let badge = "GIF"
    public static let preview = "GIF"
    /// Klipy's attribution rules: the field names KLIPY, in capitals.
    public static let searchPlaceholder = "Rechercher sur KLIPY"
    /// Accessibility label of the « Powered by KLIPY » logo.
    public static let attribution = "Propulsé par KLIPY"
    public static let unavailable = "Recherche de GIF indisponible pour le moment"
    public static let noResults = "Aucun GIF trouvé"
    public static let tooLarge = "Ce GIF est trop lourd (15 Mo au plus)"
    public static let tooWide = "Ce GIF est trop grand (1\u{202F}024 px de côté au plus)"
    public static let bubbleLabel = "GIF, toucher pour agrandir"

    /// VoiceOver label of a grid cell: the GIF's title, « GIF » when it has none.
    public static func cellLabel(_ item: GifItem) -> String {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? badge : title
    }
}

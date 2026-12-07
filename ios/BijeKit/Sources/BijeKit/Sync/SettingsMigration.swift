import Foundation

/// The settings each device kept in `UserDefaults` before they moved to the server (#32). Removed
/// after the first successful `GET /settings`, never sent: since the server's reset of 2026-10-20,
/// what it holds was chosen on some device and must win. Kept while the server is too old to have
/// settings.
public struct LegacySettings: @unchecked Sendable {
    /// « Afficher les styles des autres ».
    public static let showOthersStylesKey = "showOthersMessageStyles"

    private let defaults: UserDefaults?

    public init(defaults: UserDefaults?) { self.defaults = defaults }

    /// The app's own values.
    public static var standard: LegacySettings { LegacySettings(defaults: .standard) }
    /// Nothing to hand over (tests, previews).
    public static let none = LegacySettings(defaults: nil)

    /// What this device holds; nil for a setting it never stored.
    public func read() -> UpdateSettingsRequest {
        UpdateSettingsRequest(showOthersStyles: bool(Self.showOthersStylesKey))
    }

    public func remove() {
        defaults?.removeObject(forKey: Self.showOthersStylesKey)
    }

    private func bool(_ key: String) -> Bool? {
        guard let defaults, defaults.object(forKey: key) != nil else { return nil }
        return defaults.bool(forKey: key)
    }
}

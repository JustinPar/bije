import Foundation

/// Limits of a group's description and AI instructions (server: `conversations.rs`).
public enum GroupAbout {
    public static let maxDescription = 500
    public static let maxAiInstructions = 1000

    /// Characters as the server counts them: Unicode scalars, after trimming.
    public static func length(_ text: String) -> Int {
        text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
    }
}

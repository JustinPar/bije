import Foundation

/// Texts of the leaderboard and of « Mes stats ».
public enum ReactionStats {
    /// A member not in the local base yet still gets a row.
    public static func displayName(_ user: UserRecord?) -> String {
        user?.displayName ?? "Quelqu'un"
    }

    /// « +4 vs période précédente », « −3 … », « = période précédente »; nil without a previous period.
    public static func evolution(current: Int, previous: Int?) -> String? {
        guard let previous else { return nil }
        let delta = current - previous
        if delta == 0 { return "= période précédente" }
        return "\(delta > 0 ? "+" : "−")\(abs(delta)) vs période précédente"
    }

    /// The star message as text: a photo shows « 📷 » and its caption, « 📷 Photo » without one; a file
    /// « 📎 » and its caption, « 📎 Fichier » without one (the star message has no file name); a video « 🎬 » and
    /// its caption, « 🎬 Vidéo » without one.
    public static func starText(kind: String, body: String) -> String {
        if kind == "voice" { return Voice.preview(durationMs: nil) }
        guard kind == "image" || kind == "file" || kind == "video" else { return body }
        let caption = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == "file" { return caption.isEmpty ? "📎 Fichier" : "📎 \(caption)" }
        if kind == "video" { return caption.isEmpty ? "🎬 Vidéo" : "🎬 \(caption)" }
        return caption.isEmpty ? "📷 Photo" : "📷 \(caption)"
    }
}

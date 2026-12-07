import Foundation

/// Texts of the AI memory (spec « Clients »), the same on every client.
public enum AiMemoryText {
    public static let title = "Mémoire de l'IA"
    public static let help = "L'IA lit le groupe et retient ce qui compte. Tout le monde peut voir ce qu'elle retient et lui demander d'oublier."
    public static let backfillQuestion = "Lui faire lire l'historique ? (jusqu'aux 2\u{202F}000 derniers messages)"
    public static let readHistory = "Lire l'historique"
    public static let startNow = "Partir de maintenant"
    public static let disableMessage = "L'IA oubliera tout ce qu'elle a appris sur ce groupe."
    public static let disableConfirm = "Désactiver et oublier"
    public static let cancel = "Annuler"
    public static let row = "Ce que l'IA retient"
    public static let people = "Les gens"
    public static let topics = "Sujets en cours"
    public static let dynamics = "Ambiance du groupe"
    public static let footer = "Pour lui faire oublier quelque chose, écris « @ia oublie… »"
    public static let empty = "L'IA n'a encore rien retenu."
    /// Shown instead of `empty` when the screen is open and the memory gets switched off.
    public static let disabled = "La mémoire de l'IA est désactivée."
    public static let unavailable = "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour."

    /// « L'IA lit l'historique… 1 200 / 2 000 ».
    public static func backfill(_ progress: AiMemoryBackfill) -> String {
        "L'IA lit l'historique… \(grouped(progress.done)) / \(grouped(progress.total))"
    }

    /// Thousands apart with a narrow no-break space, as in French: 1 200.
    public static func grouped(_ n: Int) -> String {
        let digits = Array(String(abs(n)))
        var out = ""
        for (i, digit) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append("\u{202F}") }
            out.append(digit)
        }
        return n < 0 ? "-" + out : out
    }

    /// How long ago a memory changed, in whole days elapsed (a date ahead counts 0).
    public static func age(_ date: Date, now: Date) -> String {
        let days = max(0, Int(now.timeIntervalSince(date) / 86_400))
        switch days {
        case 0: return "aujourd'hui"
        case 1: return "hier"
        case 2..<7: return "il y a \(days) jours"
        case 7..<30: return days / 7 == 1 ? "il y a 1 semaine" : "il y a \(days / 7) semaines"
        case 30..<365: return "il y a \(days / 30) mois"
        default: return days / 365 == 1 ? "il y a 1 an" : "il y a \(days / 365) ans"
        }
    }
}

/// One section of « Ce que l'IA retient »: « Les gens » holds one group per person, the others a single group.
public struct AiMemorySection: Equatable, Sendable, Identifiable {
    public var title: String
    public var groups: [AiMemoryGroup]
    public var id: String { title }
}

public struct AiMemoryGroup: Equatable, Sendable, Identifiable {
    public var id: String
    /// The person's name in « Les gens »; nil in the other sections.
    public var subtitle: String?
    public var items: [AiMemoryItem]
}

public enum AiMemoryLayout {
    /// The sections to show, empty ones left out. `names`: user id → display name (unknown: « ? »).
    public static func sections(_ memory: AiMemoryResponse, names: [String: String]) -> [AiMemorySection] {
        var out: [AiMemorySection] = []
        let people = memory.people.filter { !$0.items.isEmpty }
            .map { AiMemoryGroup(id: $0.userId, subtitle: names[$0.userId] ?? "?", items: $0.items) }
        if !people.isEmpty { out.append(AiMemorySection(title: AiMemoryText.people, groups: people)) }
        if !memory.topics.isEmpty {
            out.append(AiMemorySection(title: AiMemoryText.topics, groups: [AiMemoryGroup(id: "topics", subtitle: nil, items: memory.topics)]))
        }
        if !memory.dynamics.isEmpty {
            out.append(AiMemorySection(title: AiMemoryText.dynamics, groups: [AiMemoryGroup(id: "dynamics", subtitle: nil, items: memory.dynamics)]))
        }
        return out
    }
}

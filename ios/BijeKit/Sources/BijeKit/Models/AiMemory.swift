import Foundation

/// `GET /conversations/{id}/ai/memory`: what the AI remembers of a group, read-only.
public struct AiMemoryResponse: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var updatedAt: Date?
    /// nil outside a history backfill.
    public var backfill: AiMemoryBackfill?
    /// One entry per member with memories, in the order members joined.
    public var people: [AiMemoryPerson]
    public var topics: [AiMemoryItem]
    public var dynamics: [AiMemoryItem]

    public init(enabled: Bool, updatedAt: Date? = nil, backfill: AiMemoryBackfill? = nil, people: [AiMemoryPerson] = [],
                topics: [AiMemoryItem] = [], dynamics: [AiMemoryItem] = []) {
        self.enabled = enabled
        self.updatedAt = updatedAt
        self.backfill = backfill
        self.people = people
        self.topics = topics
        self.dynamics = dynamics
    }
}

public struct AiMemoryBackfill: Codable, Equatable, Sendable {
    public var done: Int
    public var total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

public struct AiMemoryPerson: Codable, Equatable, Sendable {
    public var userId: String
    public var items: [AiMemoryItem]

    public init(userId: String, items: [AiMemoryItem]) {
        self.userId = userId
        self.items = items
    }
}

public struct AiMemoryItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var text: String
    public var updatedAt: Date

    public init(id: String, text: String, updatedAt: Date) {
        self.id = id
        self.text = text
        self.updatedAt = updatedAt
    }
}

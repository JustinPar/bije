import BijeKit
import GRDB
import SwiftUI

/// « Ce que l'IA retient » (spec 2026-10-15-ai-memory-design.md): read-only, reloaded on `ai_memory.changed`.
struct AiMemoryView: View {
    let conversationId: String
    @Environment(LiveSession.self) private var live
    @Environment(\.dismiss) private var dismiss
    @State private var memory: AiMemoryResponse?
    @State private var names: [String: String] = [:]
    @State private var unavailable = false
    @State private var error: String?

    var body: some View {
        List {
            if let memory {
                if let backfill = memory.backfill {
                    Section {
                        Label(AiMemoryText.backfill(backfill), systemImage: "hourglass")
                            .accessibilityIdentifier("aiMemory.backfill")
                    }
                }
                let sections = AiMemoryLayout.sections(memory, names: names)
                if sections.isEmpty {
                    Text(memory.enabled ? AiMemoryText.empty : AiMemoryText.disabled)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("aiMemory.empty")
                }
                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.groups) { group in
                            if let subtitle = group.subtitle {
                                Text(verbatim: subtitle).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            ForEach(group.items) { item in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: item.text).textSelection(.enabled)
                                    Text(AiMemoryText.age(item.updatedAt, now: Date())).font(.caption).foregroundStyle(.secondary)
                                }
                                .accessibilityIdentifier("aiMemory.item.\(item.id)")
                            }
                        }
                    }
                }
                if memory.enabled {
                    Section {
                        Text(AiMemoryText.footer).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else if unavailable {
                Text(AiMemoryText.unavailable).foregroundStyle(.secondary)
            } else if let error {
                Text(verbatim: error).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(AiMemoryText.row)
        .inlineNavigationTitle()
        #if os(macOS)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        #endif
        .task(id: live.aiMemoryRevisions[conversationId, default: 0]) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            let loaded = try await live.aiMemory(conversationId: conversationId)
            let ids = loaded.people.map(\.userId)
            let users = (try? await live.store.reader.read { db in try UserRecord.fetchAll(db, keys: ids) }) ?? []
            names = Dictionary(users.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
            memory = loaded
            error = nil
        } catch FeatureUnavailable.aiMemory {
            unavailable = true
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }
}

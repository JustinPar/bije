# Mémoire de l'IA par groupe, plan 2 : iPhone, Mac, web, Android — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Dans les Infos d'un groupe, sur iPhone, Mac, web et Android, les admins allument ou coupent la « Mémoire de l'IA » (avec rattrapage de l'historique au choix, et confirmation avant d'oublier), et tous les membres ouvrent « Ce que l'IA retient », une liste en lecture seule rechargée à chaque `ai_memory.changed`.

**Architecture:** Chaque client lit `ConversationDto.ai_memory_enabled` par les chemins existants (snapshot, `conversation.updated`) et le garde en base locale (iOS GRDB, Android SQLite ; le web garde tout en mémoire). La liste n'est pas stockée : elle est lue à l'ouverture par `GET /conversations/{id}/ai/memory`. L'événement `ai_memory.changed` ne touche pas la base : le moteur de sync le signale à la session, qui tient un compteur par groupe (`aiMemoryRevisions`) ; l'écran ouvert recharge quand son compteur bouge. Textes, regroupement par personne, dates relatives et nombres sont calculés dans le noyau de chaque client (BijeKit, `web/src/lib/logic`, `kit`), testés, puis affichés par l'app.

**Tech Stack:** Swift (SwiftUI, GRDB, XCTest, XcodeGen), Svelte 5 + TypeScript (Vitest, Playwright), Kotlin (Compose, SQLiteOpenHelper, kotlinx.serialization, Robolectric).

**Spec:** `docs/superpowers/specs/2026-10-15-ai-memory-design.md`. **API consommée :** plan 1, `docs/superpowers/plans/archive/2026-10-15-ai-memory-1-server.md` (tâches 6 et 13), et `contract/fixtures/ai_memory.json`.

## Global Constraints

- **Avant de commencer** : le plan 1 est fait sur la branche (ou fusionné dans `develop`) ; dans le worktree `../bije-memory`, `git fetch origin && git merge origin/develop`. PR vers `develop`, jamais de fusion sans demande explicite de Justin.
- **Numéros de schéma local** : iOS GRDB `v15-ai-memory` après `v14-marked-unread`, Android `Db.VERSION = 11`. Ils supposent la PR #154 (GRDB `v14-marked-unread`, Android version 10) fusionnée. Tâches 1 et 6, étape 1 : vérifier les derniers numéros sur `origin/develop` et renuméroter si besoin (si #154 n'est pas fusionnée : `v14-ai-memory` après `v13-drop-folders`, et version 10).
- API (plan 1) : `ConversationDto.ai_memory_enabled: bool` ; `PATCH /conversations/{id}` `{"ai_memory_enabled": bool, "ai_memory_backfill": true}` (`ai_memory_backfill` envoyé seulement en allumant avec rattrapage) ; `GET /conversations/{id}/ai/memory` → `{"enabled","updated_at","backfill":{"done","total"}|null,"people":[{"user_id","items":[{"id","text","updated_at"}]}],"topics":[…],"dynamics":[…]}` ; événement `ai_memory.changed` `{"conversation_id"}`.
- **Serveur trop ancien** : champ `ai_memory_enabled` absent → section entière cachée (pas d'interrupteur, pas de ligne) ; `GET` en 404 → « Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour. » (message existant des réglages).
- Qui voit quoi : les admins voient l'interrupteur (allumé ou non) et l'aide ; tous les membres voient la ligne « Ce que l'IA retient » quand la mémoire est allumée ; un non-admin ne voit rien quand elle est coupée. Groupes seulement.
- Textes exacts (français ; `\u{202F}`, espace fine insécable, comme séparateur des milliers) :
  - interrupteur « Mémoire de l'IA » ; aide « L'IA lit le groupe et retient ce qui compte. Tout le monde peut voir ce qu'elle retient et lui demander d'oublier. »
  - en allumant : « Lui faire lire l'historique ? (jusqu'aux 2 000 derniers messages) » — « Lire l'historique » / « Partir de maintenant » / « Annuler » ;
  - en coupant : « L'IA oubliera tout ce qu'elle a appris sur ce groupe. » — « Désactiver et oublier » / « Annuler » ;
  - ligne et titre de l'écran « Ce que l'IA retient » ; sections « Les gens » (un sous-titre par personne), « Sujets en cours », « Ambiance du groupe », sections vides cachées ;
  - pendant le rattrapage « L'IA lit l'historique… 1 200 / 2 000 » ; en bas « Pour lui faire oublier quelque chose, écris « @ia oublie… » » ;
  - liste vide (tranché ici, le spec ne le dit pas) : « L'IA n'a encore rien retenu. »
- Date relative de chaque ligne (tranché ici, la même règle sur les quatre clients, en jours entiers écoulés) : 0 → « aujourd'hui », 1 → « hier », 2 à 6 → « il y a N jours », 7 à 29 → « il y a 1 semaine » / « il y a N semaines » (N = jours / 7), 30 à 364 → « il y a N mois » (jours / 30), 365 et plus → « il y a 1 an » / « il y a N ans » ; une date dans le futur compte 0.
- Personne inconnue de la base locale : sous-titre « ? ».
- Aucun bouton pour modifier ou supprimer une ligne.
- Vérifications :
  - BijeKit : `cd ios/BijeKit && swift test` ;
  - app : `cd ios && xcodegen generate && xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGNING_ALLOWED=NO build` puis la même avec `-scheme BijeMac -destination 'platform=macOS'` ; **tests UI Mac : ne pas les lancer sans l'accord de Justin** (ils prennent la souris et le clavier) ;
  - web : `cd web && npm test && npm run check`, puis `cd server && cargo build && cd ../web && npm run build && npm run e2e` ;
  - Android : **pas de Java sur ce Mac** ; les tests tournent dans la CI GitHub (`.github/workflows/android.yml`) : `cd android && ./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest :app:lintDebug`. Pousser la branche et lire le résultat avec `gh run watch` (ou `gh pr checks`).
- Chaque PR qui ajoute une fonctionnalité met à jour `docs/fonctionnalites.md` (tâche 8), avec l'espace insécable U+00A0 avant `:` `;` `?` `!`.
- Code, identifiants, commentaires, commits en anglais ; textes affichés en français. Chaque commit :
  ```bash
  git commit -m "<message>" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
  ```

## Review Focus

- **Serveur pas encore à jour** (clé absente, `GET` en 404) : la section est cachée, l'écran ouvert affiche le message « serveur trop ancien », jamais de plantage ni de section vide (tests tâches 1, 2, 4, 6).
- **L'interrupteur refusé** (l'admin a perdu son rôle entre-temps : 403 `not_admin`, ou réseau coupé) : l'interrupteur revient à l'état du serveur et l'erreur s'affiche, il ne reste pas allumé à tort (tests tâches 2 et 4 sur l'erreur propagée ; état revenu par construction : iOS `requestedMemory` remis à nil, web case recochée selon le serveur, Android `Switch` lié à la base).
- **Plusieurs `ai_memory.changed` dans un même lot, ou pour un groupe dont l'écran est fermé** : le compteur avance pour chaque groupe concerné, l'écran fermé ne charge rien, l'écran ouvert recharge (tests tâches 1, 4, 6).
- **Une personne de la mémoire inconnue en local** (compte supprimé, cache incomplet) : sous-titre « ? », pas de plantage (tests de présentation tâches 2, 4, 6).
- **Nombres et dates aux bords** : 1 200 / 2 000 avec l'espace fine, 999 sans séparateur, une date à venir (horloge du téléphone en retard) → « aujourd'hui » (tests de présentation tâches 2, 4, 6).

---

### Task 1: BijeKit : modèle, base locale, événement, rechargement

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift:50-111` (`ConversationDTO.aiMemoryEnabled`)
- Create: `ios/BijeKit/Sources/BijeKit/Models/AiMemory.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Records.swift:30-72` (`ConversationRecord.aiMemoryEnabled`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Schema.swift` (migration `v15-ai-memory`)
- Modify: `ios/BijeKit/Sources/BijeKit/Models/Events.swift` (`.aiMemoryChanged`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Store+Events.swift:62-67`
- Modify: `ios/BijeKit/Sources/BijeKit/Sync/SyncEngine.swift` (`setOnAiMemoryChanged`)
- Modify: `ios/BijeKit/Sources/BijeKit/Session/LiveSession.swift` (`aiMemoryRevisions`)
- Modify: `ios/BijeKit/Sources/BijeKit/Network/APIClient.swift`, `HTTPAPIClient.swift`, `ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift` (`aiMemory`)
- Create: `ios/BijeKit/Tests/BijeKitTests/AiMemoryTests.swift`
- Modify: `ios/BijeKit/Tests/BijeKitTests/SchemaMigrationTests.swift`, `ContractFixturesTests.swift`

**Interfaces:**
- Consumes: JSON du plan 1 (`ai_memory_enabled`, `ai_memory.json`, `ai_memory.changed`).
- Produces: `ConversationDTO.aiMemoryEnabled: Bool?` (init : paramètre `aiMemoryEnabled: Bool? = nil` en dernier) ; `ConversationRecord.aiMemoryEnabled: Bool?` ; `AiMemoryResponse { enabled: Bool, updatedAt: Date?, backfill: AiMemoryBackfill?, people: [AiMemoryPerson], topics: [AiMemoryItem], dynamics: [AiMemoryItem] }`, `AiMemoryBackfill { done: Int, total: Int }`, `AiMemoryPerson { userId: String, items: [AiMemoryItem] }`, `AiMemoryItem: Identifiable { id: String, text: String, updatedAt: Date }` ; `EventPayload.aiMemoryChanged(String)` ; `SyncEngine.setOnAiMemoryChanged((@Sendable ([String]) -> Void)?)` ; `LiveSession.aiMemoryRevisions: [String: Int]` (observable), `LiveSession.aiMemoryChanged(_ ids: [String])` (interne) ; `APIClient.aiMemory(conversationId: String) async throws -> AiMemoryResponse`.

- [ ] **Step 1: Vérifier le numéro de migration**

Run: `git fetch origin && git show origin/develop:ios/BijeKit/Sources/BijeKit/Store/Schema.swift | grep registerMigration | tail -2`
Expected: la dernière est `v14-marked-unread`. Sinon, prendre le numéro suivant la dernière, et remplacer `v15-ai-memory` et `upTo: "v14-marked-unread"` dans cette tâche.

- [ ] **Step 2: Écrire les tests qui échouent**

`ios/BijeKit/Tests/BijeKitTests/AiMemoryTests.swift` :

```swift
import XCTest
@testable import BijeKit

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [[String]] = []
    var values: [[String]] { lock.withLock { _values } }
    func append(_ ids: [String]) { lock.withLock { _values.append(ids) } }
}

/// The AI memory of a group (docs/superpowers/specs/2026-10-15-ai-memory-design.md).
@MainActor
final class AiMemoryTests: XCTestCase {
    func testConversationDecodesTheSwitchOrNothing() throws {
        let old = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertNil(try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(old.utf8)).aiMemoryEnabled, "an older server")
        let new = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z","ai_memory_enabled":true}"#
        let dto = try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(new.utf8))
        XCTAssertEqual(dto.aiMemoryEnabled, true)
        XCTAssertEqual(ConversationRecord(dto).aiMemoryEnabled, true)
    }

    func testTheSwitchIsStored() throws {
        let store = try Store.inMemory()
        var group = Make.conversation("g")
        group.aiMemoryEnabled = true
        var snapshot = Make.snapshot()
        snapshot.conversations = [group]
        try store.applySnapshot(snapshot, cursor: 5)
        let stored = try store.reader.read { db in try ConversationRecord.fetchOne(db, key: "g") }
        XCTAssertEqual(stored?.aiMemoryEnabled, true)
    }

    func testTheEventIsDecodedAndStoresNothing() throws {
        let json = #"{"events":[{"id":12,"conversation_id":"g","type":"ai_memory.changed","payload":{"conversation_id":"g"},"created_at":"2026-10-15T10:00:00Z"}],"snapshot":null,"cursor":12,"has_more":false}"#
        let response = try BijeJSON.decoder().decode(SyncResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.events.first?.payload, .aiMemoryChanged("g"))
        XCTAssertEqual(response.events.first?.type, "ai_memory.changed")
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        XCTAssertEqual(try store.apply(events: response.events, cursor: 12, me: Make.me), .applied)
        XCTAssertEqual(try store.cursor(), 12)
    }

    func testTheSyncEngineReportsTheGroupsWhoseMemoryChanged() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .aiMemoryChanged("g"), conversation: "g"),
                                                          Make.event(7, .aiMemoryChanged("h"), conversation: "h")],
                                                 cursor: 7, hasMore: false))]
        let engine = SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store))
        let seen = Seen()
        await engine.setOnAiMemoryChanged { ids in seen.append(ids) }
        try await engine.sync()
        XCTAssertEqual(seen.values, [["g", "h"]], "an unknown group is reported too: the event stores nothing")
    }

    func testTheSessionCountsTheChangesPerGroup() {
        let live = makeLive(store: try! Store.inMemory(), api: FakeAPIClient())
        XCTAssertEqual(live.aiMemoryRevisions, [:])
        live.aiMemoryChanged(["g", "g", "h"])
        XCTAssertEqual(live.aiMemoryRevisions, ["g": 2, "h": 1])
        live.stop()
    }

    // MARK: Helpers

    func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }
}
```

(Si `Make.snapshot()` ou `Snapshot.conversations` est en `let`, construire le `Snapshot` à la main comme dans `Factories.swift`.)

Dans `SchemaMigrationTests.swift` :

```swift
    /// Groups whose memory is already on: the updated app must resync from scratch to show it.
    func testAiMemoryMigrationAddsTheColumnAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v14-marked-unread")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "conversations").map(\.name).contains("aiMemoryEnabled"))
        }
    }
```

Dans `ContractFixturesTests.swift`, ajouter :

```swift
    /// The AI memory (2026-10-15).
    func testAiMemoryAnswers() throws {
        let memory = try Fixture.decode(AiMemoryResponse.self, "ai_memory")
        XCTAssertTrue(memory.enabled)
        XCTAssertNotNil(memory.updatedAt)
        XCTAssertEqual(memory.backfill, AiMemoryBackfill(done: 1200, total: 2000))
        XCTAssertEqual(memory.people.first?.userId, tom)
        XCTAssertEqual(memory.people.first?.items.first?.text, "Tom est végétarien et n'aime pas la coriandre.")
        XCTAssertEqual(memory.topics.count, 1)
        XCTAssertEqual(memory.dynamics.first?.id, "e0000000-0000-4000-8000-000000000003")
        XCTAssertEqual(try Fixture.decode(ConversationDTO.self, "conversation").aiMemoryEnabled, false)
        let events = try Fixture.decode(SyncResponse.self, "sync_events").events
        XCTAssertEqual(events[11].payload, .aiMemoryChanged(famille))
    }
```

Run: `cd ios/BijeKit && swift test --filter "AiMemoryTests|SchemaMigrationTests|ContractFixturesTests"`
Expected: FAIL (compilation).

- [ ] **Step 3: Modèle**

`DTOs.swift`, `ConversationDTO`, après `visibility` :

```swift
    /// The group's AI memory is on; nil from servers older than the feature (the memory section stays hidden).
    public var aiMemoryEnabled: Bool?
```

`init` : paramètre `aiMemoryEnabled: Bool? = nil` en dernier, `self.aiMemoryEnabled = aiMemoryEnabled` ; `init(from:)` : `aiMemoryEnabled = try c.decodeIfPresent(Bool.self, forKey: .aiMemoryEnabled)`.

`ios/BijeKit/Sources/BijeKit/Models/AiMemory.swift` :

```swift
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
```

`Records.swift`, `ConversationRecord` : `public var aiMemoryEnabled: Bool?` (commentaire : « The AI memory switch, nil from an older server. ») et dans `init(_ dto:)` : `aiMemoryEnabled = dto.aiMemoryEnabled`.

`Schema.swift`, après `v14-marked-unread` :

```swift
        migrator.registerMigration("v15-ai-memory") { db in
            try db.alter(table: "conversations") { t in
                t.add(column: "aiMemoryEnabled", .boolean)   // NULL = a server older than the AI memory
            }
            // Same reason as v5: groups whose memory is already on must show it.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
```

- [ ] **Step 4: Événement, sync, session, API**

`Events.swift` : dans `init(from:)`, avant `default:` :

```swift
        case "ai_memory.changed":
            payload = .aiMemoryChanged(try c.decode(AiMemoryPayload.self, forKey: .payload).conversationId)
```

dans `EventPayload` : `case aiMemoryChanged(String)` (commentaire : « The group's AI memory changed: an open memory screen reloads; nothing is stored. ») et dans `typeName` : `case .aiMemoryChanged: "ai_memory.changed"` ; à côté de `MessagePayload` : `struct AiMemoryPayload: Decodable { var conversationId: String }`.

`Store+Events.swift`, dans le premier `switch`, après `case .settingsChanged:` :

```swift
        case .aiMemoryChanged:
            return                               // nothing stored: the SyncEngine tells the session
```

`SyncEngine.swift` : propriété et setter à côté de `onIncoming` :

```swift
    /// Groups whose AI memory changed, from incremental events (never from a snapshot).
    private var onAiMemoryChanged: (@Sendable ([String]) -> Void)?

    public func setOnAiMemoryChanged(_ hook: (@Sendable ([String]) -> Void)?) { onAiMemoryChanged = hook }
```

et dans `pullAll`, remplacer la branche finale `} else if let onIncoming { … }` par :

```swift
            } else {
                if let onIncoming {
                    let incoming = response.events.compactMap { event -> MessageDTO? in
                        guard case .messageNew(let message) = event.payload, message.authorId != me else { return nil }
                        return message
                    }
                    if !incoming.isEmpty { onIncoming(incoming) }
                }
                let memory = response.events.compactMap { event -> String? in
                    guard case .aiMemoryChanged(let id) = event.payload else { return nil }
                    return id
                }
                if !memory.isEmpty { onAiMemoryChanged?(memory) }
            }
```

`LiveSession.swift` : après `completedSyncs` :

```swift
    /// Bumped per group on every `ai_memory.changed`: the memory screen reloads when its count moves.
    public private(set) var aiMemoryRevisions: [String: Int] = [:]
```

une méthode :

```swift
    func aiMemoryChanged(_ ids: [String]) {
        for id in ids { aiMemoryRevisions[id, default: 0] += 1 }
    }
```

et dans `start()`, dans la `Task` qui pose `setOnIncoming`, avant `await self?.syncNow()` :

```swift
            await syncEngine.setOnAiMemoryChanged { ids in
                Task { @MainActor in self?.aiMemoryChanged(ids) }
            }
```

`APIClient.swift`, après `leaderboard` :

```swift
    /// What the AI remembers of a group (members); 404 from a server older than the feature.
    func aiMemory(conversationId: String) async throws -> AiMemoryResponse
```

`HTTPAPIClient.swift`, après `leaderboard` :

```swift
    public func aiMemory(conversationId: String) async throws -> AiMemoryResponse {
        try await send("GET", "/conversations/\(conversationId)/ai/memory")
    }
```

`FakeAPIClient.swift` : `var aiMemoryResult: Result<AiMemoryResponse, Error> = .failure(FakeAPIClient.unscripted)` et

```swift
    func aiMemory(conversationId: String) async throws -> AiMemoryResponse {
        record("aiMemory:\(conversationId)")
        return try aiMemoryResult.get()
    }
```

- [ ] **Step 5: Vérifier**

Run: `cd ios/BijeKit && swift test`
Expected: PASS (tous les tests).

- [ ] **Step 6: Commit**

```bash
git add ios/BijeKit
git commit -m "feat(ios): BijeKit carries the AI memory switch and reloads on ai_memory.changed" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 2: BijeKit : interrupteur, lecture, textes et mise en page

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/Requests.swift:127-175` (`UpdateConversationRequest`)
- Modify: `ios/BijeKit/Sources/BijeKit/Session/Validation.swift:29-53` (`FeatureUnavailable.aiMemory`)
- Modify: `ios/BijeKit/Sources/BijeKit/Session/LiveSession+Actions.swift` (`setAiMemory`, `aiMemory`)
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/AiMemoryText.swift`
- Modify: `ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift` (`updateConversationError`)
- Test: `ios/BijeKit/Tests/BijeKitTests/AiMemoryTests.swift`

**Interfaces:**
- Consumes: tâche 1.
- Produces: `UpdateConversationRequest.aiMemoryEnabled: Bool?`, `.aiMemoryBackfill: Bool?` (init : paramètres `aiMemoryEnabled: Bool? = nil, aiMemoryBackfill: Bool? = nil` en dernier) ; `FeatureUnavailable.aiMemory` ; `LiveSession.setAiMemory(conversationId: String, enabled: Bool, backfill: Bool) async throws` ; `LiveSession.aiMemory(conversationId: String) async throws -> AiMemoryResponse` ; `AiMemoryText` (constantes `title`, `help`, `backfillQuestion`, `readHistory`, `startNow`, `disableMessage`, `disableConfirm`, `cancel`, `row`, `people`, `topics`, `dynamics`, `footer`, `empty`, `unavailable` ; fonctions `backfill(_:)`, `grouped(_:)`, `age(_:now:)`) ; `AiMemorySection { title, groups }`, `AiMemoryGroup { id, subtitle: String?, items }` ; `AiMemoryLayout.sections(_ memory: AiMemoryResponse, names: [String: String]) -> [AiMemorySection]`.

- [ ] **Step 1: Écrire les tests qui échouent**

Dans `AiMemoryTests.swift`, avant `// MARK: Helpers` :

```swift
    func testTheSwitchSendsTheBackfillOnlyWhenSwitchingOn() async throws {
        func json(_ value: UpdateConversationRequest) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(value), as: UTF8.self)
        }
        XCTAssertEqual(try json(UpdateConversationRequest(aiMemoryEnabled: true, aiMemoryBackfill: true)),
                       #"{"ai_memory_backfill":true,"ai_memory_enabled":true}"#)
        XCTAssertEqual(try json(UpdateConversationRequest(aiMemoryEnabled: false)), #"{"ai_memory_enabled":false}"#)

        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.conversationHandler = { id, request in
            var conversation = Make.conversation(id)
            conversation.aiMemoryEnabled = request.aiMemoryEnabled
            return conversation
        }
        let live = makeLive(store: store, api: api)
        try await live.setAiMemory(conversationId: "g", enabled: true, backfill: true)
        try await live.setAiMemory(conversationId: "g", enabled: true, backfill: false)
        try await live.setAiMemory(conversationId: "g", enabled: false, backfill: true)
        XCTAssertEqual(api.conversationRequests.map(\.1), [
            UpdateConversationRequest(aiMemoryEnabled: true, aiMemoryBackfill: true),
            UpdateConversationRequest(aiMemoryEnabled: true),
            UpdateConversationRequest(aiMemoryEnabled: false),
        ])
        live.stop()
    }

    func testAnOlderServerIsReported() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.aiMemoryResult = .failure(APIError.http(status: 404, code: "not_found", message: "no route"))
        let live = makeLive(store: store, api: api)
        do {
            try await live.setAiMemory(conversationId: "g", enabled: true, backfill: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .aiMemory)
            XCTAssertEqual(UserFacingError.message(for: error), AiMemoryText.unavailable)
        }
        do {
            _ = try await live.aiMemory(conversationId: "g")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .aiMemory)
        }
        live.stop()
    }

    /// A refusal (no longer admin) stays what it is: the screen shows it and the switch goes back.
    func testARefusedSwitchIsReportedAsIs() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.updateConversationError = APIError.http(status: 403, code: "not_admin", message: "only admins can do this")
        let live = makeLive(store: store, api: api)
        do {
            try await live.setAiMemory(conversationId: "g", enabled: true, backfill: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? APIError)?.code, "not_admin")
        }
        live.stop()
    }

    func testNumbersAndDates() {
        XCTAssertEqual(AiMemoryText.grouped(999), "999")
        XCTAssertEqual(AiMemoryText.grouped(1200), "1\u{202F}200")
        XCTAssertEqual(AiMemoryText.grouped(2_000_000), "2\u{202F}000\u{202F}000")
        XCTAssertEqual(AiMemoryText.backfill(AiMemoryBackfill(done: 1200, total: 2000)), "L'IA lit l'historique… 1\u{202F}200 / 2\u{202F}000")
        let now = Date(timeIntervalSince1970: 1_792_000_000)
        func ago(_ days: Double) -> String { AiMemoryText.age(now.addingTimeInterval(-days * 86_400), now: now) }
        XCTAssertEqual(ago(0.5), "aujourd'hui")
        XCTAssertEqual(ago(-2), "aujourd'hui", "a date ahead of the phone's clock")
        XCTAssertEqual(ago(1.2), "hier")
        XCTAssertEqual(ago(3), "il y a 3 jours")
        XCTAssertEqual(ago(8), "il y a 1 semaine")
        XCTAssertEqual(ago(15), "il y a 2 semaines")
        XCTAssertEqual(ago(65), "il y a 2 mois")
        XCTAssertEqual(ago(400), "il y a 1 an")
        XCTAssertEqual(ago(800), "il y a 2 ans")
    }

    func testSectionsGroupPeopleAndHideEmptyOnes() {
        let t = Date(timeIntervalSince1970: 1_792_000_000)
        let item = { (id: String) in AiMemoryItem(id: id, text: "Ligne \(id)", updatedAt: t) }
        let memory = AiMemoryResponse(enabled: true, people: [AiMemoryPerson(userId: "tom", items: [item("1"), item("2")]),
                                                              AiMemoryPerson(userId: "gone", items: [item("3")])],
                                      topics: [], dynamics: [item("4")])
        let sections = AiMemoryLayout.sections(memory, names: ["tom": "Tom"])
        XCTAssertEqual(sections.map(\.title), ["Les gens", "Ambiance du groupe"], "no empty « Sujets en cours »")
        XCTAssertEqual(sections[0].groups.map(\.subtitle), ["Tom", "?"])
        XCTAssertEqual(sections[0].groups[0].items.map(\.id), ["1", "2"])
        XCTAssertEqual(sections[1].groups.map(\.subtitle), [nil])
        XCTAssertEqual(AiMemoryLayout.sections(AiMemoryResponse(enabled: true), names: [:]), [])
    }
```

Dans `ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift`, avec les autres scripts :

```swift
    /// Thrown by `updateConversation` when set (a refusal such as 403 `not_admin`).
    var updateConversationError: Error?
```

et dans `updateConversation(id:_:)`, juste après l'enregistrement de la requête (`conversationRequests.append`) : `if let updateConversationError { throw updateConversationError }`.

Run: `cd ios/BijeKit && swift test --filter AiMemoryTests`
Expected: FAIL (compilation).

- [ ] **Step 2: Requête, erreur, actions**

`Requests.swift`, `UpdateConversationRequest` :

```swift
    /// The group's AI memory (admins); nil leaves it unchanged.
    public var aiMemoryEnabled: Bool?
    /// With `aiMemoryEnabled: true`: read the last 2,000 messages first. Sent only then.
    public var aiMemoryBackfill: Bool?
```

`init` : paramètres `aiMemoryEnabled: Bool? = nil, aiMemoryBackfill: Bool? = nil` en dernier, assignés ; `CodingKeys` : ajouter `aiMemoryEnabled, aiMemoryBackfill` ; `encode(to:)` :

```swift
        try c.encodeIfPresent(aiMemoryEnabled, forKey: .aiMemoryEnabled)
        try c.encodeIfPresent(aiMemoryBackfill, forKey: .aiMemoryBackfill)
```

Mettre à jour le commentaire de la struct (« … and the AI memory »).

`Validation.swift` : `case aiMemory` dans `FeatureUnavailable` (commentaire : « The AI memory (2026-10-15). »), et l'ajouter à la branche `case .messageStyle, …, .settings, .aiMemory:`.

`LiveSession+Actions.swift`, après `setNewMemberRole` :

```swift
    // MARK: AI memory

    /// Switches the group's AI memory (admins). On: `backfill` makes it read the last 2,000 messages first. Off: it
    /// forgets everything. A server that ignores the field answers without it.
    public func setAiMemory(conversationId: String, enabled: Bool, backfill: Bool) async throws {
        let request = UpdateConversationRequest(aiMemoryEnabled: enabled, aiMemoryBackfill: enabled && backfill ? true : nil)
        let updated = try await api.updateConversation(id: conversationId, request)
        await syncNow()
        if updated.aiMemoryEnabled != enabled { throw FeatureUnavailable.aiMemory }
    }

    /// What the AI remembers of a group; a server without the route (404) is too old.
    public func aiMemory(conversationId: String) async throws -> AiMemoryResponse {
        do {
            return try await api.aiMemory(conversationId: conversationId)
        } catch let error as APIError where error.status == 404 {
            throw FeatureUnavailable.aiMemory
        }
    }
```

- [ ] **Step 3: Textes et mise en page**

`ios/BijeKit/Sources/BijeKit/Presentation/AiMemoryText.swift` :

```swift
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
```

- [ ] **Step 4: Vérifier**

Run: `cd ios/BijeKit && swift test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/BijeKit
git commit -m "feat(ios): BijeKit switches the AI memory and lays out what it remembers" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 3: iPhone et Mac : interrupteur dans Infos, écran « Ce que l'IA retient »

**Files:**
- Modify: `ios/Bije/Screens/ConversationDetailsView.swift` (état, section après `visibilitySection`, dialogues, feuille Mac)
- Create: `ios/Bije/Screens/AiMemoryView.swift`

**Interfaces:**
- Consumes: `details.conversation.aiMemoryEnabled`, `details.canEditGroup` ; `live.setAiMemory(…)`, `live.aiMemory(…)`, `live.aiMemoryRevisions` ; `AiMemoryText`, `AiMemoryLayout` (tâches 1 et 2).

- [ ] **Step 1: L'écran de lecture**

`ios/Bije/Screens/AiMemoryView.swift` :

```swift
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
                    Text(AiMemoryText.empty).foregroundStyle(.secondary).accessibilityIdentifier("aiMemory.empty")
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
                Section {
                    Text(AiMemoryText.footer).font(.footnote).foregroundStyle(.secondary)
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
```

Avant d'écrire, vérifier dans `ConversationDetailsView.swift` (`show(_ board:)`) la forme exacte de la lecture des `UserRecord` et la reprendre ; vérifier que `inlineNavigationTitle()` existe (`ios/Bije/Platform/`).

- [ ] **Step 2: La section dans Infos**

Dans `ConversationDetailsView.swift` :

- état, à côté de `requestedPublic` :

```swift
    /// The memory switch an admin just asked for, shown until the server's answer is synced.
    @State private var requestedMemory: Bool?
    @State private var askingBackfill = false
    @State private var confirmingMemoryOff = false
    #if os(macOS)
    @State private var showingMemory = false
    #endif
```

- juste après `visibilitySection(details)` (dans `if details.isGroup {`) : `aiMemorySection(details)` ;
- à côté de `visibilitySection` :

```swift
    /// The AI memory (spec 2026-10-15): admins switch it, every member opens what it remembers. Hidden with an older
    /// server, and for a member while it is off.
    @ViewBuilder private func aiMemorySection(_ details: ConversationDetails) -> some View {
        if let enabled = details.conversation.aiMemoryEnabled, details.canEditGroup || enabled {
            let isOn = requestedMemory ?? enabled
            Section {
                if details.canEditGroup {
                    Toggle(isOn: Binding(get: { isOn }, set: { on in
                        if on { askingBackfill = true } else { confirmingMemoryOff = true }
                    })) {
                        Label(AiMemoryText.title, systemImage: "brain")
                    }
                    .toggleStyle(.switch)
                    .disabled(requestedMemory != nil)
                    .accessibilityIdentifier("details.aiMemory")
                }
                if isOn { memoryLink }
            } header: {
                Text(AiMemoryText.title)
            } footer: {
                if details.canEditGroup {
                    Text(AiMemoryText.help).foregroundStyle(Theme.Palette.secondaryText)
                }
            }
        }
    }

    /// Pushed on the iPhone; a sheet on the Mac (its side panel has no navigation stack of its own).
    @ViewBuilder private var memoryLink: some View {
        #if os(macOS)
        Button { showingMemory = true } label: {
            HStack {
                Label(AiMemoryText.row, systemImage: "list.bullet.rectangle")
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("details.aiMemory.open")
        #else
        NavigationLink { AiMemoryView(conversationId: conversationId) } label: {
            Label(AiMemoryText.row, systemImage: "list.bullet.rectangle")
        }
        .accessibilityIdentifier("details.aiMemory.open")
        #endif
    }

    private func setAiMemory(_ on: Bool, backfill: Bool) {
        requestedMemory = on
        run(reportingTo: $error) {
            defer { requestedMemory = nil }
            try await live.setAiMemory(conversationId: conversationId, enabled: on, backfill: backfill)
        }
    }
```

- à côté des autres `.confirmationDialog` :

```swift
        .confirmationDialog(AiMemoryText.backfillQuestion, isPresented: $askingBackfill, titleVisibility: .visible) {
            Button(AiMemoryText.readHistory) { setAiMemory(true, backfill: true) }
            Button(AiMemoryText.startNow) { setAiMemory(true, backfill: false) }
            Button(AiMemoryText.cancel, role: .cancel) {}
        }
        .confirmationDialog(AiMemoryText.disableMessage, isPresented: $confirmingMemoryOff, titleVisibility: .visible) {
            Button(AiMemoryText.disableConfirm, role: .destructive) { setAiMemory(false, backfill: false) }
            Button(AiMemoryText.cancel, role: .cancel) {}
        }
        #if os(macOS)
        .sheet(isPresented: $showingMemory) {
            NavigationStack { AiMemoryView(conversationId: conversationId) }
                .macSheet(height: 560)
        }
        #endif
```

(Si `run(reportingTo:)` a une autre forme, reprendre exactement celle de `setVisibility(isPublic:)`.)

- [ ] **Step 3: Construire les deux plateformes**

Run:
```bash
cd ios && xcodegen generate
xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGNING_ALLOWED=NO build -quiet
xcodebuild -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build -quiet
```
Expected: `BUILD SUCCEEDED` deux fois.

- [ ] **Step 4: Essai à la main (simulateur iPhone)**

Serveur local du plan 1 (`cd server && cargo run`, `AI_PROVIDER=none` suffit). Dans l'app : un groupe dont on est admin → Infos → « Mémoire de l'IA » → « Lire l'historique » : la ligne « … a activé la mémoire de l'IA » apparaît ; « Ce que l'IA retient » montre « L'IA lit l'historique… 0 / N » et « L'IA n'a encore rien retenu. » ; insérer une ligne en SQL (`INSERT INTO ai_memories …` puis un `ai_memory.changed` : couper puis rallumer suffit à vérifier le rechargement) ; couper → confirmation → « … a désactivé la mémoire de l'IA (elle a tout oublié) ». Un membre non admin ne voit que la ligne, et rien quand c'est coupé. Pas de tests UI Mac sans l'accord de Justin.

- [ ] **Step 5: Commit**

```bash
git add ios/Bije
git commit -m "feat(ios): AI memory switch and « Ce que l'IA retient » on iPhone and Mac" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---
### Task 4: Web : types, API, session, logique

**Files:**
- Modify: `web/src/lib/api/types.ts:20-38` (`Conversation.ai_memory_enabled`), fin du fichier (`AiMemory`, `AiMemoryItem`)
- Modify: `web/src/lib/api/client.ts` (`updateConversation`, `aiMemory`)
- Modify: `web/src/lib/sync/syncer.ts` (le rappel reçoit aussi l'événement)
- Modify: `web/src/lib/session.svelte.ts` (`aiMemoryRevision`, `aiMemoryChanged`, `setAiMemory`, `aiMemory`)
- Create: `web/src/lib/logic/aiMemory.ts`, `web/src/lib/logic/aiMemory.test.ts`
- Modify: `web/src/lib/api/fixtures.test.ts`, `web/src/lib/session.svelte.test.ts`

**Interfaces:**
- Consumes: JSON du plan 1.
- Produces: `Conversation.ai_memory_enabled?: boolean` ; `AiMemory`, `AiMemoryItem` ; `api.aiMemory(id: Uuid): Promise<AiMemory>` ; `api.updateConversation(id, { …, ai_memory_enabled?: boolean, ai_memory_backfill?: boolean })` ; `Syncer` : `onEventType(type: string, event: SyncEvent)` ; `session.aiMemoryRevision: Record<Uuid, number>` ; `session.aiMemoryChanged(id: Uuid): void` ; `session.setAiMemory(id: Uuid, enabled: boolean, backfill: boolean): Promise<void>` ; `session.aiMemory(id: Uuid): Promise<AiMemory | null>` (null : serveur trop ancien) ; `logic/aiMemory.ts` : `AI_MEMORY` (textes), `grouped(n)`, `backfillLabel(b)`, `memoryAge(date, now)`, `memorySections(memory, names)`, type `MemorySection`.

- [ ] **Step 1: Écrire les tests qui échouent**

`web/src/lib/logic/aiMemory.test.ts` :

```ts
import { describe, expect, it } from 'vitest'
import type { AiMemory } from '../api/types'
import { AI_MEMORY, backfillLabel, grouped, memoryAge, memorySections } from './aiMemory'

describe('AI memory', () => {
  it('groups thousands with a narrow no-break space', () => {
    expect(grouped(999)).toBe('999')
    expect(grouped(1200)).toBe('1 200')
    expect(grouped(2_000_000)).toBe('2 000 000')
    expect(backfillLabel({ done: 1200, total: 2000 })).toBe("L'IA lit l'historique… 1 200 / 2 000")
    expect(AI_MEMORY.backfillQuestion).toBe("Lui faire lire l'historique ? (jusqu'aux 2 000 derniers messages)")
  })

  it('tells how long ago in whole days', () => {
    const now = new Date('2026-10-15T12:00:00Z')
    const ago = (days: number) => memoryAge(new Date(now.getTime() - days * 86_400_000), now)
    expect(ago(0.5)).toBe("aujourd'hui")
    expect(ago(-2)).toBe("aujourd'hui")
    expect(ago(1.2)).toBe('hier')
    expect(ago(3)).toBe('il y a 3 jours')
    expect(ago(8)).toBe('il y a 1 semaine')
    expect(ago(15)).toBe('il y a 2 semaines')
    expect(ago(65)).toBe('il y a 2 mois')
    expect(ago(400)).toBe('il y a 1 an')
    expect(ago(800)).toBe('il y a 2 ans')
  })

  it('groups people, names them and hides empty sections', () => {
    const item = (id: string) => ({ id, text: `Ligne ${id}`, updated_at: '2026-10-15T09:30:00Z' })
    const memory: AiMemory = {
      enabled: true, updated_at: null, backfill: null,
      people: [{ user_id: 'tom', items: [item('1'), item('2')] }, { user_id: 'gone', items: [item('3')] }],
      topics: [], dynamics: [item('4')],
    }
    const sections = memorySections(memory, { tom: 'Tom' })
    expect(sections.map((s) => s.title)).toEqual(['Les gens', 'Ambiance du groupe'])
    expect(sections[0].groups.map((g) => g.subtitle)).toEqual(['Tom', '?'])
    expect(sections[1].groups.map((g) => g.subtitle)).toEqual([null])
    expect(memorySections({ ...memory, people: [], dynamics: [] }, {})).toEqual([])
  })
})
```

Dans `web/src/lib/api/fixtures.test.ts`, ajouter `AiMemory` aux imports de types, et :

```ts
  it('the AI memory example has what the panel reads', () => {
    const memory = read<AiMemory>('ai_memory')
    expect(memory.enabled).toBe(true)
    expect(memory.backfill).toEqual({ done: 1200, total: 2000 })
    expect(memory.people[0].items[0].text).toBe("Tom est végétarien et n'aime pas la coriandre.")
    expect(memory.topics).toHaveLength(1)
    expect(read<Conversation>('conversation').ai_memory_enabled).toBe(false)
    expect(read<SyncResponse>('sync_events').events.find((e) => e.type === 'ai_memory.changed')).toMatchObject({ payload: { conversation_id: 'c0000000-0000-4000-8000-00000000000a' } })
  })
```

Dans `web/src/lib/session.svelte.test.ts` (ajouter `ApiError` s'il n'est pas importé) :

```ts
describe('Session AI memory', () => {
  const group: Conversation = { id: 'g', kind: 'group', title: 'Famille', avatar_media_id: null, last_seq: 0, created_at: '2026-10-06T10:00:00Z' }

  it('counts ai_memory.changed per group', async () => {
    const changed: SyncResponse = {
      snapshot: null, has_more: false, cursor: 3,
      events: [
        { id: 2, conversation_id: 'g', type: 'ai_memory.changed', payload: { conversation_id: 'g' } },
        { id: 3, conversation_id: 'g', type: 'ai_memory.changed', payload: { conversation_id: 'g' } },
      ],
    }
    const api = fakeApi(async (since) => (since === 0 ? snapshot : changed))
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    await session.syncNow()
    expect(session.aiMemoryRevision).toEqual({ g: 2 })
  })

  it('sends the backfill only when switching on, and reports an older server', async () => {
    const api = fakeApi(async () => snapshot)
    const bodies: unknown[] = []
    api.updateConversation = async (id, body) => {
      bodies.push(body)
      return { ...group, id, ai_memory_enabled: body.ai_memory_enabled }
    }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.setAiMemory('g', true, true)
    await session.setAiMemory('g', true, false)
    await session.setAiMemory('g', false, true)
    expect(bodies).toEqual([{ ai_memory_enabled: true, ai_memory_backfill: true }, { ai_memory_enabled: true }, { ai_memory_enabled: false }])
    expect(session.data.conversations.g.ai_memory_enabled).toBe(false)

    api.updateConversation = async (id) => ({ ...group, id })
    await expect(session.setAiMemory('g', true, false)).rejects.toThrow('Le serveur ne gère pas encore ce réglage')
    api.aiMemory = async () => { throw new ApiError(404, 'not_found', 'no route') }
    expect(await session.aiMemory('g')).toBeNull()
    api.aiMemory = async () => { throw new ApiError(403, 'not_admin', 'no') }
    await expect(session.aiMemory('g')).rejects.toBeInstanceOf(ApiError)
  })
})
```

Run: `cd web && npm test`
Expected: FAIL (module `aiMemory` absent, méthodes inconnues).

- [ ] **Step 2: Types et API**

`types.ts`, dans `Conversation` :

```ts
  /** The group's AI memory is on. Absent from older servers: the memory section stays hidden. */
  ai_memory_enabled?: boolean
```

et à la fin :

```ts
/** `GET /conversations/{id}/ai/memory`: what the AI remembers of a group, read-only. */
export interface AiMemory {
  enabled: boolean
  updated_at: Timestamp | null
  /** null outside a history backfill. */
  backfill: { done: number; total: number } | null
  /** One entry per member with memories, in the order members joined. */
  people: { user_id: Uuid; items: AiMemoryItem[] }[]
  topics: AiMemoryItem[]
  dynamics: AiMemoryItem[]
}

export interface AiMemoryItem {
  id: Uuid
  text: string
  updated_at: Timestamp
}
```

`client.ts` : ajouter `AiMemory` à l'import des types ; le type du corps de `updateConversation` gagne `ai_memory_enabled?: boolean; ai_memory_backfill?: boolean` ; après `publicConversations` :

```ts
  /** What the AI remembers of a group (members); 404 from a server older than the feature. */
  aiMemory(id: Uuid) {
    return this.request<AiMemory>('GET', `/conversations/${id}/ai/memory`)
  }
```

`syncer.ts` : importer `SyncEvent` ; le dernier paramètre du constructeur devient

```ts
    /** Every applied event, by type (e.g. to refetch the quick reactions after `quick_reactions.changed`). */
    private onEventType: (type: string, event: SyncEvent) => void = () => {},
```

et l'appel dans `once()` : `this.onEventType(event.type, event)`.

- [ ] **Step 3: Session**

`session.svelte.ts` : importer `AiMemory` ; à côté de `settings` :

```ts
  /** Bumped per group on every `ai_memory.changed`: an open memory panel reloads when its count moves. */
  aiMemoryRevision: Record<Uuid, number> = $state({})
```

le rappel du `Syncer` :

```ts
    this.syncer = new Syncer(api, this.data, me.id, (type, event) => {
      if (type === 'quick_reactions.changed') void this.loadQuickReactions()
      if (type === 'settings.changed') void this.loadSettings()
      if (type === 'ai_memory.changed' && event.conversation_id) this.aiMemoryChanged(event.conversation_id)
    })
```

et après `setVisibility` :

```ts
  aiMemoryChanged(conversationId: Uuid): void {
    this.aiMemoryRevision[conversationId] = (this.aiMemoryRevision[conversationId] ?? 0) + 1
  }

  /** Switches a group's AI memory (admins); `backfill` reads the last 2,000 messages first. Throws when the server is too old. */
  async setAiMemory(conversationId: Uuid, enabled: boolean, backfill: boolean): Promise<void> {
    const body = enabled && backfill ? { ai_memory_enabled: true, ai_memory_backfill: true } : { ai_memory_enabled: enabled }
    const conversation = await this.api.updateConversation(conversationId, body)
    if (conversation.ai_memory_enabled !== enabled) throw new Error(OLD_SERVER)
    this.data.conversations[conversation.id] = conversation
  }

  /** What the AI remembers of a group; null from a server without the route (404). */
  async aiMemory(conversationId: Uuid): Promise<AiMemory | null> {
    try {
      return await this.api.aiMemory(conversationId)
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) return null
      throw e
    }
  }
```

- [ ] **Step 4: Logique**

`web/src/lib/logic/aiMemory.ts` :

```ts
// Texts and layout of the AI memory (docs/superpowers/specs/2026-10-15-ai-memory-design.md, « Clients »), the same on
// every client.
import type { AiMemory, AiMemoryItem, Uuid } from '../api/types'

export const AI_MEMORY = {
  title: "Mémoire de l'IA",
  help: "L'IA lit le groupe et retient ce qui compte. Tout le monde peut voir ce qu'elle retient et lui demander d'oublier.",
  backfillQuestion: "Lui faire lire l'historique ? (jusqu'aux 2 000 derniers messages)",
  readHistory: "Lire l'historique",
  startNow: 'Partir de maintenant',
  disableMessage: "L'IA oubliera tout ce qu'elle a appris sur ce groupe.",
  disableConfirm: 'Désactiver et oublier',
  cancel: 'Annuler',
  row: "Ce que l'IA retient",
  people: 'Les gens',
  topics: 'Sujets en cours',
  dynamics: 'Ambiance du groupe',
  footer: 'Pour lui faire oublier quelque chose, écris « @ia oublie… »',
  empty: "L'IA n'a encore rien retenu.",
  unavailable: 'Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.',
} as const

/** Thousands apart with a narrow no-break space, as in French: 1 200. */
export function grouped(n: number): string {
  const digits = String(Math.abs(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ' ')
  return n < 0 ? `-${digits}` : digits
}

/** « L'IA lit l'historique… 1 200 / 2 000 ». */
export function backfillLabel(progress: { done: number; total: number }): string {
  return `L'IA lit l'historique… ${grouped(progress.done)} / ${grouped(progress.total)}`
}

/** How long ago a memory changed, in whole days elapsed (a date ahead counts 0). */
export function memoryAge(updatedAt: Date, now: Date): string {
  const days = Math.max(0, Math.floor((now.getTime() - updatedAt.getTime()) / 86_400_000))
  if (days === 0) return "aujourd'hui"
  if (days === 1) return 'hier'
  if (days < 7) return `il y a ${days} jours`
  if (days < 30) return days < 14 ? 'il y a 1 semaine' : `il y a ${Math.floor(days / 7)} semaines`
  if (days < 365) return `il y a ${Math.floor(days / 30)} mois`
  return days < 730 ? 'il y a 1 an' : `il y a ${Math.floor(days / 365)} ans`
}

export interface MemorySection {
  title: string
  /** « Les gens »: one group per person (subtitle = their name); the other sections: one group without subtitle. */
  groups: { id: string; subtitle: string | null; items: AiMemoryItem[] }[]
}

/** The sections to show, empty ones left out. `names`: user id → display name (unknown: « ? »). */
export function memorySections(memory: AiMemory, names: Record<Uuid, string>): MemorySection[] {
  const out: MemorySection[] = []
  const people = memory.people.filter((p) => p.items.length > 0).map((p) => ({ id: p.user_id, subtitle: names[p.user_id] ?? '?', items: p.items }))
  if (people.length) out.push({ title: AI_MEMORY.people, groups: people })
  if (memory.topics.length) out.push({ title: AI_MEMORY.topics, groups: [{ id: 'topics', subtitle: null, items: memory.topics }] })
  if (memory.dynamics.length) out.push({ title: AI_MEMORY.dynamics, groups: [{ id: 'dynamics', subtitle: null, items: memory.dynamics }] })
  return out
}
```

- [ ] **Step 5: Vérifier**

Run: `cd web && npm test && npm run check`
Expected: PASS, `svelte-check` sans erreur.

- [ ] **Step 6: Commit**

```bash
git add web/src
git commit -m "feat(web): AI memory switch, reading and layout logic" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 5: Web : section dans Infos du groupe, panneau « Ce que l'IA retient », parcours

**Files:**
- Modify: `web/src/ui/GroupInfo.svelte` (section, dialogue de rattrapage, confirmation, vue de la mémoire)
- Create: `web/src/ui/AiMemory.svelte`
- Test: `web/e2e/web.spec.ts`

**Interfaces:**
- Consumes: `session.setAiMemory`, `session.aiMemory`, `session.aiMemoryRevision`, `session.data.users`, `AI_MEMORY`, `backfillLabel`, `memoryAge`, `memorySections` (tâche 4) ; `aboutSaveError` (`logic/groupAbout.ts`, existant).

- [ ] **Step 1: Le panneau de lecture**

`web/src/ui/AiMemory.svelte` :

```svelte
<script lang="ts">
  // « Ce que l'IA retient » (docs/superpowers/specs/2026-10-15-ai-memory-design.md): read-only, reloaded on ai_memory.changed.
  import type { Session } from '../lib/session.svelte'
  import type { AiMemory, Uuid } from '../lib/api/types'
  import { AI_MEMORY, backfillLabel, memoryAge, memorySections } from '../lib/logic/aiMemory'

  let { session, conversationId, onBack }: { session: Session; conversationId: Uuid; onBack: () => void } = $props()

  let memory = $state<AiMemory | null>(null)
  let unavailable = $state(false)
  let error = $state('')
  const revision = $derived(session.aiMemoryRevision[conversationId] ?? 0)
  const names = $derived(Object.fromEntries(Object.values(session.data.users).map((u) => [u.id, u.display_name])))
  const sections = $derived(memory ? memorySections(memory, names) : [])

  $effect(() => {
    void revision
    void load()
  })

  async function load() {
    try {
      const loaded = await session.aiMemory(conversationId)
      if (loaded === null) unavailable = true
      else {
        memory = loaded
        error = ''
      }
    } catch {
      error = 'Impossible de charger la mémoire. Vérifie ta connexion.'
    }
  }
</script>

<div class="memory" data-testid="ai-memory">
  <button type="button" class="button-plain back" onclick={onBack}>‹ Infos du groupe</button>
  <h3>{AI_MEMORY.row}</h3>
  {#if unavailable}
    <p class="empty">{AI_MEMORY.unavailable}</p>
  {:else if error}
    <p class="error-text" role="alert">{error}</p>
  {:else if memory}
    {#if memory.backfill}<p class="backfill" data-testid="ai-memory-backfill">{backfillLabel(memory.backfill)}</p>{/if}
    {#if sections.length === 0}<p class="empty">{AI_MEMORY.empty}</p>{/if}
    {#each sections as section (section.title)}
      <section>
        <h4>{section.title}</h4>
        {#each section.groups as group (group.id)}
          {#if group.subtitle}<p class="person">{group.subtitle}</p>{/if}
          <ul>
            {#each group.items as item (item.id)}
              <li>
                <span class="text">{item.text}</span>
                <time datetime={item.updated_at}>{memoryAge(new Date(item.updated_at), new Date())}</time>
              </li>
            {/each}
          </ul>
        {/each}
      </section>
    {/each}
    <p class="hint">{AI_MEMORY.footer}</p>
  {/if}
</div>

<style>
  .back { margin: 0 0 8px -8px; font-weight: 500; }
  h3 { margin: 0 0 10px; font-size: 1em; }
  h4 { margin: 14px 0 6px; font-size: 0.78em; font-weight: 600; text-transform: uppercase; letter-spacing: 0.04em; color: var(--meta); }
  .person { margin: 8px 0 2px; font-weight: 600; }
  ul { list-style: none; margin: 0; padding: 0; }
  li { display: flex; flex-direction: column; padding: 6px 0; border-bottom: 1px solid var(--border); }
  .text { white-space: pre-wrap; line-height: 1.45; }
  time, .empty, .hint, .backfill { color: var(--meta); font-size: 0.85em; }
  .hint { margin-top: 14px; }
</style>
```

- [ ] **Step 2: La section dans Infos du groupe**

Dans `web/src/ui/GroupInfo.svelte` :

- imports : `import { AI_MEMORY } from '../lib/logic/aiMemory'` et `import AiMemoryPanel from './AiMemory.svelte'` ;
- état :

```ts
  let viewingMemory = $state(false)
  let askingBackfill = $state(false)
  let savingMemory = $state(false)
  let memoryError = $state('')
```

- `dismiss()` commence par :

```ts
    if (askingBackfill) askingBackfill = false
    else if (viewingMemory) viewingMemory = false
    else if (menuFor) menuFor = null
```

(et la suite actuelle continue en `else if (confirming) …`) ;
- fonctions :

```ts
  /** On asks whether to read the history first; off asks for confirmation (the AI forgets everything). The box shows
   * what the server has until then. */
  function switchMemory(event: Event) {
    const box = event.currentTarget as HTMLInputElement
    const on = box.checked
    box.checked = !on
    memoryError = ''
    if (on) askingBackfill = true
    else confirming = { title: AI_MEMORY.disableMessage, message: '', button: AI_MEMORY.disableConfirm, danger: true, run: () => saveMemory(false, false) }
  }

  async function saveMemory(on: boolean, backfill: boolean) {
    askingBackfill = false
    savingMemory = true
    memoryError = ''
    try {
      await session.setAiMemory(conversationId, on, backfill)
    } catch (e) {
      memoryError = aboutSaveError(e)
    } finally {
      savingMemory = false
    }
  }
```

- dans la chaîne `{#if editing} … {:else if choosingOwner && g} … {:else}`, ajouter avant `{:else}` :

```svelte
      {:else if viewingMemory}
        <AiMemoryPanel {session} {conversationId} onBack={() => (viewingMemory = false)} />
```

- dans la vue normale, après la section « Consignes de l'IA » (avant le bouton « Modifier la description et les consignes ») :

```svelte
        {#if conversation?.kind === 'group' && conversation.ai_memory_enabled !== undefined && (isAdmin || conversation.ai_memory_enabled)}
          <section data-testid="group-ai-memory">
            <h3>{AI_MEMORY.title}</h3>
            {#if isAdmin}
              <label class="toggle">
                <input type="checkbox" checked={conversation.ai_memory_enabled} onchange={switchMemory} disabled={savingMemory} data-testid="ai-memory-toggle" />
                {AI_MEMORY.title}
              </label>
              <p class="hint">{AI_MEMORY.help}</p>
            {/if}
            {#if conversation.ai_memory_enabled}
              <button type="button" class="button-plain edit" onclick={() => (viewingMemory = true)}>{AI_MEMORY.row} ›</button>
            {/if}
            {#if memoryError}<p class="error-text" role="alert">{memoryError}</p>{/if}
          </section>
        {/if}
```

- à côté du bloc `{#if confirming}` :

```svelte
      {#if askingBackfill}
        <div class="confirm" role="alertdialog" aria-labelledby="backfill-title">
          <p id="backfill-title" class="confirm-title">{AI_MEMORY.backfillQuestion}</p>
          <div class="actions">
            <button type="button" class="button-plain" onclick={() => (askingBackfill = false)}>{AI_MEMORY.cancel}</button>
            <button type="button" class="button-plain" onclick={() => saveMemory(true, false)}>{AI_MEMORY.startNow}</button>
            <button type="button" class="button-primary" onclick={() => saveMemory(true, true)}>{AI_MEMORY.readHistory}</button>
          </div>
        </div>
      {/if}
```

Mettre à jour le commentaire d'en-tête du composant (« …, AI memory (2026-10-15) »).

- [ ] **Step 3: Le parcours**

Dans `web/e2e/web.spec.ts` :

```ts
test('AI memory: an admin switches it on with the history, members read it, switching off forgets', async ({ page, request }) => {
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, `Léa${uid()}`)
  const created = await page.request.post('/conversations', {
    headers: { 'X-Bije-Client': 'web' },
    data: { kind: 'group', title: 'Mémoire', member_ids: [tom.id] },
  })
  const conversation = (await created.json()).conversation.id
  // Tom is a plain member.
  const role = await page.request.patch(`/conversations/${conversation}/members/${tom.id}`, { headers: { 'X-Bije-Client': 'web' }, data: { role: 'member' } })
  expect(role.status()).toBe(204)
  for (const body of ['On part à Lyon samedi', 'Je prends le train']) {
    await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: uid(), kind: 'text', body })
  }
  await page.goto(`/c/${conversation}`)
  await page.getByTitle('Infos du groupe').click()
  const panel = page.getByRole('dialog', { name: 'Infos du groupe' })
  await panel.getByTestId('ai-memory-toggle').click()
  await panel.getByRole('button', { name: "Lire l'historique" }).click()
  await expect(panel.getByTestId('ai-memory-toggle')).toBeChecked()
  await panel.getByRole('button', { name: /Ce que l'IA retient/ }).click()
  // AI_PROVIDER=none in e2e: the backfill cannot read anything yet and stays pending.
  await expect(panel.getByTestId('ai-memory-backfill')).toHaveText("L'IA lit l'historique… 0 / 2")
  await expect(panel).toContainText("L'IA n'a encore rien retenu.")
  await expect(panel).toContainText('Pour lui faire oublier quelque chose')

  // Tom reads it, cannot switch it.
  const memory = await (await api(request, tom.token).get(`/conversations/${conversation}/ai/memory`)).json()
  expect(memory.enabled).toBe(true)
  const denied = await request.patch(`${BASE}/conversations/${conversation}`, { headers: { Authorization: `Bearer ${tom.token}` }, data: { ai_memory_enabled: false } })
  expect(denied.status()).toBe(403)

  // Switching off asks first.
  await panel.getByRole('button', { name: '‹ Infos du groupe' }).click()
  await panel.getByTestId('ai-memory-toggle').click()
  await panel.getByRole('button', { name: 'Désactiver et oublier' }).click()
  await expect(panel.getByTestId('ai-memory-toggle')).not.toBeChecked()
  await page.keyboard.press('Escape')
  await expect(page.getByText(/a désactivé la mémoire de l'IA \(elle a tout oublié\)/)).toBeVisible()
})
```

(Importer `BASE` depuis `./env` s'il ne l'est pas. Si la création de groupe ou le changement de rôle par le web répond autrement, lire le test « group info » existant et reprendre sa forme.)

- [ ] **Step 4: Vérifier**

Run: `cd web && npm test && npm run check`
Expected: PASS.
Run: `cd server && cargo build && cd ../web && npm run build && npm run e2e`
Expected: PASS (tous les parcours).

- [ ] **Step 5: Commit**

```bash
git add web
git commit -m "feat(web): AI memory switch and « Ce que l'IA retient » in the group info" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 6: Android kit : modèle, base (version 11), événement, session, textes

**Files:**
- Modify: `android/kit/src/main/java/com/riento/bije/kit/model/Dtos.kt:33-53` (`ConversationDto.aiMemoryEnabled`)
- Create: `android/kit/src/main/java/com/riento/bije/kit/model/AiMemory.kt`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/model/Events.kt` (`AiMemoryChanged`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/model/Requests.kt` (`aiMemory`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Records.kt:54-99` (`ConversationRecord.aiMemoryEnabled`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Db.kt` (`VERSION = 11`, étape, `SCHEMA`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Store.kt:243-246`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/sync/SyncEngine.kt` (`onAiMemoryChanged`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/net/ApiClient.kt`, `HttpApiClient.kt`, `android/kit/src/test/java/com/riento/bije/kit/FakeApiClient.kt`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/session/LiveSession.kt`, `Validation.kt`
- Create: `android/kit/src/main/java/com/riento/bije/kit/presentation/AiMemory.kt`
- Create: `android/kit/src/test/java/com/riento/bije/kit/presentation/AiMemoryTest.kt`
- Modify: `android/kit/src/test/java/com/riento/bije/kit/model/ContractFixturesTest.kt`, `store/DbMigrationTest.kt`, `session/LiveSessionTest.kt`

**Interfaces:**
- Consumes: JSON du plan 1.
- Produces: `ConversationDto.aiMemoryEnabled: Boolean? = null` ; `ConversationRecord.aiMemoryEnabled: Boolean? = null` (dernier paramètre) ; `AiMemoryResponse(enabled, updatedAt: Instant?, backfill: AiMemoryBackfill?, people: List<AiMemoryPerson>, topics: List<AiMemoryItem>, dynamics: List<AiMemoryItem>)`, `AiMemoryBackfill(done: Int, total: Int)`, `AiMemoryPerson(userId: String, items: List<AiMemoryItem>)`, `AiMemoryItem(id: String, text: String, updatedAt: Instant)` ; `EventPayload.AiMemoryChanged(conversationId: String)` ; `Requests.aiMemory(enabled: Boolean, backfill: Boolean): JsonObject` ; `ApiClient.aiMemory(conversationId): AiMemoryResponse` ; `FeatureUnavailable.AiMemory` ; `SyncEngine.onAiMemoryChanged: ((List<String>) -> Unit)?` ; `LiveSession.aiMemoryRevisions: StateFlow<Map<String, Int>>`, `LiveSession.setAiMemory(conversationId, enabled, backfill)`, `LiveSession.aiMemory(conversationId): AiMemoryResponse` ; `AiMemoryText` (constantes et `backfill`, `grouped`, `age`), `AiMemorySection(title, groups)`, `AiMemoryGroup(id, subtitle: String?, items)`, `AiMemoryLayout.sections(memory, names)`.
- **Pas de Java sur ce Mac** : les tests Android tournent dans la CI GitHub. Écrire le code et les tests, pousser, lire la CI.

- [ ] **Step 1: Vérifier la version de la base**

Run: `git fetch origin && git show origin/develop:android/kit/src/main/java/com/riento/bije/kit/store/Db.kt | grep "const val VERSION"`
Expected: `const val VERSION = 10` (#154 fusionnée). Sinon, prendre la suivante (`9` → la nôtre est `10`) et renuméroter `11`, `oldVersion < 11`, `Db.migrate(db, 10)` dans cette tâche.

- [ ] **Step 2: Écrire les tests (ils ne tourneront qu'en CI)**

`android/kit/src/test/java/com/riento/bije/kit/presentation/AiMemoryTest.kt` :

```kotlin
package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.AiMemoryBackfill
import com.riento.bije.kit.model.AiMemoryItem
import com.riento.bije.kit.model.AiMemoryPerson
import com.riento.bije.kit.model.AiMemoryResponse
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.Duration
import java.time.Instant

class AiMemoryTest {
    @Test
    fun numbersUseANarrowNoBreakSpace() {
        assertEquals("999", AiMemoryText.grouped(999))
        assertEquals("1 200", AiMemoryText.grouped(1200))
        assertEquals("2 000 000", AiMemoryText.grouped(2_000_000))
        assertEquals("L'IA lit l'historique… 1 200 / 2 000", AiMemoryText.backfill(AiMemoryBackfill(1200, 2000)))
    }

    @Test
    fun agesInWholeDays() {
        val now = Instant.parse("2026-10-15T12:00:00Z")
        fun ago(hours: Long) = AiMemoryText.age(now.minus(Duration.ofHours(hours)), now)
        assertEquals("aujourd'hui", ago(12))
        assertEquals("aujourd'hui", ago(-48))
        assertEquals("hier", ago(29))
        assertEquals("il y a 3 jours", ago(72))
        assertEquals("il y a 1 semaine", ago(8 * 24))
        assertEquals("il y a 2 semaines", ago(15 * 24))
        assertEquals("il y a 2 mois", ago(65 * 24))
        assertEquals("il y a 1 an", ago(400 * 24))
        assertEquals("il y a 2 ans", ago(800 * 24))
    }

    @Test
    fun sectionsGroupPeopleAndHideEmptyOnes() {
        val t = Instant.parse("2026-10-15T09:30:00Z")
        fun item(id: String) = AiMemoryItem(id, "Ligne $id", t)
        val memory = AiMemoryResponse(
            enabled = true,
            people = listOf(AiMemoryPerson("tom", listOf(item("1"), item("2"))), AiMemoryPerson("gone", listOf(item("3")))),
            dynamics = listOf(item("4")),
        )
        val sections = AiMemoryLayout.sections(memory, mapOf("tom" to "Tom"))
        assertEquals(listOf("Les gens", "Ambiance du groupe"), sections.map { it.title })
        assertEquals(listOf("Tom", "?"), sections[0].groups.map { it.subtitle })
        assertEquals(listOf<String?>(null), sections[1].groups.map { it.subtitle })
        assertEquals(emptyList<AiMemorySection>(), AiMemoryLayout.sections(AiMemoryResponse(enabled = true), emptyMap()))
    }
}
```

`ContractFixturesTest.kt` : remplacer l'entrée provisoire du plan 1 par `"ai_memory" to { BijeJson.decodeFromString<AiMemoryResponse>(it) },` (import `AiMemoryResponse`, `AiMemoryBackfill`) et ajouter :

```kotlin
    @Test
    fun aiMemory() {
        val memory = decode<AiMemoryResponse>("ai_memory")
        assertTrue(memory.enabled)
        assertEquals(AiMemoryBackfill(1200, 2000), memory.backfill)
        assertEquals(tom, memory.people.first().userId)
        assertEquals("Tom est végétarien et n'aime pas la coriandre.", memory.people.first().items.first().text)
        assertEquals(1, memory.topics.size)
        assertEquals(false, decode<ConversationDto>("conversation").aiMemoryEnabled)
        assertEquals(EventPayload.AiMemoryChanged("c0000000-0000-4000-8000-00000000000a"), decode<SyncResponse>("sync_events").events[11].payload)
    }
```

(`tom` est la constante déjà utilisée dans ce fichier ; sinon écrire l'identifiant `9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c`.)

`DbMigrationTest.kt` : dans le `companion object`, `const val AI_MEMORY_COLUMN = ", aiMemoryEnabled INTEGER"` (« Added by version 11. ») ; **chaque test qui crée une base d'une version antérieure à partir de `Db.SCHEMA` retire aussi cette colonne**, sinon l'étape 11 échoue en « duplicate column » : `writeVersion1` (ajouter `.replace(AI_MEMORY_COLUMN, "")` à la chaîne), `version3GainsTheVoiceColumnAndResyncsFromZero` (idem), `v5Conversations` et `v6Conversations` (idem), `version8AddsTheFileColumnsAndResyncsFromZero` (`it.replace(", file TEXT", "").replace(AI_MEMORY_COLUMN, "")`), `version9DropsTheFolderTables` (`Db.SCHEMA.map { it.replace(AI_MEMORY_COLUMN, "") }.forEach(db::execSQL)`), et le test de la version 10 ajouté par #154 s'il part de `Db.SCHEMA`. Puis :

```kotlin
    /** Version 11 (AI memory): conversations gain the switch, unknown until the next snapshot. */
    @Test
    fun version11AddsTheAiMemoryColumnAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        Db.SCHEMA.map { it.replace(AI_MEMORY_COLUMN, "") }.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL("INSERT INTO conversations (id, kind, title, lastSeq, createdAt) VALUES ('g', 'group', 'Famille', 3, 0)")

        Db.migrate(db, 10)

        assertNull(db.longOrNull("SELECT aiMemoryEnabled FROM conversations WHERE id = 'g'"))
        assertEquals("Famille", db.stringOrNull("SELECT title FROM conversations WHERE id = 'g'"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }
```

`LiveSessionTest.kt` :

```kotlin
    /** The AI memory: the switch with its backfill, an older server, and the reload counter. */
    @Test
    fun aiMemorySwitchOlderServerAndReloads() = runBlocking<Unit> {
        api.conversationHandler = { id, body -> Make.conversation(id).copy(aiMemoryEnabled = body["ai_memory_enabled"]!!.jsonPrimitive.boolean) }
        live.setAiMemory("g", enabled = true, backfill = true)
        assertEquals(JsonPrimitive(true), api.conversationBodies.last().second["ai_memory_backfill"])
        live.setAiMemory("g", enabled = false, backfill = true)
        assertEquals(false, api.conversationBodies.last().second.containsKey("ai_memory_backfill"))

        api.conversationHandler = null
        try {
            live.setAiMemory("g", enabled = true, backfill = false)
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.AiMemory, e)
        }
        api.aiMemoryResult = Result.failure(ApiError.Http(404, "not_found", "no route"))
        try {
            live.aiMemory("g")
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.AiMemory, e)
        }

        live.aiMemoryChanged(listOf("g", "g", "h"))
        assertEquals(mapOf("g" to 2, "h" to 1), live.aiMemoryRevisions.value)
    }
```

(Ajouter l'import `kotlinx.serialization.json.boolean`. Vérifier le nom réel du cas HTTP d'`ApiError` dans `net/ApiError.kt` (`Http(status, code, message)` ou autre) et l'utiliser.)

`StoreEventsTest.kt` : un test où un lot avec `EventPayload.AiMemoryChanged("g")` s'applique (`ApplyOutcome.APPLIED`) et ne change que le curseur, sur le modèle des tests `Unknown` existants.

- [ ] **Step 3: Modèle et base**

`Dtos.kt`, `ConversationDto`, après `visibility` :

```kotlin
    /** The group's AI memory is on; null from servers older than the feature (the memory section stays hidden). */
    val aiMemoryEnabled: Boolean? = null,
```

`android/kit/src/main/java/com/riento/bije/kit/model/AiMemory.kt` :

```kotlin
@file:UseSerializers(InstantSerializer::class)

package com.riento.bije.kit.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import java.time.Instant

/** `GET /conversations/{id}/ai/memory`: what the AI remembers of a group, read-only. */
@Serializable
data class AiMemoryResponse(
    val enabled: Boolean,
    val updatedAt: Instant? = null,
    /** null outside a history backfill. */
    val backfill: AiMemoryBackfill? = null,
    /** One entry per member with memories, in the order members joined. */
    val people: List<AiMemoryPerson> = emptyList(),
    val topics: List<AiMemoryItem> = emptyList(),
    val dynamics: List<AiMemoryItem> = emptyList(),
)

@Serializable
data class AiMemoryBackfill(val done: Int, val total: Int)

@Serializable
data class AiMemoryPerson(val userId: String, val items: List<AiMemoryItem>)

@Serializable
data class AiMemoryItem(val id: String, val text: String, val updatedAt: Instant)
```

(Vérifier que `InstantSerializer` est bien le nom utilisé en tête de `Events.kt`.)

`Events.kt` : dans `EventPayload`, `data class AiMemoryChanged(val conversationId: String) : EventPayload("ai_memory.changed")` ; `@Serializable private data class AiMemoryPayload(val conversationId: String)` ; dans `deserialize`, avant `else ->` : `"ai_memory.changed" -> EventPayload.AiMemoryChanged(p(AiMemoryPayload.serializer()).conversationId)`.

`Records.kt`, `ConversationRecord` : dernier paramètre `val aiMemoryEnabled: Boolean? = null,` (« The AI memory switch; null from an older server. ») ; dans `values()` : `put("aiMemoryEnabled", aiMemoryEnabled?.let { if (it) 1 else 0 })` ; `of(dto)` : ajouter `dto.aiMemoryEnabled` en dernier ; `from(c)` : ajouter `c.longOrNull("aiMemoryEnabled")?.let { it != 0L }` en dernier.

`Db.kt` : `const val VERSION = 11` ; dans `migrate`, après la dernière étape :

```kotlin
            if (oldVersion < 11) {
                // AI memory (2026-10-15): NULL = an older server. Groups already on must show it: resync from a snapshot.
                db.execSQL("ALTER TABLE conversations ADD COLUMN aiMemoryEnabled INTEGER")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
```

et dans `SCHEMA`, la table `conversations` se termine par `…, visibility TEXT NOT NULL DEFAULT 'private', aiMemoryEnabled INTEGER)`.

`Store.kt`, dans le premier `when` d'`apply` :

```kotlin
            // The sync engine refetches GET /quick-reactions and GET /settings after the batch; the AI memory is not stored.
            EventPayload.QuickReactionsChanged, EventPayload.SettingsChanged,
            is EventPayload.AiMemoryChanged, is EventPayload.Unknown -> return
```

- [ ] **Step 4: Requête, API, sync, session**

`Requests.kt` :

```kotlin
    /** `PATCH /conversations/{id}` (group admins): the AI memory switch; the backfill is sent only when switching on. */
    fun aiMemory(enabled: Boolean, backfill: Boolean): JsonObject = buildJsonObject {
        put("ai_memory_enabled", enabled)
        if (enabled && backfill) put("ai_memory_backfill", true)
    }
```

`ApiClient.kt` : `/** What the AI remembers of a group (members); 404 from an older server. */ suspend fun aiMemory(conversationId: String): AiMemoryResponse`. `HttpApiClient.kt` :

```kotlin
    override suspend fun aiMemory(conversationId: String): AiMemoryResponse =
        send("GET", "/conversations/$conversationId/ai/memory", null, AiMemoryResponse.serializer())
```

`FakeApiClient.kt` : `var aiMemoryResult: Result<AiMemoryResponse> = Result.failure(unscripted)` et `override suspend fun aiMemory(conversationId: String): AiMemoryResponse { record("aiMemory:$conversationId"); return aiMemoryResult.getOrThrow() }`.

`Validation.kt` : `data object AiMemory : FeatureUnavailable("ai memory")`.

`SyncEngine.kt` : à côté de `onSettings` :

```kotlin
    /** Groups whose AI memory changed, from incremental events (never from a snapshot). */
    @Volatile
    var onAiMemoryChanged: ((List<String>) -> Unit)? = null
```

et dans `pullAll`, branche `else` (après `onIncoming`) :

```kotlin
                val memory = response.events.mapNotNull { (it.payload as? EventPayload.AiMemoryChanged)?.conversationId }
                if (memory.isNotEmpty()) onAiMemoryChanged?.invoke(memory)
```

`LiveSession.kt` : après `completedSyncs` :

```kotlin
    private val _aiMemoryRevisions = MutableStateFlow<Map<String, Int>>(emptyMap())

    /** Bumped per group on every `ai_memory.changed`: the memory screen reloads when its count moves. */
    val aiMemoryRevisions: StateFlow<Map<String, Int>> = _aiMemoryRevisions

    internal fun aiMemoryChanged(ids: List<String>) {
        _aiMemoryRevisions.update { current -> ids.fold(current) { acc, id -> acc + (id to (acc[id] ?: 0) + 1) } }
    }
```

dans `init` : `syncEngine.onAiMemoryChanged = { ids -> aiMemoryChanged(ids) }` ; et après `setNewMemberRole` :

```kotlin
    /** Switches the group's AI memory (admins). On: `backfill` makes it read the last 2,000 messages first. Off: it forgets everything. */
    suspend fun setAiMemory(conversationId: String, enabled: Boolean, backfill: Boolean) {
        val updated = api.updateConversation(conversationId, Requests.aiMemory(enabled, backfill))
        syncNow()
        // A server that ignores the field answers without it.
        if (updated.aiMemoryEnabled != enabled) throw FeatureUnavailable.AiMemory
    }

    /** What the AI remembers of a group; a server without the route (404) is too old. */
    suspend fun aiMemory(conversationId: String): AiMemoryResponse = try {
        api.aiMemory(conversationId)
    } catch (e: ApiError) {
        if (e.status == 404) throw FeatureUnavailable.AiMemory else throw e
    }
```

(Imports : `kotlinx.coroutines.flow.update`, `com.riento.bije.kit.model.AiMemoryResponse`. Vérifier que `ApiError` expose `status` comme dans `statsCall`.)

- [ ] **Step 5: Textes et mise en page**

`android/kit/src/main/java/com/riento/bije/kit/presentation/AiMemory.kt` :

```kotlin
package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.AiMemoryBackfill
import com.riento.bije.kit.model.AiMemoryItem
import com.riento.bije.kit.model.AiMemoryResponse
import java.time.Duration
import java.time.Instant

/** Texts of the AI memory (spec « Clients »), the same on every client. */
object AiMemoryText {
    const val TITLE = "Mémoire de l'IA"
    const val HELP = "L'IA lit le groupe et retient ce qui compte. Tout le monde peut voir ce qu'elle retient et lui demander d'oublier."
    const val BACKFILL_QUESTION = "Lui faire lire l'historique ? (jusqu'aux 2 000 derniers messages)"
    const val READ_HISTORY = "Lire l'historique"
    const val START_NOW = "Partir de maintenant"
    const val DISABLE_MESSAGE = "L'IA oubliera tout ce qu'elle a appris sur ce groupe."
    const val DISABLE_CONFIRM = "Désactiver et oublier"
    const val CANCEL = "Annuler"
    const val ROW = "Ce que l'IA retient"
    const val PEOPLE = "Les gens"
    const val TOPICS = "Sujets en cours"
    const val DYNAMICS = "Ambiance du groupe"
    const val FOOTER = "Pour lui faire oublier quelque chose, écris « @ia oublie… »"
    const val EMPTY = "L'IA n'a encore rien retenu."

    /** « L'IA lit l'historique… 1 200 / 2 000 ». */
    fun backfill(progress: AiMemoryBackfill) = "L'IA lit l'historique… ${grouped(progress.done)} / ${grouped(progress.total)}"

    /** Thousands apart with a narrow no-break space, as in French: 1 200. */
    fun grouped(n: Int): String {
        val digits = kotlin.math.abs(n).toString()
        val out = StringBuilder()
        digits.forEachIndexed { i, d ->
            if (i > 0 && (digits.length - i) % 3 == 0) out.append(' ')
            out.append(d)
        }
        return if (n < 0) "-$out" else out.toString()
    }

    /** How long ago a memory changed, in whole days elapsed (a date ahead counts 0). */
    fun age(at: Instant, now: Instant): String {
        val days = maxOf(0L, Duration.between(at, now).toDays())
        return when {
            days == 0L -> "aujourd'hui"
            days == 1L -> "hier"
            days < 7 -> "il y a $days jours"
            days < 30 -> if (days / 7 == 1L) "il y a 1 semaine" else "il y a ${days / 7} semaines"
            days < 365 -> "il y a ${days / 30} mois"
            else -> if (days / 365 == 1L) "il y a 1 an" else "il y a ${days / 365} ans"
        }
    }
}

/** « Les gens »: one group per person (subtitle = the name); the other sections: one group without subtitle. */
data class AiMemoryGroup(val id: String, val subtitle: String?, val items: List<AiMemoryItem>)

data class AiMemorySection(val title: String, val groups: List<AiMemoryGroup>)

object AiMemoryLayout {
    /** The sections to show, empty ones left out. `names`: user id → display name (unknown: « ? »). */
    fun sections(memory: AiMemoryResponse, names: Map<String, String>): List<AiMemorySection> = buildList {
        val people = memory.people.filter { it.items.isNotEmpty() }.map { AiMemoryGroup(it.userId, names[it.userId] ?: "?", it.items) }
        if (people.isNotEmpty()) add(AiMemorySection(AiMemoryText.PEOPLE, people))
        if (memory.topics.isNotEmpty()) add(AiMemorySection(AiMemoryText.TOPICS, listOf(AiMemoryGroup("topics", null, memory.topics))))
        if (memory.dynamics.isNotEmpty()) add(AiMemorySection(AiMemoryText.DYNAMICS, listOf(AiMemoryGroup("dynamics", null, memory.dynamics))))
    }
}
```

- [ ] **Step 6: Vérifier (CI)**

Pas de Java sur ce Mac. Relire chaque fichier modifié (imports, noms), puis :

```bash
git add android
git commit -m "feat(android): kit carries the AI memory switch, reload counter and texts" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
git push -u origin HEAD
gh run list --branch "$(git branch --show-current)" --workflow android.yml --limit 1
gh run watch
```

Expected: le job `android.yml` passe (`./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest :app:lintDebug`). Si le workflow ne se déclenche pas sur une branche sans PR, ouvrir la PR en brouillon (`gh pr create --draft --base develop`) et suivre `gh pr checks --watch`. Un échec : lire le journal (`gh run view --log-failed`), corriger, nouveau commit.

---

### Task 7: Android app : interrupteur dans Infos, écran « Ce que l'IA retient »

**Files:**
- Modify: `android/app/src/main/java/com/riento/bije/ui/details/ConversationDetailsScreen.kt` (paramètre `onAiMemory`, état, section, dialogues)
- Create: `android/app/src/main/java/com/riento/bije/ui/details/AiMemoryScreen.kt`
- Modify: `android/app/src/main/java/com/riento/bije/ui/MainScreen.kt:90-99` (route `memory/{id}`)
- Create: `android/app/src/test/java/com/riento/bije/ui/details/AiMemoryListTest.kt`

**Interfaces:**
- Consumes: `d.conversation.aiMemoryEnabled`, `d.canEditGroup`, `live.setAiMemory`, `live.aiMemory`, `live.aiMemoryRevisions`, `AiMemoryText`, `AiMemoryLayout` (tâche 6).
- Produces: `AiMemoryScreen(live: LiveSession, conversationId: String, onBack: () -> Unit)` ; `AiMemoryList(memory: AiMemoryResponse, names: Map<String, String>, now: Instant)` (testable sans réseau) ; `ConversationDetailsScreen(…, onAiMemory: () -> Unit)`.

- [ ] **Step 1: Le test de l'écran**

`android/app/src/test/java/com/riento/bije/ui/details/AiMemoryListTest.kt` :

```kotlin
package com.riento.bije.ui.details

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import com.riento.bije.kit.model.AiMemoryBackfill
import com.riento.bije.kit.model.AiMemoryItem
import com.riento.bije.kit.model.AiMemoryPerson
import com.riento.bije.kit.model.AiMemoryResponse
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Duration
import java.time.Instant

@RunWith(RobolectricTestRunner::class)
class AiMemoryListTest {
    @get:Rule val compose = createComposeRule()
    private val now = Instant.parse("2026-10-15T12:00:00Z")

    private fun item(id: String, text: String, daysAgo: Long) = AiMemoryItem(id, text, now.minus(Duration.ofDays(daysAgo)))

    @Test
    fun sectionsPeopleAndBackfill() {
        val memory = AiMemoryResponse(
            enabled = true,
            backfill = AiMemoryBackfill(1200, 2000),
            people = listOf(AiMemoryPerson("tom", listOf(item("1", "Tom est végétarien", 2)))),
            topics = listOf(item("2", "Week-end à Lyon", 0)),
        )
        compose.setContent { BijeTheme { AiMemoryList(memory, mapOf("tom" to "Tom"), now) } }
        compose.onNodeWithTag("aiMemory.backfill").assertTextEquals("L'IA lit l'historique… 1 200 / 2 000")
        compose.onNodeWithText("Les gens").assertIsDisplayed()
        compose.onNodeWithText("Tom").assertIsDisplayed()
        compose.onNodeWithText("Tom est végétarien").assertIsDisplayed()
        compose.onNodeWithText("il y a 2 jours").assertIsDisplayed()
        compose.onNodeWithText("Sujets en cours").assertIsDisplayed()
        compose.onNodeWithText("Ambiance du groupe").assertDoesNotExist()
    }

    @Test
    fun anEmptyMemorySaysSo() {
        compose.setContent { BijeTheme { AiMemoryList(AiMemoryResponse(enabled = true), emptyMap(), now) } }
        compose.onNodeWithText("L'IA n'a encore rien retenu.").assertIsDisplayed()
        compose.onNodeWithText("Pour lui faire oublier quelque chose, écris « @ia oublie… »").assertIsDisplayed()
    }
}
```

- [ ] **Step 2: L'écran**

`android/app/src/main/java/com/riento/bije/ui/details/AiMemoryScreen.kt` :

```kotlin
package com.riento.bije.ui.details

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import com.riento.bije.kit.model.AiMemoryResponse
import com.riento.bije.kit.presentation.AiMemoryLayout
import com.riento.bije.kit.presentation.AiMemoryText
import com.riento.bije.kit.session.FeatureUnavailable
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.Instant

/** « Ce que l'IA retient » (spec 2026-10-15-ai-memory-design.md): read-only, reloaded on `ai_memory.changed`. */
@Composable
fun AiMemoryScreen(live: LiveSession, conversationId: String, onBack: () -> Unit) {
    val revisions by live.aiMemoryRevisions.collectAsState()
    val revision = revisions[conversationId] ?: 0
    var memory by remember { mutableStateOf<AiMemoryResponse?>(null) }
    var names by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var failure by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(revision) {
        try {
            val loaded = live.aiMemory(conversationId)
            names = withContext(Dispatchers.IO) { loaded.people.mapNotNull { live.store.user(it.userId) }.associate { it.id to it.displayName } }
            memory = loaded
            failure = null
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = UserFacingError.message(e)
        }
    }
    Scaffold(topBar = { BackBar(AiMemoryText.ROW, onBack) }) { padding ->
        Box(Modifier.padding(padding).fillMaxSize()) {
            val loaded = memory
            val error = failure
            when {
                error != null -> Text(error, Modifier.padding(Spacing.l), color = Bije.palette.secondaryText)
                loaded == null -> CircularProgressIndicator(Modifier.align(Alignment.Center))
                else -> AiMemoryList(loaded, names, Instant.now())
            }
        }
    }
}

/** The list itself, without loading: what the tests show. */
@Composable
fun AiMemoryList(memory: AiMemoryResponse, names: Map<String, String>, now: Instant) {
    val sections = AiMemoryLayout.sections(memory, names)
    LazyColumn(Modifier.fillMaxSize().testTag("aiMemory")) {
        memory.backfill?.let { progress ->
            item { Text(AiMemoryText.backfill(progress), Modifier.padding(Spacing.l).testTag("aiMemory.backfill"), color = Bije.palette.secondaryText) }
        }
        if (sections.isEmpty()) item { Text(AiMemoryText.EMPTY, Modifier.padding(Spacing.l), color = Bije.palette.secondaryText) }
        sections.forEach { section ->
            item { SectionHeader(section.title) }
            section.groups.forEach { group ->
                group.subtitle?.let { name ->
                    item { Text(name, Modifier.padding(horizontal = Spacing.l, vertical = Spacing.xs), fontWeight = FontWeight.SemiBold) }
                }
                items(group.items, key = { it.id }) { entry ->
                    Column(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s)) {
                        Text(entry.text)
                        Text(AiMemoryText.age(entry.updatedAt, now), style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText)
                    }
                }
            }
        }
        item { SectionFooter(AiMemoryText.FOOTER) }
    }
}
```

(`UserFacingError.message(FeatureUnavailable.AiMemory)` donne déjà « Le serveur ne gère pas encore ce réglage… » : le cas serveur trop ancien passe par `failure`. Vérifier les chemins réels de `Bije`, `Spacing`, `BackBar`, `SectionHeader`, `SectionFooter` dans les imports de `ConversationDetailsScreen.kt` et les reprendre ; retirer l'import `FeatureUnavailable` s'il reste inutilisé.)

- [ ] **Step 3: La section dans Infos et la route**

`ConversationDetailsScreen` : nouveau paramètre `onAiMemory: () -> Unit` (après `onQuickReactions`) ; état :

```kotlin
    var askingBackfill by remember { mutableStateOf(false) }
    var confirmingMemoryOff by remember { mutableStateOf(false) }
    var savingMemory by remember { mutableStateOf(false) }
```

une fonction, à côté de `setPublic` :

```kotlin
    fun setAiMemory(on: Boolean, backfill: Boolean) {
        savingMemory = true
        run {
            try {
                live.setAiMemory(conversationId, on, backfill)
            } finally {
                savingMemory = false
            }
        }
    }
```

dans `if (d.isGroup) {`, après `SectionFooter(ConversationKind.visibilityHelp(isPublic))` :

```kotlin
                // The AI memory: admins switch it, every member opens it while it is on; hidden with an older server.
                val memoryOn = d.conversation.aiMemoryEnabled
                if (memoryOn != null && (d.canEditGroup || memoryOn)) {
                    SectionHeader(AiMemoryText.TITLE)
                    if (d.canEditGroup) {
                        Row(
                            Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).padding(horizontal = Spacing.l),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                        ) {
                            Text(AiMemoryText.TITLE, Modifier.weight(1f))
                            Switch(memoryOn, { on -> if (on) askingBackfill = true else confirmingMemoryOff = true },
                                Modifier.testTag("groupInfo.aiMemory"), enabled = !savingMemory)
                        }
                    }
                    if (memoryOn) NavRow(AiMemoryText.ROW, tag = "groupInfo.aiMemory.open", onClick = onAiMemory)
                    if (d.canEditGroup) SectionFooter(AiMemoryText.HELP)
                }
```

et, avec les autres `AlertDialog` :

```kotlin
    if (askingBackfill) {
        AlertDialog(
            { askingBackfill = false },
            confirmButton = {
                TextButton({ askingBackfill = false; setAiMemory(true, true) }, Modifier.testTag("aiMemory.readHistory")) { Text(AiMemoryText.READ_HISTORY) }
            },
            dismissButton = {
                Row {
                    TextButton({ askingBackfill = false }) { Text(AiMemoryText.CANCEL) }
                    TextButton({ askingBackfill = false; setAiMemory(true, false) }, Modifier.testTag("aiMemory.startNow")) { Text(AiMemoryText.START_NOW) }
                }
            },
            title = { Text(AiMemoryText.BACKFILL_QUESTION) },
        )
    }
    if (confirmingMemoryOff) {
        AlertDialog(
            { confirmingMemoryOff = false },
            confirmButton = {
                TextButton({ confirmingMemoryOff = false; setAiMemory(false, false) }) { Text(AiMemoryText.DISABLE_CONFIRM, color = palette.failure) }
            },
            dismissButton = { TextButton({ confirmingMemoryOff = false }) { Text(AiMemoryText.CANCEL) } },
            title = { Text(AiMemoryText.DISABLE_MESSAGE) },
        )
    }
```

(Importer `com.riento.bije.kit.presentation.AiMemoryText` ; `Row`, `Switch`, `Sizes`, `heightIn` sont déjà importés pour la visibilité.)

`MainScreen.kt` : passer `onAiMemory = { nav.navigate("memory/$id") }` à `ConversationDetailsScreen`, et ajouter

```kotlin
            composable("memory/{id}") { entry ->
                val id = entry.arguments?.getString("id") ?: return@composable
                AiMemoryScreen(live, id) { nav.popBackStack() }
            }
```

(import `com.riento.bije.ui.details.AiMemoryScreen`).

- [ ] **Step 4: Vérifier (CI)**

```bash
git add android
git commit -m "feat(android): AI memory switch and « Ce que l'IA retient »" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
git push
gh pr checks --watch
```

Expected: `android.yml` vert (`:kit:testDebugUnitTest :app:testDebugUnitTest :app:lintDebug`). L'APK de la CI peut être essayé à la main sur un téléphone contre le serveur de test, comme les fonctions Android précédentes.

---

### Task 8: Tableau des fonctionnalités, vérification complète, PR

**Files:**
- Modify: `docs/fonctionnalites.md` (section « IA et stats », date)

- [ ] **Step 1: La ligne du tableau**

Dans `docs/fonctionnalites.md`, section « IA et stats », après la ligne des personnalités (U+00A0 avant `;` et `:`) :

```markdown
| Mémoire de l'IA par groupe : interrupteur admin, « Ce que l'IA retient », « @ia oublie… » | ✅ | ✅ | ✅ | ✅ | ✅ | coupée par défaut ; spec `docs/superpowers/specs/2026-10-15-ai-memory-design.md` |
```

et « Dernière mise à jour : » à la date du jour.

- [ ] **Step 2: Tout vérifier**

Run:
```bash
cd server && TEST_DATABASE_URL=postgres://localhost/postgres cargo test && cargo clippy --all-targets -- -D warnings
cd ../ios/BijeKit && swift test
cd .. && xcodegen generate && xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGNING_ALLOWED=NO build -quiet
xcodebuild -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build -quiet
cd ../web && npm test && npm run check && npm run build && npm run e2e
```
Expected: tout PASS ; Android vert dans la CI (`gh pr checks`).

- [ ] **Step 3: Commit et PR**

```bash
git add docs/fonctionnalites.md
git commit -m "docs: AI memory in the feature table" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
git push
gh pr create --base develop --title "AI memory per group: iPhone, Mac, web, Android (plan 2/2)" --body-file <fichier du corps de la PR>
```

(Si une PR brouillon a été ouverte à la tâche 6, la passer en prête avec `gh pr ready` et mettre à jour son corps avec `gh pr edit --body-file …`.)

Corps de la PR : liens vers le spec et les deux plans ; ce qui change par client ; les règles tranchées dans ce plan (liste vide, dates relatives, bouton « Annuler » du rattrapage) ; résultats des essais à la main (iPhone, web, APK) ; la note de mise en service `AI_NUM_CTX=32768` du plan 1 (à faire à la sortie, pas dans cette PR) ; une phrase BIJE inventée pour la fonctionnalité ; et à la fin :

```
🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd
```

Ne pas fusionner : attendre la demande explicite de Justin pour cette PR.

---

## Self-review (fait en écrivant ce plan)

- **Couverture du spec, partie « Clients »** : interrupteur réservé aux admins avec son aide (tâches 3, 5, 7) ; question de rattrapage et ses deux choix (idem) ; confirmation avant d'oublier (idem) ; ligne « Ce que l'IA retient » pour tous quand c'est allumé (idem) ; sections, sous-titre par personne, sections vides cachées (tâches 2, 4, 6) ; date relative (idem) ; progression du rattrapage (idem) ; pied de liste « @ia oublie… » (idem) ; aucun bouton de modification (aucune action dans les écrans) ; serveur trop ancien (tâches 1, 2, 4, 6) ; web dans le panneau d'infos existant (tâche 5) ; rechargement sur `ai_memory.changed` (tâches 1, 4, 6) ; `docs/fonctionnalites.md` (tâche 8).
- **Tranché ici** : texte de liste vide ; règle des dates relatives ; bouton « Annuler » en plus des deux choix du rattrapage ; Mac en feuille plutôt que poussé ; l'événement ne touche pas la base locale.
- **Types** : `AiMemoryResponse`, `AiMemoryBackfill`, `AiMemoryPerson`, `AiMemoryItem`, `AiMemorySection`, `AiMemoryGroup`, `AiMemoryLayout.sections`, `AiMemoryText` ont les mêmes noms en Swift et en Kotlin ; côté web : `AiMemory`, `AiMemoryItem`, `memorySections`, `AI_MEMORY`.

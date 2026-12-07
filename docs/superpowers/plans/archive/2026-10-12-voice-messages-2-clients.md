# Messages vocaux, plan 2 : les quatre clients — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Enregistrer, envoyer, écouter et lire (transcription, résumé) les messages vocaux sur l'iPhone, le Mac, le web et Android, contre l'API livrée par le plan 1 (#14).

**Architecture:** Chaque client reçoit le même modèle (`voice` dans le message, une colonne de plus dans la base locale, un aperçu « 🎤 Message vocal (0:42) »), la même logique pure (durée, envoi possible, état de la transcription) testée sans interface, et un envoi qui suit la file des photos (upload `purpose=voice` puis `POST /messages` `kind=voice`, `client_id`, relance hors ligne). L'interface ajoute un enregistreur dans la barre de saisie (micro à la place d'« Envoyer » quand le champ est vide) et un lecteur dans la bulle, un seul à la fois par conversation. La transcription arrive par le `message.updated` déjà appliqué par chaque client : rien de spécial à brancher.

**Tech Stack:** Swift (SwiftUI, AVFoundation, GRDB, XCTest, XcodeGen), Svelte 5 + TypeScript (Vitest, Playwright, `MediaRecorder`, `<audio>`), Kotlin (Compose, `MediaRecorder`, Media3 ExoPlayer 1.11.1, SQLiteOpenHelper, Robolectric).

**Spec:** `docs/superpowers/specs/2026-10-12-voice-messages-design.md` (sections « Ce que voient les utilisateurs », « Clients », « Tests »). Le plan 1 (serveur et tour) est la source de l'API ; ce plan ne touche ni `server/` ni `contract/`.

## Global Constraints

- **Avant de commencer** : le plan 1 est fusionné dans `develop` (le serveur accepte `purpose=voice`, `kind=voice`, renvoie `voice` et `duration_ms`). Travailler dans un worktree à soi, jamais dans le dossier principal :
  ```bash
  cd ~/code/bijsender && git fetch -q origin
  git worktree add -b feat/voice-clients .claude/worktrees/voice-clients origin/develop
  cd .claude/worktrees/voice-clients
  ls contract/fixtures | grep -i voice
  ```
  On attend `server/tests/fixtures/voice-2s.m4a`, `voice_message_pending.json`, `voice_message.json`, `upload_voice.json`. **Si le plan 1 les a nommés autrement**, utiliser ses noms partout où ce plan les cite (tâches 1, 4, 6, 7). Si `voice.m4a` est dans `server/tests/fixtures/`, même chose pour son chemin.
- API (spec, plan 1) : `MessageDto.voice = {duration_ms, status: "pending"|"done"|"failed", transcript, summary, audio_expired}`, `null` pour les autres types. `POST /media` multipart, champ `purpose=voice`, fichier `voice.m4a` en `audio/mp4` : réponse habituelle plus `duration_ms` (`width` = `height` = 0). `POST /conversations/{id}/messages` avec `kind: "voice"`, `media_id`, `body: ""`. `GET /media/{id}` gère `Range` et répond `410` quand l'audio a expiré. `PATCH` d'un vocal : `400 not_editable`. La transcription arrive par `message.updated`, `edited_at` inchangé.
- Format enregistré : AAC dans un MP4, extension `.m4a`, `audio/mp4`, **mono, 44,1 kHz, 48 kbit/s**.
- Durée : arrêt automatique à **300 000 ms** (5:00), l'enregistrement passe alors en réécoute ; un vocal de **moins de 1 000 ms** n'est pas envoyé (abandonné sans message).
- Durée affichée : `m:ss`, arrondie à la seconde la plus proche (`42 499 ms` → `0:42`, `42 500 ms` → `0:43`). Même fonction partout : Swift `Voice.duration(ms:)`, TypeScript `formatDuration`, Kotlin `Voice.duration`.
- Textes affichés (exacts) :
  - aperçu, citation, notification locale : `🎤 Message vocal (0:42)` ; sans durée connue : `🎤 Message vocal` ;
  - transcription : `Transcription…`, `Transcription indisponible`, `(aucune parole détectée)`, `✨ Résumé : {résumé}`, liens `Voir la transcription` / `Masquer la transcription` ;
  - audio expiré : `Audio expiré` (le lecteur disparaît, la transcription entière s'affiche, jamais le résumé) ;
  - VoiceOver / TalkBack de la bulle : `Message vocal, 0:42. Transcription : …`, `Message vocal, 1:35. Résumé : …`, `Message vocal, 0:42, audio expiré. Transcription : …`, sinon `Message vocal, 0:42. Transcription…` (ou l'autre ligne d'état) ;
  - boutons : `Enregistrer un vocal` (micro), `Supprimer`, `Pause`, `Écouter`, `Envoyer` (web : `Envoyer le vocal`), `Écouter le vocal` (bulle) ;
  - micro refusé : titre `Accès au micro refusé` ; iPhone `Pour enregistrer un vocal, autorise Bije à utiliser le micro dans Réglages > Bije > Micro.` (bouton `Ouvrir les Réglages`) ; Mac `Pour enregistrer un vocal, autorise Bije à utiliser le micro dans Réglages Système > Confidentialité et sécurité > Micro.` (bouton `Ouvrir les Réglages Système`) ; Android `Pour enregistrer un vocal, autorise Bije à utiliser le micro dans Paramètres > Applications > Bije > Autorisations.` (bouton `Ouvrir les paramètres`) ; web `Le micro est bloqué pour Bije. Autorise-le dans les réglages du site (icône à gauche de l'adresse), puis réessaie.` ;
  - web sans `audio/mp4` : `Ton navigateur ne sait pas enregistrer de vocal. Chrome, Edge et Safari le savent.` (infobulle à l'emplacement du micro) ;
  - erreurs : `Impossible de lancer l'enregistrement.`, `Impossible de lire ce vocal.` ;
  - `NSMicrophoneUsageDescription` : `Bije utilise le micro pour enregistrer les messages vocaux que tu envoies.`
- Comportement commun : un seul vocal joue à la fois ; quitter (ou changer de) conversation arrête la lecture **et abandonne un enregistrement non envoyé** ; démarrer un enregistrement arrête la lecture. Un vocal se cite, reçoit des réactions, se supprime ; il n'a ni « Modifier » ni « Copier » (corps vide, règles de menu existantes).
- Base locale : iPhone/Mac migration GRDB `v8-voice` (colonne `messages.voice`, JSON) ; Android `Db.VERSION = 4` (même colonne). Les deux remettent le curseur à zéro (prochaine synchro = snapshot), comme `v7-group-about`.
- Vérifications :
  - BijeKit : `cd ios/BijeKit && swift test`
  - iPhone/Mac : `cd ios && xcodegen generate && xcodebuild build -project Bije.xcodeproj -scheme Bije -destination 'generic/platform=iOS Simulator' && xcodebuild build -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS'` ; tests UI iPhone : `xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/<Classe>`
  - web : `cd web && npm test && npm run check`, puis `cd server && cargo build && cd ../web && npm run build && npm run e2e` (Postgres local lancé)
  - Android : **pas de Java sur ce Mac**, la vérification se fait par la CI seulement (`.github/workflows/android.yml` : `:kit:testDebugUnitTest :app:testDebugUnitTest :app:assembleDebug :app:lintDebug`). Elle tourne sur les PR vers `develop` : la tâche 7 ouvre une PR brouillon, chaque tâche Android pousse puis attend `gh run watch <id> --exit-status`. Ne **jamais** lancer `gh workflow run android.yml` (un `workflow_dispatch` publie une pré-version signée).
- **Tests UI Mac** : ils prennent la souris et le clavier. Ne pas les lancer sans l'accord de l'utilisateur.
- Code, identifiants, commentaires, commits en anglais ; docs et textes affichés en français (espace insécable U+00A0 avant `:` `;` `?` `!` dans `docs/fonctionnalites.md`). Chaque commit se termine par :
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd
  ```

## Review Focus

- **Un toucher sur le micro puis « Envoyer » tout de suite** (moins d'une seconde) : rien n'est envoyé, la barre revient au champ vide (tests : `testSendableFromOneSecond` tâche 1, `a take under a second is dropped` tâche 4, `sendableFromOneSecond` tâche 7).
- **La transcription arrive pendant que la bulle est à l'écran** : la bulle passe de « Transcription… » au texte sans rechargement, et n'affiche pas « modifié » (tests : `testUpdatedEventBringsTheTranscript` tâche 1, `message.updated brings the transcript` tâche 4, `updatedEventBringsTheTranscript` tâche 7, parcours Playwright tâche 6).
- **App déjà installée qui se met à jour** alors que des vocaux existent déjà sur le serveur : la base gagne la colonne et la prochaine synchro est un snapshot, sinon ces vocaux restent sans durée ni transcription (tests de migration tâches 1 et 7).
- **Audio expiré** (`audio_expired`, ou `410` appris en lisant) : « Audio expiré », transcription entière même quand un résumé existe (tests : `testTranscriptStates` tâche 1, `testExpiredAnswerIsReported` tâche 3, `transcriptState` tâche 4, `expiredShowsTheWholeTranscript` tâche 9).
- **Vocal enregistré hors ligne** : il reste en attente, l'audio est envoyé une seule fois au retour du réseau même si le `POST /messages` échoue après l'upload (tests : `testUploadedVoiceIsNotReuploaded` tâche 1, `a voice is uploaded once` tâche 4, `uploadedVoiceIsNotReuploaded` tâche 7).

---

### Task 1: BijeKit : modèle, base, envoi, textes

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift` (`VoiceDTO` nouveau ; `MessageDTO.voice` ; `UploadResponse.durationMs`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Records.swift` (`MessageRecord.voice`, `OutboxRecord.hasUpload`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Schema.swift` (migration `v8-voice` après `v7-group-about`)
- Modify: `ios/BijeKit/Sources/BijeKit/Models/Requests.swift` (`MediaPurpose.voice`, `fileName`, `mimeType` ; commentaire de `SendMessageRequest.kind`)
- Modify: `ios/BijeKit/Sources/BijeKit/Network/Multipart.swift`, `Network/HTTPAPIClient.swift` (`uploadMedia`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Store+Outbox.swift` (`enqueueVoice`), `Sync/Outbox.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Session/LiveSession+Actions.swift` (`sendVoice`, après `sendPhoto`)
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/Voice.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Queries.swift` (`previewText`, appels l. ~236 et ~282)
- Modify: `ios/BijeKit/Sources/BijeKit/Presentation/MessageText.swift`, `LocalAlert.swift`, `ReactionStats.swift`
- Create: `ios/BijeKit/Tests/BijeKitTests/VoiceTests.swift`
- Modify: `ios/BijeKit/Tests/BijeKitTests/SchemaMigrationTests.swift`, `HTTPAPIClientTests.swift` (`testMultipartBody` : `jpeg:` → `file:`)

**Interfaces:**
- Produces:
  - `VoiceDTO(durationMs: Int, status: String = "pending", transcript: String? = nil, summary: String? = nil, audioExpired: Bool = false)`, `Codable, Equatable, Sendable` ; `MessageDTO.voice: VoiceDTO?` (init : `voice: VoiceDTO? = nil` en dernier) ; `MessageRecord.voice: VoiceDTO?` ; `UploadResponse.durationMs: Int?` (init : `durationMs: Int? = nil` en dernier).
  - `MediaPurpose.voice` ; `MultipartBody(file: Data, purpose: MediaPurpose, boundary:)` (remplace `init(jpeg:…)`).
  - `Store.enqueueVoice(conversationId:audio:durationMs:replyToId:authorId:now:) throws -> String` ; `OutboxRecord.hasUpload: Bool`.
  - `LiveSession.sendVoice(_ audio: Data, durationMs: Int, in conversationId: String, replyTo replyToId: String?) throws`.
  - `Voice.maxMs = 300_000`, `Voice.minMs = 1_000`, `Voice.isSendable(durationMs:) -> Bool`, `Voice.duration(ms:) -> String`, `Voice.preview(durationMs: Int?) -> String`, `Voice.transcript(_ voice: VoiceDTO?, expired: Bool = false) -> VoiceTranscript`, `Voice.spoken(_ voice: VoiceDTO?, expired: Bool = false) -> String`.
  - `enum VoiceTranscript: Equatable, Sendable { case pending, unavailable, noSpeech, text(String), summary(String, full: String) ; var line: String }`.
  - `Queries.previewText(kind:body:deleted:voiceDurationMs: Int? = nil)` ; `MessageText.accessibilityLabel(…, receipt:, voice: VoiceDTO? = nil, calendar:)`.

- [ ] **Step 1: Écrire les tests (ils échouent)**

`ios/BijeKit/Tests/BijeKitTests/VoiceTests.swift` :

```swift
import GRDB
import XCTest
@testable import BijeKit

/// Voice messages (#14) in BijeKit: wire shape, local base, outbox, texts.
final class VoiceTests: XCTestCase {
    // MARK: Texts

    func testDurationRoundsToTheSecond() {
        XCTAssertEqual(Voice.duration(ms: 0), "0:00")
        XCTAssertEqual(Voice.duration(ms: 42_000), "0:42")
        XCTAssertEqual(Voice.duration(ms: 42_499), "0:42")
        XCTAssertEqual(Voice.duration(ms: 42_500), "0:43")
        XCTAssertEqual(Voice.duration(ms: 95_000), "1:35")
        XCTAssertEqual(Voice.duration(ms: 300_000), "5:00")
        XCTAssertEqual(Voice.duration(ms: -600), "0:00")
    }

    func testSendableFromOneSecond() {
        XCTAssertFalse(Voice.isSendable(durationMs: 0))
        XCTAssertFalse(Voice.isSendable(durationMs: 999))
        XCTAssertTrue(Voice.isSendable(durationMs: 1_000))
        XCTAssertEqual(Voice.maxMs, 300_000)
    }

    func testPreviews() {
        XCTAssertEqual(Voice.preview(durationMs: 42_000), "🎤 Message vocal (0:42)")
        XCTAssertEqual(Voice.preview(durationMs: nil), "🎤 Message vocal")
        XCTAssertEqual(Queries.previewText(kind: "voice", body: "", deleted: false, voiceDurationMs: 42_000),
                       "🎤 Message vocal (0:42)")
        XCTAssertEqual(Queries.previewText(kind: "voice", body: "", deleted: true, voiceDurationMs: 42_000),
                       "Message supprimé")
        XCTAssertEqual(ReactionStats.starText(kind: "voice", body: ""), "🎤 Message vocal")
    }

    func testTranscriptStates() {
        XCTAssertEqual(Voice.transcript(nil), .pending)
        XCTAssertEqual(Voice.transcript(VoiceDTO(durationMs: 5_000)), .pending)
        XCTAssertEqual(Voice.transcript(VoiceDTO(durationMs: 5_000, status: "failed")), .unavailable)
        XCTAssertEqual(Voice.transcript(VoiceDTO(durationMs: 5_000, status: "done", transcript: " \n")), .noSpeech)
        XCTAssertEqual(Voice.transcript(VoiceDTO(durationMs: 5_000, status: "done", transcript: "Salut")), .text("Salut"))
        let long = VoiceDTO(durationMs: 95_000, status: "done", transcript: "Tout le texte", summary: "En bref")
        XCTAssertEqual(Voice.transcript(long), .summary("En bref", full: "Tout le texte"))
        // The summary failed alone: the whole transcript.
        XCTAssertEqual(Voice.transcript(VoiceDTO(durationMs: 95_000, status: "done", transcript: "Tout le texte")),
                       .text("Tout le texte"))
        // Expired audio, from the server or learnt from a 410: the whole transcript, never the summary.
        var expired = long
        expired.audioExpired = true
        XCTAssertEqual(Voice.transcript(expired), .text("Tout le texte"))
        XCTAssertEqual(Voice.transcript(long, expired: true), .text("Tout le texte"))
        XCTAssertEqual(VoiceTranscript.pending.line, "Transcription…")
        XCTAssertEqual(VoiceTranscript.unavailable.line, "Transcription indisponible")
        XCTAssertEqual(VoiceTranscript.noSpeech.line, "(aucune parole détectée)")
        XCTAssertEqual(Voice.transcript(long).line, "✨ Résumé : En bref")
    }

    func testSpokenLabels() {
        XCTAssertEqual(Voice.spoken(VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut")),
                       "Message vocal, 0:42. Transcription : Salut")
        XCTAssertEqual(Voice.spoken(VoiceDTO(durationMs: 95_000, status: "done", transcript: "Tout", summary: "Bref")),
                       "Message vocal, 1:35. Résumé : Bref")
        XCTAssertEqual(Voice.spoken(VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut", audioExpired: true)),
                       "Message vocal, 0:42, audio expiré. Transcription : Salut")
        XCTAssertEqual(Voice.spoken(VoiceDTO(durationMs: 3_000, status: "failed")),
                       "Message vocal, 0:03. Transcription indisponible")
        XCTAssertEqual(MessageText.accessibilityLabel(
            authorName: "Léa", isMine: false, date: Make.t0, kind: "voice", body: "", deleted: false, status: .sent,
            voice: VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut")).hasSuffix(" : Message vocal, 0:42. Transcription : Salut"), true)
    }

    func testLocalAlertBody() {
        var message = Make.message("v1", in: "g", seq: 1, body: "", createdAt: Make.t0)
        message.kind = "voice"
        message.voice = VoiceDTO(durationMs: 42_000)
        let content = LocalAlert.content(for: message, me: Make.me, myName: "Moi", memberNames: ["Tom"], authorName: "Tom",
                                         authorIsHuman: true,
                                         conversation: LocalAlert.Conversation(kind: "direct", title: nil, mutedUntil: nil),
                                         now: Make.t0.addingTimeInterval(5))
        XCTAssertEqual(content?.body, "🎤 Message vocal (0:42)")
    }

    // MARK: Wire

    func testMessageDecodesVoiceAndOlderShapes() throws {
        let json = #"{"id":"m","conversation_id":"g","seq":1,"author_id":"tom","kind":"voice","body":"","media_id":"a","reply_to_id":null,"client_id":null,"created_at":"2026-10-12T10:00:00Z","edited_at":null,"deleted_at":null,"voice":{"duration_ms":42000,"status":"done","transcript":"Salut","summary":null,"audio_expired":false}}"#
        let dto = try BijeJSON.decoder().decode(MessageDTO.self, from: Data(json.utf8))
        XCTAssertEqual(dto.voice, VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut"))
        // A server that omits audio_expired: false.
        let short = #"{"duration_ms":1000,"status":"pending"}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(VoiceDTO.self, from: Data(short.utf8)).audioExpired, false)
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "message").voice)
    }

    func testContractFixtures() throws {
        let pending = try Fixture.decode(MessageDTO.self, "voice_message_pending")
        XCTAssertEqual(pending.kind, "voice")
        XCTAssertEqual(pending.voice?.status, "pending")
        let done = try Fixture.decode(MessageDTO.self, "voice_message")
        XCTAssertEqual(done.voice?.status, "done")
        XCTAssertNotNil(done.voice?.transcript)
        XCTAssertNotNil(try Fixture.decode(UploadResponse.self, "upload_voice").durationMs)
    }

    func testMultipartForVoice() {
        let body = MultipartBody(file: Data([0, 1]), purpose: .voice, boundary: "XYZ")
        let text = String(decoding: body.data, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"purpose\"\r\n\r\nvoice\r\n"))
        XCTAssertTrue(text.contains("filename=\"voice.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n"))
    }

    // MARK: Store and outbox

    func testVoiceSurvivesTheStore() throws {
        let store = try Store.inMemory()
        var message = Make.message("v1", in: "g", seq: 1, body: "")
        message.kind = "voice"
        message.voice = VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut", summary: nil)
        try store.applySnapshot(Make.snapshot(messages: [message]), cursor: 1)
        let row = try store.reader.read { db in try MessageRecord.fetchOne(db, key: "v1") }
        XCTAssertEqual(row?.voice, message.voice)
        let preview = try store.reader.read { db in try Queries.conversationList(db, me: Make.me) }.first?.preview?.text
        XCTAssertEqual(preview, "🎤 Message vocal (0:42)")
    }

    func testUpdatedEventBringsTheTranscript() throws {
        let store = try Store.inMemory()
        var message = Make.message("v1", in: "g", seq: 1, body: "")
        message.kind = "voice"
        message.voice = VoiceDTO(durationMs: 42_000)
        try store.applySnapshot(Make.snapshot(messages: [message]), cursor: 10)
        message.voice = VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut")
        XCTAssertEqual(try store.apply(events: [Make.event(11, .messageUpdated(message), conversation: "g")],
                                       cursor: 11, me: Make.me), .applied)
        let row = try XCTUnwrap(try store.reader.read { db in try MessageRecord.fetchOne(db, key: "v1") })
        XCTAssertEqual(Voice.transcript(row.voice), .text("Salut"))
        XCTAssertNil(row.editedAt, "a transcript is not an edit")
    }

    func testVoiceIsUploadedAsVoiceThenSent() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        let clientId = try store.enqueueVoice(conversationId: "g", audio: Data([1, 2, 3]), durationMs: 4_200,
                                              replyToId: nil, authorId: Make.me)
        let pending = try XCTUnwrap(try store.reader.read { db in try MessageRecord.fetchOne(db, key: MessageRecord.localId(clientId: clientId)) })
        XCTAssertEqual(pending.kind, "voice")
        XCTAssertEqual(pending.voice?.durationMs, 4_200, "the pending bubble shows its length at once")
        let api = FakeAPIClient()
        api.uploadHandler = { data, purpose in
            XCTAssertEqual(purpose, .voice)
            XCTAssertEqual(data, Data([1, 2, 3]))
            return UploadResponse(id: "a1", width: 0, height: 0, size: 3, mime: "audio/mp4", durationMs: 4_180)
        }
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind,
                       body: request.body ?? "", mediaId: request.mediaId, clientId: request.clientId, createdAt: Make.t0,
                       voice: VoiceDTO(durationMs: 4_180))
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.sentRequests.first?.kind, "voice")
        XCTAssertEqual(api.sentRequests.first?.mediaId, "a1")
        XCTAssertEqual(api.sentRequests.first?.body, "")
        let sent = try XCTUnwrap(try store.reader.read { db in try MessageRecord.fetchOne(db, key: "s1") })
        XCTAssertEqual(sent.status, .sent)
        XCTAssertEqual(sent.voice?.durationMs, 4_180)
    }

    func testUploadedVoiceIsNotReuploaded() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        try store.enqueueVoice(conversationId: "g", audio: Data([1]), durationMs: 2_000, replyToId: nil, authorId: Make.me)
        let api = FakeAPIClient()
        api.uploadHandler = { _, _ in UploadResponse(id: "a1", width: 0, height: 0, size: 1, mime: "audio/mp4", durationMs: 2_000) }
        api.sendHandler = { _, _ in throw APIError.transport(.notConnectedToInternet) }
        await Outbox(api: api, store: store).flush()
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind, body: "",
                       mediaId: request.mediaId, clientId: request.clientId, createdAt: Make.t0)
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("upload") }.count, 1)
        XCTAssertEqual(api.sentRequests.last?.mediaId, "a1")
    }
}
```

Dans `SchemaMigrationTests.swift`, ajouter :

```swift
    /// Voice messages may already be on the server: an updated app must resync them with their voice data.
    func testVoiceMigrationAddsColumnAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v7-group-about")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "messages").map(\.name).contains("voice"))
        }
    }
```

Dans `HTTPAPIClientTests.swift`, `testMultipartBody` : remplacer `MultipartBody(jpeg:` par `MultipartBody(file:` (le reste du test ne change pas : `.avatar` garde `photo.jpg` et `image/jpeg`).

Run: `cd ios/BijeKit && swift test --filter "VoiceTests|SchemaMigrationTests|HTTPAPIClientTests"`
Expected: FAIL (compilation : `VoiceDTO`, `Voice`, `enqueueVoice`… inconnus).

- [ ] **Step 2: Modèle**

1. `DTOs.swift`, avant `MessageDTO` :
   ```swift
   /// A voice message's length and transcript (#14); nil on other kinds and from older servers.
   public struct VoiceDTO: Codable, Equatable, Sendable {
       public var durationMs: Int
       /// "pending" | "done" | "failed"
       public var status: String
       /// nil until done; "" when no speech was detected.
       public var transcript: String?
       /// Only past a minute, and only when the AI could make one.
       public var summary: String?
       /// The server deleted the audio file (retention): the player gives way to « Audio expiré ».
       public var audioExpired: Bool

       public init(durationMs: Int, status: String = "pending", transcript: String? = nil, summary: String? = nil,
                   audioExpired: Bool = false) {
           self.durationMs = durationMs
           self.status = status
           self.transcript = transcript
           self.summary = summary
           self.audioExpired = audioExpired
       }

       public init(from decoder: Decoder) throws {
           let c = try decoder.container(keyedBy: CodingKeys.self)
           durationMs = try c.decode(Int.self, forKey: .durationMs)
           status = try c.decode(String.self, forKey: .status)
           transcript = try c.decodeIfPresent(String.self, forKey: .transcript)
           summary = try c.decodeIfPresent(String.self, forKey: .summary)
           audioExpired = try c.decodeIfPresent(Bool.self, forKey: .audioExpired) ?? false
       }
   }
   ```
   Dans `MessageDTO` : commentaire de `kind` → `// "text" | "image" | "system" | "voice"` ; propriété en dernier `public var voice: VoiceDTO?` ; paramètre d'init `voice: VoiceDTO? = nil` en dernier, assigné.
   Dans `UploadResponse` : `/// Voice uploads only (#14): the length the server read in the file.` `public var durationMs: Int?` ; paramètre d'init `durationMs: Int? = nil` en dernier.
2. `Records.swift`, `MessageRecord` : propriété `/// Voice messages only (#14), stored as JSON.` `public var voice: VoiceDTO?` après `localOrder` ; dans `init(_ dto:localOrder:)` : `voice = dto.voice` ; `init(pendingClientId:…)` gagne `voice: VoiceDTO? = nil` en dernier paramètre, assigné (`self.voice = voice`). `OutboxRecord` gagne :
   ```swift
       /// Photos and voice messages upload their bytes (`imageData`, whatever the kind) before the send.
       public var hasUpload: Bool { kind == "image" || kind == "voice" }
   ```
3. `Schema.swift`, après `v7-group-about` :
   ```swift
           migrator.registerMigration("v8-voice") { db in
               try db.alter(table: "messages") { t in
                   t.add(column: "voice", .text)               // VoiceDTO as JSON, NULL for other kinds
               }
               // Same reason as v5: voice messages synced by an older app have no voice data.
               try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
           }
   ```
   Modifier aussi le commentaire de la colonne `outbox.kind` (`// text | image | voice`) et de `imageData` (`// bytes to upload (JPEG, or m4a for a voice) until uploaded`).
4. `Requests.swift` : `MediaPurpose` gagne `case voice`, puis :
   ```swift
   extension MediaPurpose {
       /// The `file` part of `POST /media`: a JPEG, or the m4a of a voice message (#14).
       var fileName: String { self == .voice ? "voice.m4a" : "photo.jpg" }
       var mimeType: String { self == .voice ? "audio/mp4" : "image/jpeg" }
   }
   ```
   Commentaire de `SendMessageRequest.kind` → `// "text" | "image" | "voice"`.
5. `Multipart.swift` : `public init(file: Data, purpose: MediaPurpose, boundary: String = "bije-\(UUID().uuidString.lowercased())")` ; les deux lignes du fichier deviennent `line("Content-Disposition: form-data; name=\"file\"; filename=\"\(purpose.fileName)\"")` et `line("Content-Type: \(purpose.mimeType)")` ; `body.append(file)`.
6. `HTTPAPIClient.swift`, `uploadMedia` : `let multipart = MultipartBody(file: jpeg, purpose: purpose)`.

- [ ] **Step 3: File d'envoi et session**

1. `Store+Outbox.swift` :
   ```swift
       /// Optimistic voice send (#14). The m4a waits in the outbox (`imageData`) until the upload
       /// succeeds; the pending bubble already shows `durationMs`.
       @discardableResult
       public func enqueueVoice(conversationId: String, audio: Data, durationMs: Int, replyToId: String?,
                                authorId: String, now: Date = Date()) throws -> String {
           try enqueue(conversationId: conversationId, kind: "voice", body: "", imageData: audio,
                       replyToId: replyToId, authorId: authorId, now: now, voice: VoiceDTO(durationMs: durationMs))
       }
   ```
   `enqueue` gagne `voice: VoiceDTO? = nil` en dernier paramètre et le passe à `MessageRecord(pendingClientId:…, voice: voice)`.
2. `Outbox.swift`, dans `drain()` : remplacer `if item.kind == "image", mediaId == nil {` par `if item.hasUpload, mediaId == nil {`, renommer `jpeg` en `bytes`, et l'appel :
   ```swift
                       let purpose: MediaPurpose = item.kind == "voice" ? .voice : .message
                       let upload = try await api.uploadMedia(bytes, purpose: purpose) { progress(clientId, $0) }
   ```
   Les trois `if item.kind == "image" { onProgress(item.clientId, nil) }` deviennent `if item.hasUpload { … }`.
3. `LiveSession+Actions.swift`, après `sendPhoto` :
   ```swift
       /// A recorded voice message (#14), m4a AAC, at least `Voice.minMs` long: queued like a photo.
       public func sendVoice(_ audio: Data, durationMs: Int, in conversationId: String, replyTo replyToId: String?) throws {
           try store.enqueueVoice(conversationId: conversationId, audio: audio, durationMs: durationMs,
                                  replyToId: replyToId, authorId: me)
           flushOutbox()
       }
   ```

- [ ] **Step 4: Textes**

1. `Presentation/Voice.swift` :
   ```swift
   import Foundation

   /// Rules and texts of voice messages (#14), shared by the composer, the bubble and every preview.
   public enum Voice {
       /// The recording stops by itself at 5:00.
       public static let maxMs = 300_000
       /// Shorter takes are not sent.
       public static let minMs = 1_000

       public static func isSendable(durationMs: Int) -> Bool { durationMs >= minMs }

       /// « 0:42 », « 5:00 »: minutes and seconds, rounded to the nearest second.
       public static func duration(ms: Int) -> String {
           let seconds = max(0, (ms + 500) / 1000)
           return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
       }

       /// List preview, quote, notification: « 🎤 Message vocal (0:42) ».
       public static func preview(durationMs: Int?) -> String {
           guard let durationMs else { return "🎤 Message vocal" }
           return "🎤 Message vocal (\(duration(ms: durationMs)))"
       }

       /// What the bubble shows under the player. `expired`: the app learnt from a 410 that the file is gone.
       public static func transcript(_ voice: VoiceDTO?, expired: Bool = false) -> VoiceTranscript {
           guard let voice else { return .pending }
           switch voice.status {
           case "failed":
               return .unavailable
           case "done":
               let text = (voice.transcript ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
               if text.isEmpty { return .noSpeech }
               let summary = (voice.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
               if summary.isEmpty || expired || voice.audioExpired { return .text(text) }
               return .summary(summary, full: text)
           default:
               return .pending
           }
       }

       /// VoiceOver: « Message vocal, 0:42. Transcription : … ».
       public static func spoken(_ voice: VoiceDTO?, expired: Bool = false) -> String {
           var head = voice.map { "Message vocal, \(duration(ms: $0.durationMs))" } ?? "Message vocal"
           if expired || voice?.audioExpired == true { head += ", audio expiré" }
           switch transcript(voice, expired: expired) {
           case .text(let text): return "\(head). Transcription : \(text)"
           case .summary(let summary, _): return "\(head). Résumé : \(summary)"
           case let other: return "\(head). \(other.line)"
           }
       }
   }

   /// The transcript line of a voice bubble.
   public enum VoiceTranscript: Equatable, Sendable {
       case pending
       case unavailable
       case noSpeech
       case text(String)
       /// Past a minute: the summary first, the whole text behind « Voir la transcription ».
       case summary(String, full: String)

       public var line: String {
           switch self {
           case .pending: "Transcription…"
           case .unavailable: "Transcription indisponible"
           case .noSpeech: "(aucune parole détectée)"
           case .text(let text): text
           case .summary(let summary, _): "✨ Résumé : \(summary)"
           }
       }
   }
   ```
2. `Queries.swift` : `previewText` gagne `voiceDurationMs: Int? = nil` et, juste après la ligne `system`, `if kind == "voice" { return Voice.preview(durationMs: voiceDurationMs) }`. Appels : l. ~236 `previewText(kind: last.kind, body: last.body, deleted: last.isDeleted, voiceDurationMs: last.voice?.durationMs)` ; l. ~282 `…, voiceDurationMs: target.voice?.durationMs)`.
3. `MessageText.swift`, `accessibilityLabel` : paramètre `voice: VoiceDTO? = nil` après `receipt` ; `let content = kind == "voice" && !deleted ? Voice.spoken(voice) : Queries.previewText(kind: kind, body: body, deleted: deleted)`.
4. `LocalAlert.swift` : `if message.kind == "image" { body = "📷 Photo" } else if message.kind == "voice" { body = Voice.preview(durationMs: message.voice?.durationMs) } else if …` (le reste inchangé).
5. `ReactionStats.swift`, `starText` : première ligne `if kind == "voice" { return Voice.preview(durationMs: nil) }` (le message vedette n'a pas sa durée).

- [ ] **Step 5: Vérifier**

Run: `cd ios/BijeKit && swift test`
Expected: PASS (tous, y compris `OutboxTests`, `HTTPAPIClientTests`, `StoreEventsTests`).

- [ ] **Step 6: Commit**

```bash
git add ios/BijeKit
git commit -m "feat(ios): BijeKit models, stores and sends voice messages (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 2: iPhone et Mac : enregistreur, barre de saisie, autorisation du micro

**Files:**
- Modify: `ios/project.yml` (`NSMicrophoneUsageDescription` dans `targets.Bije.info.properties`)
- Modify: `ios/Bije/Bije-macOS.entitlements`, `ios/Bije/Bije-macOS-local.entitlements` (`com.apple.security.device.audio-input` : l'app Mac est sandboxée)
- Create: `ios/Bije/Platform/VoiceRecorder.swift`
- Create: `ios/Bije/Screens/VoiceRecordingBar.swift` (la barre et l'alerte « micro refusé »)
- Modify: `ios/Bije/Screens/ComposerView.swift` (micro à la place d'« Envoyer », barre d'enregistrement)
- Modify: `ios/Bije/Screens/ConversationView.swift` (état, autorisation, envoi, abandon en quittant)
- Create: `ios/BijeUITests/VoiceMessageTests.swift`
- Modify: `ios/BijeUITests/ComposerClearTests.swift` (le bouton « Envoyer » disparaît quand le champ est vide)

**Interfaces:**
- Consumes: `Voice.maxMs`, `Voice.isSendable(durationMs:)`, `Voice.duration(ms:)`, `LiveSession.sendVoice(_:durationMs:in:replyTo:)`, `CameraAccess`, `CameraAccess.step(for:)` (tâche 1 et existant).
- Produces: `@MainActor @Observable final class VoiceRecorder` : `enum Phase { idle, recording, review }`, `phase`, `elapsedMs: Int`, `isListening: Bool`, `start() throws`, `pause()`, `toggleListening()`, `finish() -> (data: Data, durationMs: Int)?`, `discard()`, `static var access: CameraAccess`, `static func requestAccess() async -> Bool` ; `VoiceRecordingBar(phase:elapsedMs:isListening:onDiscard:onPause:onListen:onSend:)` ; `View.microphoneDeniedAlert(_ isPresented: Binding<Bool>)` ; `ComposerView` gagne `recorder: VoiceRecorder? = nil`, `onStartVoice: (() -> Void)? = nil`, `onSendVoice: () -> Void = {}` ; identifiants `composer.mic`, `voice.recording`, `voice.discard`, `voice.pause`, `voice.listen`, `voice.send`, `voice.elapsed`.

- [ ] **Step 1: Test UI (il échoue)**

`ios/BijeUITests/VoiceMessageTests.swift` :

```swift
import XCTest

/// Voice messages (#14) on `PreviewData` fixtures (no server, no microphone): the microphone stands
/// where « Envoyer » is while the field is empty. The bubbles are tested with `-BijeUITestVoice`.
final class VoiceMessageTests: XCTestCase {
    private var app: XCUIApplication!

    func testMicrophoneGivesWayToSend() throws {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        famille.tap()

        let mic = app.buttons["composer.mic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 10), "microphone while the field is empty")
        XCTAssertEqual(mic.label, "Enregistrer un vocal")
        XCTAssertFalse(app.buttons["composer.send"].exists)
        let field = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        field.tap()
        field.typeText("Salut")
        XCTAssertTrue(app.buttons["composer.send"].waitForExistence(timeout: 5), "« Envoyer » once there is text")
        XCTAssertFalse(mic.exists)
        attach("voice-composer")
    }

    private func attach(_ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["BIJE_SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }

    /// The fixture session asks for notification permission on its first foreground.
    private func dismissNotificationPermissionAlert() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard alert.waitForExistence(timeout: 3) else { return }
        for label in ["Autoriser", "Allow"] where alert.buttons[label].exists {
            alert.buttons[label].tap()
            return
        }
    }
}
```

(Copier `dismissNotificationPermissionAlert` tel qu'il est dans `MarkdownPreviewTests.swift` s'il diffère.)

Run: `cd ios && xcodegen generate && xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/VoiceMessageTests`
Expected: FAIL (« microphone while the field is empty »).

- [ ] **Step 2: Autorisations**

`ios/project.yml`, après `NSCameraUsageDescription` :

```yaml
        NSMicrophoneUsageDescription: Bije utilise le micro pour enregistrer les messages vocaux que tu envoies.
```

Dans `Bije-macOS.entitlements` **et** `Bije-macOS-local.entitlements`, après `com.apple.security.network.client` :

```xml
	<key>com.apple.security.device.audio-input</key>
	<true/>
```

- [ ] **Step 3: L'enregistreur**

`ios/Bije/Platform/VoiceRecorder.swift` :

```swift
import AVFoundation
import BijeKit
import Foundation
import Observation

/// Records one voice message at a time (#14): AAC in an .m4a, 44.1 kHz mono 48 kbit/s, stopped by
/// itself at `Voice.maxMs`. « ⏸ » ends the take and keeps it for listening (`review`); « Envoyer »
/// hands its bytes over; « Supprimer » or leaving the conversation drops it.
@MainActor @Observable
final class VoiceRecorder: NSObject {
    enum Phase: Equatable { case idle, recording, review }

    private(set) var phase: Phase = .idle
    /// Time recorded so far, then the take's length once it is over.
    private(set) var elapsedMs = 0
    /// The finished take is playing (« ▶︎ » of the bar).
    private(set) var isListening = false

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var takePlayer: AVAudioPlayer?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var ticker: Timer?

    private static let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 48_000,
    ]

    /// The microphone permission, in the camera's three steps (open, ask, explain).
    static var access: CameraAccess {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .authorized
        case .undetermined: .notDetermined
        default: .denied
        }
    }

    static func requestAccess() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// Needs the permission. Throws when the microphone cannot be opened.
    func start() throws {
        discard()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)
        #endif
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
        let recorder = try AVAudioRecorder(url: url, settings: Self.settings)
        recorder.delegate = self
        guard recorder.record(forDuration: TimeInterval(Voice.maxMs) / 1000) else {
            throw CocoaError(.fileWriteUnknown)
        }
        self.recorder = recorder
        fileURL = url
        elapsedMs = 0
        phase = .recording
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// « ⏸ »: the take ends here and can be listened to.
    func pause() {
        guard phase == .recording else { return }
        recorder?.stop()
        finished()
    }

    /// « ▶︎ » / « ⏸ » once paused: plays the take from its start.
    func toggleListening() {
        guard phase == .review, let fileURL else { return }
        if let takePlayer, takePlayer.isPlaying {
            takePlayer.pause()
            isListening = false
            return
        }
        if takePlayer == nil {
            takePlayer = try? AVAudioPlayer(contentsOf: fileURL)
            takePlayer?.delegate = self
        }
        isListening = takePlayer?.play() ?? false
    }

    /// « Envoyer »: the take's bytes and length, nil when shorter than `Voice.minMs` (it is dropped).
    func finish() -> (data: Data, durationMs: Int)? {
        pause()
        defer { discard() }
        guard let fileURL, let data = try? Data(contentsOf: fileURL), !data.isEmpty,
              Voice.isSendable(durationMs: elapsedMs) else { return nil }
        return (data, elapsedMs)
    }

    /// « Supprimer », leaving the conversation: nothing is kept.
    func discard() {
        ticker?.invalidate()
        ticker = nil
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        takePlayer?.stop()
        takePlayer = nil
        isListening = false
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        fileURL = nil
        elapsedMs = 0
        guard phase != .idle else { return }
        phase = .idle
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func tick() {
        guard phase == .recording, let recorder else { return }
        elapsedMs = min(Voice.maxMs, Int(recorder.currentTime * 1000))
    }

    /// Stopped by « ⏸ », by `finish`, or by itself at 5:00: the file's own length wins.
    private func finished() {
        guard phase == .recording else { return }
        ticker?.invalidate()
        ticker = nil
        if let fileURL, let player = try? AVAudioPlayer(contentsOf: fileURL), player.duration > 0 {
            elapsedMs = min(Voice.maxMs, Int((player.duration * 1000).rounded()))
        }
        phase = .review
    }
}

extension VoiceRecorder: AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    /// 5:00 reached (`record(forDuration:)`), or a stop already handled by `finished()`.
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.isListening = false }
    }
}
```

- [ ] **Step 4: La barre d'enregistrement et l'alerte**

`ios/Bije/Screens/VoiceRecordingBar.swift` :

```swift
import BijeKit
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The composer while a voice message is recorded (#14): « Supprimer », a red dot, the running
/// time, « ⏸ » (then « ▶︎ » to listen to the take) and « Envoyer ».
struct VoiceRecordingBar: View {
    let phase: VoiceRecorder.Phase
    let elapsedMs: Int
    var isListening = false
    let onDiscard: () -> Void
    let onPause: () -> Void
    let onListen: () -> Void
    let onSend: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            button("trash", label: "Supprimer", id: "voice.discard", action: onDiscard)
                .foregroundStyle(Theme.Palette.failure)
            Circle()
                .fill(phase == .recording ? Color.red : Color.secondary)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Text(Voice.duration(ms: elapsedMs))
                .monospacedDigit()
                .accessibilityIdentifier("voice.elapsed")
            Spacer()
            if phase == .recording {
                button("pause.circle", label: "Pause", id: "voice.pause", action: onPause)
            } else {
                button(isListening ? "pause.circle" : "play.circle", label: isListening ? "Pause" : "Écouter",
                       id: "voice.listen", action: onListen)
            }
            Button(action: onSend) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.Palette.primary)
            .accessibilityLabel("Envoyer")
            .accessibilityIdentifier("voice.send")
        }
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.vertical, Theme.Spacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice.recording")
    }

    private func button(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2)
                .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

extension View {
    /// « Accès au micro refusé »: how to allow it, with a button to the system settings.
    func microphoneDeniedAlert(_ isPresented: Binding<Bool>) -> some View {
        alert("Accès au micro refusé", isPresented: isPresented) {
            Button(MicrophoneSettings.buttonTitle) { MicrophoneSettings.open() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(MicrophoneSettings.explanation)
        }
    }
}

private enum MicrophoneSettings {
    #if os(iOS)
    static let buttonTitle = "Ouvrir les Réglages"
    static let explanation = "Pour enregistrer un vocal, autorise Bije à utiliser le micro dans Réglages > Bije > Micro."
    @MainActor static func open() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
    #else
    static let buttonTitle = "Ouvrir les Réglages Système"
    static let explanation = "Pour enregistrer un vocal, autorise Bije à utiliser le micro dans Réglages Système > Confidentialité et sécurité > Micro."
    @MainActor static func open() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }
    #endif
}
```

- [ ] **Step 5: La barre de saisie**

Dans `ComposerView.swift` :

1. Propriétés, après `onFocusChange` :
   ```swift
       /// Voice messages (#14): while a take is under way its bar replaces the field. nil: no microphone.
       var recorder: VoiceRecorder? = nil
       /// The microphone button (shown instead of « Envoyer » while there is nothing to send).
       var onStartVoice: (() -> Void)? = nil
       /// « Envoyer » of the recording bar.
       var onSendVoice: () -> Void = {}
   ```
2. Après `canSend` :
   ```swift
       private var showsMicrophone: Bool { onStartVoice != nil && !isEditing && !canSend }
   ```
3. Dans `body`, remplacer la dernière ligne `field` par :
   ```swift
               if let recorder, recorder.phase != .idle {
                   VoiceRecordingBar(phase: recorder.phase, elapsedMs: recorder.elapsedMs, isListening: recorder.isListening,
                                     onDiscard: { recorder.discard() }, onPause: { recorder.pause() },
                                     onListen: { recorder.toggleListening() }, onSend: onSendVoice)
               } else {
                   field
               }
   ```
4. Dans `field`, remplacer le bloc `Button(action: send) { sendIcon } … .accessibilityIdentifier("composer.send")` par :
   ```swift
               if showsMicrophone {
                   microphoneButton
               } else {
                   Button(action: send) { sendIcon }
                       #if os(macOS)
                       .buttonStyle(.plain)
                       #endif
                       .disabled(!canSend && !isEditing)
                       .accessibilityLabel(isEditing ? "Enregistrer" : "Envoyer")
                       .accessibilityIdentifier("composer.send")
               }
   ```
5. Après `sendIcon` :
   ```swift
       private var microphoneButton: some View {
           Button { onStartVoice?() } label: {
               #if os(macOS)
               Image(systemName: "mic.fill")
                   .font(.system(size: 13, weight: .semibold))
                   .frame(width: Self.macButtonDiameter, height: Self.macButtonDiameter)
                   .background(Self.macFieldFill, in: Circle())
                   .frame(width: Self.macControl, height: Self.macControl)
               #else
               Image(systemName: "mic.fill")
                   .font(.title2)
                   .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
               #endif
           }
           #if os(macOS)
           .buttonStyle(.plain)
           #endif
           .accessibilityLabel("Enregistrer un vocal")
           .accessibilityIdentifier("composer.mic")
       }
   ```

- [ ] **Step 6: L'écran de conversation**

Dans `ConversationView.swift` :

1. État, après `cameraDenied` :
   ```swift
       /// The voice message being recorded (#14); dropped when the screen is left.
       @State private var recorder = VoiceRecorder()
       /// The microphone permission was refused: the alert explains how to allow it.
       @State private var microphoneDenied = false
   ```
2. Appel de `ComposerView` : ajouter, après `onFocusChange: { composerFocused = $0 },` :
   ```swift
                            recorder: editing == nil ? recorder : nil,
                            onStartVoice: editing == nil ? { startVoice() } : nil,
                            onSendVoice: sendVoice,
   ```
3. Dans `screen`, après `.errorAlert($error)` : `.microphoneDeniedAlert($microphoneDenied)`.
4. Dans `observed`, dans le `.onDisappear { … }` existant, ajouter `recorder.discard()` en première ligne, et après lui :
   ```swift
           // The Mac reuses the screen for another conversation: an unsent take stays behind.
           .onChange(of: conversationId) { recorder.discard() }
   ```
5. Actions, après `takePhoto()` :
   ```swift
       /// The microphone: asked on first use, explained once refused (like the camera).
       private func startVoice() {
           switch CameraAccess.step(for: VoiceRecorder.access) {
           case .open:
               beginRecording()
           case .ask:
               Task { if await VoiceRecorder.requestAccess() { beginRecording() } }
           case .explainDenied:
               microphoneDenied = true
           }
       }

       private func beginRecording() {
           do {
               try recorder.start()
           } catch {
               self.error = "Impossible de lancer l'enregistrement."
           }
       }

       /// « Envoyer » of the recording bar. Under a second the take is dropped without a word.
       private func sendVoice() {
           guard let take = recorder.finish(), let target = displayedConversationId() else { return }
           let reply = replyTo?.message.id
           replyTo = nil
           do {
               try live.sendVoice(take.data, durationMs: take.durationMs, in: target, replyTo: reply)
               Haptics.send()
               release(.messageSent)
           } catch {
               self.error = UserFacingError.message(for: error)
           }
       }
   ```

- [ ] **Step 7: Adapter `ComposerClearTests`**

Dans les deux tests, après un envoi le champ est vide : « Envoyer » laisse la place au micro. Remplacer chaque
`XCTAssertFalse(send.isEnabled, …)` par :

```swift
            XCTAssertTrue(app.buttons["composer.mic"].waitForExistence(timeout: 2),
                          "the microphone replaces « Envoyer » once the composer is empty (after \"\(text)\")")
```

(dans le second test, la variable du tour s'appelle `word` : adapter le message.) `send.tap()` reste valable : après `typeText` le bouton est là.

- [ ] **Step 8: Vérifier**

Run: `cd ios && xcodegen generate && xcodebuild build -project Bije.xcodeproj -scheme Bije -destination 'generic/platform=iOS Simulator' && xcodebuild build -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS'`
Expected: `** BUILD SUCCEEDED **` deux fois.

Run: `xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/VoiceMessageTests -only-testing:BijeUITests/ComposerClearTests`
Expected: PASS.

À la main (simulateur iPhone, serveur local `cd server && cargo run` avec `WHISPER_URL` vide) : toucher le micro, accepter l'autorisation, parler 3 s, « ⏸ », « ▶︎ » réécoute, « Envoyer » : une bulle vocale en attente puis envoyée (« Transcription… » puis « Transcription indisponible » sans Whisper). Micro puis « Envoyer » tout de suite : rien n'est envoyé. Refuser l'autorisation (Réglages > Bije > Micro) puis toucher le micro : l'alerte. Mac : `xcodebuild build -scheme BijeMac` puis lancer l'app depuis Xcode, même parcours (l'autorisation du système apparaît une fois).

- [ ] **Step 9: Commit**

```bash
git add ios/project.yml ios/Bije ios/BijeUITests
git commit -m "feat(ios): record and send voice messages from the composer (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 3: iPhone et Mac : lecteur dans la bulle, transcription, données de test

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Media/VoiceAudio.swift`
- Create: `ios/BijeKit/Tests/BijeKitTests/VoiceAudioTests.swift`
- Create: `ios/Bije/Platform/VoicePlayer.swift`
- Create: `ios/Bije/Design/VoiceMessageView.swift`
- Modify: `ios/Bije/Design/MessageBubble.swift` (`content`, `accessibilityLabel`, `accessibilityActionButtons`)
- Modify: `ios/Bije/Screens/ConversationView.swift` (lecteur partagé, arrêt en quittant, erreurs)
- Modify: `ios/Bije/App/UITestHooks.swift` (`-BijeUITestVoice`)
- Modify: `ios/BijeUITests/VoiceMessageTests.swift` (deuxième test)

**Interfaces:**
- Consumes: `VoiceDTO`, `MessageRecord.voice`, `Voice.transcript(_:expired:)`, `Voice.spoken(_:expired:)`, `Voice.duration(ms:)`, `VoiceTranscript.line` (tâche 1) ; `MediaAuth.url(baseURL:mediaId:thumbnail:)`, `MediaAuth.authorize(_:baseURL:token:)` (existant) ; `VoiceRecorder.phase` (tâche 2).
- Produces: `VoiceAudioError { expired, download }` ; `VoiceAudio.load(mediaId:baseURL:token:cache:session:) async throws -> URL` ; `@MainActor @Observable final class VoicePlayer` : `currentId: String?`, `isPlaying`, `isLoading`, `progress: Double`, `positionMs: Int`, `expired: Set<String>`, `error: String?`, `isBlocked: Bool`, `configure(baseURL:tokens:)`, `toggle(mediaId:)`, `seek(mediaId:to:)`, `stop()`, `isExpired(_ mediaId: String?) -> Bool` ; `VoiceMessageView(message:textColor:metaColor:showsFullTranscript:)` ; identifiants `bubble.voice.play`, `bubble.voice.expired`, `bubble.voice.transcript`, `bubble.voice.more`.

- [ ] **Step 1: Tests du téléchargement (ils échouent)**

`ios/BijeKit/Tests/BijeKitTests/VoiceAudioTests.swift` :

```swift
import XCTest
@testable import BijeKit

/// The audio of a voice message (#14): `GET /media/{id}` with the token, kept in a cache, 410 = expired.
final class VoiceAudioTests: XCTestCase {
    private let base = URL(string: "http://localhost:8080")!
    private var cache: URL!

    override func setUp() {
        StubURLProtocol.reset()
        cache = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: cache)
    }

    private func load() async throws -> URL {
        try await VoiceAudio.load(mediaId: "a1", baseURL: base, token: "tok", cache: cache, session: StubURLProtocol.session())
    }

    func testDownloadsWithTheTokenThenServesTheCache() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: Data([1, 2, 3])) }
        let file = try await load()
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/media/a1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        StubURLProtocol.handler = nil
        XCTAssertEqual(try await load(), file, "a second listen does not download again")
        XCTAssertEqual(StubURLProtocol.captured.count, 1)
    }

    func testExpiredAnswerIsReported() async {
        StubURLProtocol.handler = { _ in .init(status: 410, body: Data(#"{"error":{"code":"gone","message":""}}"#.utf8)) }
        do {
            _ = try await load()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? VoiceAudioError, .expired)
        }
    }

    func testOtherFailuresAreDownloadErrors() async {
        StubURLProtocol.handler = { _ in .init(status: 500, body: Data()) }
        do {
            _ = try await load()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? VoiceAudioError, .download)
        }
        StubURLProtocol.handler = nil   // no network
        do {
            _ = try await load()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? VoiceAudioError, .download)
        }
    }
}
```

Run: `cd ios/BijeKit && swift test --filter VoiceAudioTests`
Expected: FAIL (compilation : `VoiceAudio` inconnu).

- [ ] **Step 2: `VoiceAudio`**

`ios/BijeKit/Sources/BijeKit/Media/VoiceAudio.swift` :

```swift
import Foundation

/// Why a voice message's audio could not be loaded.
public enum VoiceAudioError: Error, Equatable, Sendable {
    /// 410: the server deleted the file (`VOICE_AUDIO_RETENTION_DAYS`).
    case expired
    /// No network, or any other answer.
    case download
}

/// The audio of a voice message (#14): `GET /media/{id}` with the Bearer header, written once to
/// `cache` so that listening again needs no network. At most about 2 MB (5 minutes at 48 kbit/s).
public enum VoiceAudio {
    public static func load(mediaId: String, baseURL: URL, token: String?, cache: URL,
                            session: URLSession = .shared) async throws -> URL {
        let file = cache.appendingPathComponent("\(mediaId).m4a")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let request = MediaAuth.authorize(URLRequest(url: MediaAuth.url(baseURL: baseURL, mediaId: mediaId, thumbnail: false)),
                                          baseURL: baseURL, token: token)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw VoiceAudioError.download
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 410 { throw VoiceAudioError.expired }
        guard (200..<300).contains(status), !data.isEmpty else { throw VoiceAudioError.download }
        do {
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            throw VoiceAudioError.download
        }
        return file
    }
}
```

Run: `cd ios/BijeKit && swift test --filter VoiceAudioTests`
Expected: PASS.

- [ ] **Step 3: Le lecteur**

`ios/Bije/Platform/VoicePlayer.swift` :

```swift
import AVFoundation
import BijeKit
import Foundation
import Observation

/// Plays the voice messages of one conversation (#14), one at a time: starting one stops the other,
/// leaving the conversation stops it. The file is downloaded once (`VoiceAudio`), then played locally.
@MainActor @Observable
final class VoicePlayer: NSObject {
    /// The media id playing or paused.
    private(set) var currentId: String?
    private(set) var isPlaying = false
    private(set) var isLoading = false
    /// Position in the current message, 0...1, and in milliseconds.
    private(set) var progress: Double = 0
    private(set) var positionMs = 0
    /// Media whose file the server no longer has, learnt from a 410.
    private(set) var expired: Set<String> = []
    /// « Impossible de lire ce vocal. », shown once by the conversation's alert.
    var error: String?
    /// A take is being recorded or listened to: bubbles do not play meanwhile.
    var isBlocked = false

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var baseURL: URL?
    @ObservationIgnored private var tokens: TokenStore?
    /// Where a tap on the bar of a message not loaded yet asked to start.
    @ObservationIgnored private var startFraction: Double = 0

    private static let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("voice", isDirectory: true)

    func configure(baseURL: URL, tokens: TokenStore) {
        self.baseURL = baseURL
        self.tokens = tokens
    }

    func isExpired(_ mediaId: String?) -> Bool {
        mediaId.map { expired.contains($0) } ?? false
    }

    /// ▶︎ / ⏸ of a bubble.
    func toggle(mediaId: String) {
        guard !isBlocked else { return }
        if currentId == mediaId, let player {
            if player.isPlaying {
                player.pause()
                isPlaying = false
                stopTicker()
            } else {
                activateSession()
                isPlaying = player.play()
                startTicker()
            }
            return
        }
        stop()
        guard let baseURL else { return }
        currentId = mediaId
        isLoading = true
        let token = tokens?.token()
        loading = Task { [weak self] in
            do {
                let file = try await VoiceAudio.load(mediaId: mediaId, baseURL: baseURL, token: token, cache: Self.cache)
                self?.play(file: file, mediaId: mediaId)
            } catch VoiceAudioError.expired {
                self?.failed(mediaId: mediaId, expired: true)
            } catch {
                self?.failed(mediaId: mediaId, expired: false)
            }
        }
    }

    /// A tap on the bar: moves the current message there, or starts another one from there.
    func seek(mediaId: String, to fraction: Double) {
        let fraction = min(max(fraction, 0), 1)
        guard currentId == mediaId, let player else {
            toggle(mediaId: mediaId)
            startFraction = fraction
            return
        }
        player.currentTime = player.duration * fraction
        update()
    }

    func stop() {
        loading?.cancel()
        loading = nil
        player?.stop()
        player = nil
        stopTicker()
        currentId = nil
        isPlaying = false
        isLoading = false
        progress = 0
        positionMs = 0
        startFraction = 0
    }

    private func play(file: URL, mediaId: String) {
        guard currentId == mediaId else { return }
        isLoading = false
        guard let player = try? AVAudioPlayer(contentsOf: file) else { return failed(mediaId: mediaId, expired: false) }
        player.delegate = self
        player.currentTime = player.duration * startFraction
        startFraction = 0
        self.player = player
        activateSession()
        isPlaying = player.play()
        startTicker()
    }

    private func failed(mediaId: String, expired: Bool) {
        guard currentId == mediaId else { return }
        if expired { self.expired.insert(mediaId) } else { error = "Impossible de lire ce vocal." }
        stop()
    }

    private func startTicker() {
        stopTicker()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func update() {
        guard let player, player.duration > 0 else { return }
        progress = player.currentTime / player.duration
        positionMs = Int(player.currentTime * 1000)
    }

    /// Plays even with the iPhone's silent switch on, like a call.
    private func activateSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }
}

extension VoicePlayer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}
```

- [ ] **Step 4: La vue du vocal**

`ios/Bije/Design/VoiceMessageView.swift` :

```swift
import BijeKit
import SwiftUI

/// A voice message inside its bubble (#14): ▶︎, a bar to tap, the length (the position while
/// playing), then the transcript, or the summary past a minute with « Voir la transcription ».
/// Expired audio: « Audio expiré » instead of the player, and the whole transcript.
struct VoiceMessageView: View {
    let message: MessageRecord
    let textColor: Color
    let metaColor: Color
    @Binding var showsFullTranscript: Bool
    @Environment(VoicePlayer.self) private var player: VoicePlayer?

    private var mediaId: String? { message.mediaId }
    private var isExpired: Bool { message.voice?.audioExpired == true || player?.isExpired(mediaId) == true }
    private var isCurrent: Bool { mediaId != nil && player?.currentId == mediaId }
    private var isPlaying: Bool { isCurrent && player?.isPlaying == true }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            if isExpired {
                Label("Audio expiré", systemImage: "waveform.slash")
                    .font(.footnote)
                    .foregroundStyle(metaColor)
                    .accessibilityIdentifier("bubble.voice.expired")
            } else {
                controls
            }
            transcript
        }
        .frame(minWidth: 200, alignment: .leading)
    }

    private var controls: some View {
        HStack(spacing: Theme.Spacing.s) {
            Button {
                if let mediaId { player?.toggle(mediaId: mediaId) }
            } label: {
                Group {
                    if isCurrent && player?.isLoading == true {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.title3)
                    }
                }
                .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(mediaId == nil || player == nil)
            .accessibilityLabel(isPlaying ? "Pause" : "Écouter le vocal")
            .accessibilityIdentifier("bubble.voice.play")
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(textColor.opacity(0.3))
                    Capsule().fill(textColor).frame(width: proxy.size.width * (isCurrent ? player?.progress ?? 0 : 0))
                }
                .frame(height: 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { location in
                    if let mediaId { player?.seek(mediaId: mediaId, to: location.x / max(proxy.size.width, 1)) }
                }
            }
            .frame(height: 28)
            .accessibilityHidden(true)
            Text(Voice.duration(ms: isCurrent ? player?.positionMs ?? 0 : message.voice?.durationMs ?? 0))
                .font(Theme.Typography.messageMeta)
                .monospacedDigit()
                .foregroundStyle(metaColor)
        }
    }

    @ViewBuilder private var transcript: some View {
        let state = Voice.transcript(message.voice, expired: isExpired)
        switch state {
        case .summary(_, let full):
            Text(state.line)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("bubble.voice.transcript")
            if showsFullTranscript {
                Text(full).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            Button(showsFullTranscript ? "Masquer la transcription" : "Voir la transcription") {
                showsFullTranscript.toggle()
            }
            .buttonStyle(.plain)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(metaColor)
            .accessibilityIdentifier("bubble.voice.more")
        case .text:
            Text(state.line)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("bubble.voice.transcript")
        default:
            Text(state.line)
                .font(.subheadline)
                .italic()
                .foregroundStyle(metaColor)
                .accessibilityIdentifier("bubble.voice.transcript")
        }
    }
}
```

- [ ] **Step 5: La bulle**

Dans `MessageBubble.swift` :

1. Propriétés, après `frameBox` :
   ```swift
       /// Voice messages (#14): the conversation's player, and the transcript unfolded past a summary.
       @Environment(VoicePlayer.self) private var voicePlayer: VoicePlayer?
       @State private var showsFullTranscript = false
   ```
2. Dans `content`, après `if message.kind == "image" { photo }` :
   ```swift
               if message.kind == "voice" {
                   VoiceMessageView(message: message, textColor: textColor, metaColor: metaColor,
                                    showsFullTranscript: $showsFullTranscript)
               }
   ```
3. Dans `bubble`, l'appel de `MessageText.accessibilityLabel` gagne `voice: message.voice` (après `receipt: row.receipt`). Pour qu'un audio appris expiré se dise aussi, passer `voice: voiceForSpeech` avec :
   ```swift
       /// The voice data as VoiceOver says it: an audio learnt expired (410) counts as expired.
       private var voiceForSpeech: VoiceDTO? {
           guard var voice = message.voice else { return nil }
           if voicePlayer?.isExpired(message.mediaId) == true { voice.audioExpired = true }
           return voice
       }
   ```
4. Dans `accessibilityActionButtons` : la condition de « Agrandir la photo » devient `if message.kind == "image", let mediaId = message.mediaId, !message.isDeleted {` (un vocal a aussi un `mediaId`). Puis ajouter :
   ```swift
               if message.kind == "voice", !message.isDeleted, let mediaId = message.mediaId,
                  message.voice?.audioExpired != true, voicePlayer?.isExpired(mediaId) != true {
                   Button(voicePlayer?.currentId == mediaId && voicePlayer?.isPlaying == true ? "Pause" : "Écouter le vocal") {
                       voicePlayer?.toggle(mediaId: mediaId)
                   }
               }
               if message.kind == "voice", case .summary = Voice.transcript(message.voice) {
                   Button(showsFullTranscript ? "Masquer la transcription" : "Voir la transcription") {
                       showsFullTranscript.toggle()
                   }
               }
   ```

- [ ] **Step 6: L'écran de conversation**

Dans `ConversationView.swift` :

1. État, après `recorder` :
   ```swift
       /// Plays the voice messages of this screen, one at a time (#14).
       @State private var player = VoicePlayer()
   ```
2. Dans `observed`, sur la première ligne `screen` : ajouter `.environment(player)` juste après `screen`.
3. `.onAppear { live.openConversationId = conversationId }` devient :
   ```swift
           .onAppear {
               live.openConversationId = conversationId
               player.configure(baseURL: live.serverURL, tokens: live.tokens)
           }
   ```
4. Dans `.onDisappear`, à côté de `recorder.discard()` : `player.stop()`. Le `.onChange(of: conversationId)` de la tâche 2 devient `{ recorder.discard(); player.stop() }`.
5. Après ce `.onChange` :
   ```swift
           // Recording takes the audio for itself: what plays stops, and bubbles wait.
           .onChange(of: recorder.phase) { _, phase in
               player.isBlocked = phase != .idle
               if phase != .idle { player.stop() }
           }
           .onChange(of: player.error) { _, message in
               guard let message else { return }
               error = message
               player.error = nil
           }
   ```

- [ ] **Step 7: Données de test et test UI (il échoue d'abord)**

Dans `UITestHooks.swift` :

1. Documentation en tête, après `-BijeUITestPhoto` :
   ```swift
   ///   -BijeUITestVoice (with fixtures): « Famille » ends with three voice messages: Léa's transcribed,
   ///     Tom's long one summarised, mine whose transcription failed.
   ```
2. Ajouter `"-BijeUITestVoice"` à la liste des arguments qui construisent un snapshot modifié, et dans ce bloc :
   ```swift
               if arguments.contains("-BijeUITestVoice") { snapshot.messages += voiceMessages }
   ```
3. À côté de `markdownMessages` :
   ```swift
       static let voiceMessages: [MessageDTO] = [
           MessageDTO(id: "v1", conversationId: "famille", seq: 9, authorId: "lea", kind: "voice", body: "",
                      mediaId: "voice-1", createdAt: PreviewData.now.addingTimeInterval(-90),
                      voice: VoiceDTO(durationMs: 42_000, status: "done", transcript: "On se retrouve à 19h devant le cinéma.")),
           MessageDTO(id: "v2", conversationId: "famille", seq: 10, authorId: "tom", kind: "voice", body: "",
                      mediaId: "voice-2", createdAt: PreviewData.now.addingTimeInterval(-60),
                      voice: VoiceDTO(durationMs: 95_000, status: "done",
                                      transcript: "Alors pour samedi je pensais apporter le gâteau, et j'arriverai vers midi si le train est à l'heure.",
                                      summary: "Tom apporte le gâteau et arrive vers midi.")),
           MessageDTO(id: "v3", conversationId: "famille", seq: 11, authorId: PreviewData.me, kind: "voice", body: "",
                      mediaId: "voice-3", createdAt: PreviewData.now.addingTimeInterval(-30),
                      voice: VoiceDTO(durationMs: 3_000, status: "failed")),
       ]
   ```

Dans `VoiceMessageTests.swift`, ajouter :

```swift
    func testBubblesShowTranscriptsAndTheListThePreview() throws {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestVoice"]
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        XCTAssertTrue(famille.label.contains("🎤 Message vocal (0:03)"), "list preview: \(famille.label)")
        famille.tap()

        func bubble(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        XCTAssertTrue(bubble("Message vocal, 0:42. Transcription : On se retrouve à 19h devant le cinéma.")
            .waitForExistence(timeout: 10))
        XCTAssertTrue(bubble("Message vocal, 1:35. Résumé : Tom apporte le gâteau et arrive vers midi.").exists)
        XCTAssertTrue(bubble("Message vocal, 0:03. Transcription indisponible").exists)
        attach("voice-bubbles")
    }
```

Run: `cd ios && xcodegen generate && xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/VoiceMessageTests`
Expected: les deux tests PASS (le premier ne doit pas régresser). Avant les étapes 4 à 6 le second échoue ; si on suit l'ordre, il passe directement : le lancer quand même.

- [ ] **Step 8: Vérifier**

Run: `cd ios/BijeKit && swift test`
Expected: PASS.

Run: `cd ios && xcodebuild build -project Bije.xcodeproj -scheme Bije -destination 'generic/platform=iOS Simulator' && xcodebuild build -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS'`
Expected: `** BUILD SUCCEEDED **` deux fois.

À la main, serveur local avec un faux Whisper (voir tâche 6, `web/e2e/fake-whisper.mjs` : `node web/e2e/fake-whisper.mjs 8398` puis `WHISPER_URL=http://127.0.0.1:8398/inference cargo run` dans `server/`) : envoyer un vocal depuis le simulateur, la bulle passe de « Transcription… » au texte sans rien toucher ; ▶︎ le joue, toucher la barre avance, lancer un autre vocal arrête le premier, revenir à la liste arrête la lecture. Mac : même parcours dans l'app lancée depuis Xcode.

- [ ] **Step 9: Commit**

```bash
git add ios/BijeKit ios/Bije ios/BijeUITests
git commit -m "feat(ios): play voice messages and show their transcript (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 4: Web : modèle, textes, envoi

**Files:**
- Modify: `web/src/lib/api/types.ts` (`Voice`, `Message.kind`, `Message.voice`, `Upload.duration_ms`)
- Modify: `web/src/lib/api/client.ts` (`sendMessage` accepte `kind: 'voice'`, `upload(file, purpose)`)
- Modify: `web/src/lib/outbox/outbox.ts` (`sendVoice`, champs `audio` et `duration_ms`)
- Modify: `web/src/lib/session.svelte.ts` (`sendVoice`)
- Create: `web/src/lib/logic/voice.ts`, `web/src/lib/logic/voice.test.ts`
- Modify: `web/src/lib/logic/text.ts` (`previewText`), `web/src/lib/logic/alert.ts`
- Modify: `web/src/ui/rows.ts`, `web/src/ui/Bubble.svelte` (citation), `web/src/ui/ConversationView.svelte` (aperçus de réponse et de modification)
- Test: `web/src/lib/outbox/outbox.test.ts`, `web/src/lib/logic/text.test.ts`, `web/src/lib/logic/alert.test.ts`, `web/src/lib/sync/data.test.ts`, `web/src/lib/api/fixtures.test.ts`

**Interfaces:**
- Produces:
  - `interface Voice { duration_ms: number; status: 'pending' | 'done' | 'failed'; transcript: string | null; summary: string | null; audio_expired: boolean }` ; `Message.kind: 'text' | 'image' | 'system' | 'voice'` ; `Message.voice?: Voice | null` ; `Upload.duration_ms?: number`.
  - `Api.upload(file: Blob, purpose: 'message' | 'voice' = 'message')`.
  - `Outbox.sendVoice(conversationId, audio: Blob, durationMs: number, replyTo): Promise<void>` ; `OutboxItem.kind: 'text' | 'image' | 'voice'`, `OutboxItem.audio: Blob | null`, `OutboxItem.duration_ms: number | null`.
  - `Session.sendVoice(conversationId, audio: Blob, durationMs: number, replyTo): void`.
  - `logic/voice.ts` : `VOICE_MAX_MS = 300_000`, `VOICE_MIN_MS = 1_000`, `isSendable(ms)`, `formatDuration(ms)`, `voicePreview(ms?)`, `type TranscriptState`, `transcriptState(voice, expired = false)`, `transcriptLine(state)`, `seekFraction(x, width)`.
  - `previewText(kind, body, deleted, voiceMs?: number | null)`.

- [ ] **Step 1: Tests (ils échouent)**

`web/src/lib/logic/voice.test.ts` :

```ts
import { describe, expect, it } from 'vitest'
import { formatDuration, isSendable, seekFraction, transcriptLine, transcriptState, voicePreview, VOICE_MAX_MS } from './voice'
import type { Voice } from '../api/types'

// Port of VoiceTests.swift (#14).
const voice = (v: Partial<Voice>): Voice => ({ duration_ms: 42_000, status: 'pending', transcript: null, summary: null, audio_expired: false, ...v })

describe('voice texts', () => {
  it('rounds the length to the second', () => {
    expect(formatDuration(0)).toBe('0:00')
    expect(formatDuration(42_000)).toBe('0:42')
    expect(formatDuration(42_499)).toBe('0:42')
    expect(formatDuration(42_500)).toBe('0:43')
    expect(formatDuration(95_000)).toBe('1:35')
    expect(formatDuration(VOICE_MAX_MS)).toBe('5:00')
    expect(formatDuration(-600)).toBe('0:00')
  })

  it('sends from one second', () => {
    expect(isSendable(999)).toBe(false)
    expect(isSendable(1_000)).toBe(true)
  })

  it('previews', () => {
    expect(voicePreview(42_000)).toBe('🎤 Message vocal (0:42)')
    expect(voicePreview(null)).toBe('🎤 Message vocal')
    expect(voicePreview(undefined)).toBe('🎤 Message vocal')
  })

  it('says where the transcript stands', () => {
    expect(transcriptState(null)).toEqual({ kind: 'pending' })
    expect(transcriptState(voice({}))).toEqual({ kind: 'pending' })
    expect(transcriptState(voice({ status: 'failed' }))).toEqual({ kind: 'unavailable' })
    expect(transcriptState(voice({ status: 'done', transcript: ' \n' }))).toEqual({ kind: 'noSpeech' })
    expect(transcriptState(voice({ status: 'done', transcript: 'Salut' }))).toEqual({ kind: 'text', text: 'Salut' })
    const long = voice({ duration_ms: 95_000, status: 'done', transcript: 'Tout le texte', summary: 'En bref' })
    expect(transcriptState(long)).toEqual({ kind: 'summary', summary: 'En bref', full: 'Tout le texte' })
    expect(transcriptState({ ...long, summary: null })).toEqual({ kind: 'text', text: 'Tout le texte' })
    expect(transcriptState({ ...long, audio_expired: true })).toEqual({ kind: 'text', text: 'Tout le texte' })
    expect(transcriptState(long, true)).toEqual({ kind: 'text', text: 'Tout le texte' })
    expect(transcriptLine({ kind: 'pending' })).toBe('Transcription…')
    expect(transcriptLine({ kind: 'unavailable' })).toBe('Transcription indisponible')
    expect(transcriptLine({ kind: 'noSpeech' })).toBe('(aucune parole détectée)')
    expect(transcriptLine(transcriptState(long))).toBe('✨ Résumé : En bref')
  })

  it('turns a click on the bar into a fraction', () => {
    expect(seekFraction(50, 200)).toBe(0.25)
    expect(seekFraction(-5, 200)).toBe(0)
    expect(seekFraction(300, 200)).toBe(1)
    expect(seekFraction(10, 0)).toBe(0)
  })
})
```

Dans `text.test.ts`, bloc `previewText`, ajouter :

```ts
  it('previews a voice message with its length', () => {
    expect(previewText('voice', '', false, 42_000)).toBe('🎤 Message vocal (0:42)')
    expect(previewText('voice', '', false)).toBe('🎤 Message vocal')
    expect(previewText('voice', '', true, 42_000)).toBe('Message supprimé')
  })
```

Dans `alert.test.ts` (helpers `message()` et `content()` du fichier), ajouter :

```ts
  it('a voice message reads as its preview (#14)', () => {
    const voice = { ...message({ kind: 'voice', body: '' }), voice: { duration_ms: 42_000 } }
    expect(content(voice, direct)?.body).toBe('🎤 Message vocal (0:42)')
  })
```

(le paramètre `msg` de `content()` est typé `ReturnType<typeof message>` : l'élargir en `ReturnType<typeof message> & { voice?: { duration_ms: number } | null }`.)

Dans `data.test.ts`, ajouter :

```ts
describe('voice messages (#14)', () => {
  it('message.updated brings the transcript, without an edit mark', () => {
    const data = loaded()
    const first = messagesOf(data, GROUP)[0]
    const voice = { ...first, kind: 'voice' as const, body: '', voice: { duration_ms: 42_000, status: 'pending' as const, transcript: null, summary: null, audio_expired: false } }
    applyEvent(data, { id: 1000, conversation_id: GROUP, type: 'message.new', payload: { message: { ...voice, id: 'v1', seq: 999 } } }, 'me')
    const done = { ...voice, id: 'v1', seq: 999, voice: { ...voice.voice, status: 'done' as const, transcript: 'Salut' } }
    applyEvent(data, { id: 1001, conversation_id: GROUP, type: 'message.updated', payload: { message: done } }, 'me')
    const stored = messagesOf(data, GROUP).find((m) => m.id === 'v1')!
    expect(stored.voice?.transcript).toBe('Salut')
    expect(stored.edited_at).toBe(first.edited_at)
  })
})
```

Dans `outbox.test.ts` : le type `Send` gagne `'voice'` (`kind: 'text' | 'image' | 'voice'`) ; `fakeApi` enregistre les uploads : remplacer `async upload() { uploads++ … }` par :

```ts
    async upload(_file: Blob, purpose: 'message' | 'voice' = 'message') {
      uploads++
      purposes.push(purpose)
      return { id: 'media-1', width: 1, height: 1, size: 1, mime: purpose === 'voice' ? 'audio/mp4' : 'image/jpeg' }
    },
```

avec `const purposes: string[] = []` déclaré à côté de `uploads`, et `return { api, calls, uploads: () => uploads, purposes }`. Puis :

```ts
  it('a voice is uploaded as a voice, then sent with an empty body', async () => {
    const { api, calls, purposes } = fakeApi()
    const outbox = new Outbox(api, () => {})
    const sending = outbox.sendVoice('g', new Blob([new Uint8Array([1, 2, 3])], { type: 'audio/mp4' }), 4_200, null)
    expect(outbox.items[0]).toMatchObject({ kind: 'voice', duration_ms: 4_200, status: 'pending' })
    await sending
    expect(purposes).toEqual(['voice'])
    expect(calls[0]).toMatchObject({ kind: 'voice', body: '', media_id: 'media-1' })
  })

  it('a voice is uploaded once, even when its send has to wait', async () => {
    const { api, calls, uploads } = fakeApi([offline()])
    const outbox = new Outbox(api, () => {})
    await outbox.sendVoice('g', new Blob([new Uint8Array([1])]), 2_000, null)
    expect(outbox.items[0].media_id).toBe('media-1')
    expect(outbox.items[0].audio).toBeNull()
    await outbox.flush()
    expect(uploads()).toBe(1)
    expect(calls.map((c) => c.media_id)).toEqual(['media-1', 'media-1'])
  })
```

Dans `fixtures.test.ts`, ajouter un test :

```ts
  it('voice messages and uploads (#14)', () => {
    const pending = read<Message>('voice_message_pending')
    expect(pending.kind).toBe('voice')
    expect(pending.voice?.status).toBe('pending')
    const done = read<Message>('voice_message')
    expect(done.voice?.status).toBe('done')
    expect(typeof done.voice?.transcript).toBe('string')
    expect(typeof read<Upload>('upload_voice').duration_ms).toBe('number')
  })
```

et dans le test existant, `expect(['text', 'image', 'system']).toContain(message.kind)` devient `expect(['text', 'image', 'system', 'voice']).toContain(message.kind)`.

Run: `cd web && npm test`
Expected: FAIL (module `./voice` introuvable, `sendVoice` inconnu…).

- [ ] **Step 2: Types et client**

`types.ts` :

```ts
/** A voice message's length and transcript (#14). */
export interface Voice {
  duration_ms: number
  status: 'pending' | 'done' | 'failed'
  /** null until done; '' when no speech was detected. */
  transcript: string | null
  /** Only past a minute, when the AI could make one. */
  summary: string | null
  /** The server deleted the audio (retention): « Audio expiré ». */
  audio_expired: boolean
}
```

`Message.kind: 'text' | 'image' | 'system' | 'voice'`, et à la fin de `Message` : `/** Voice messages only (#14); absent from older servers. */ voice?: Voice | null`. `Upload` gagne `/** Voice uploads only (#14). */ duration_ms?: number`. Dans `SyncEvent`, rien à changer.

`client.ts` : dans `sendMessage`, `kind: 'text' | 'image' | 'voice'` ; `upload` devient :

```ts
  /** A photo (JPEG) or a voice message (m4a, #14). */
  upload(file: Blob, purpose: 'message' | 'voice' = 'message') {
    const form = new FormData()
    form.append('file', file, purpose === 'voice' ? 'voice.m4a' : 'photo.jpg')
    form.append('purpose', purpose)
    return this.request<Upload>('POST', '/media', form)
  }
```

- [ ] **Step 3: Logique**

`web/src/lib/logic/voice.ts` :

```ts
// Voice messages (#14), port of BijeKit `Voice`: length, previews, where the transcript stands.

import type { Voice } from '../api/types'

/** The recording stops by itself at 5:00. */
export const VOICE_MAX_MS = 300_000
/** Shorter takes are not sent. */
export const VOICE_MIN_MS = 1_000

export function isSendable(durationMs: number): boolean {
  return durationMs >= VOICE_MIN_MS
}

/** « 0:42 », « 5:00 »: rounded to the nearest second. */
export function formatDuration(ms: number): string {
  const seconds = Math.max(0, Math.floor((ms + 500) / 1000))
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`
}

/** List preview, quote, notification. */
export function voicePreview(durationMs: number | null | undefined): string {
  return durationMs == null ? '🎤 Message vocal' : `🎤 Message vocal (${formatDuration(durationMs)})`
}

export type TranscriptState =
  | { kind: 'pending' }
  | { kind: 'unavailable' }
  | { kind: 'noSpeech' }
  | { kind: 'text'; text: string }
  | { kind: 'summary'; summary: string; full: string }

/** `expired`: the page learnt from a 410 that the audio is gone (then never the summary). */
export function transcriptState(voice: Voice | null | undefined, expired = false): TranscriptState {
  if (!voice) return { kind: 'pending' }
  if (voice.status === 'failed') return { kind: 'unavailable' }
  if (voice.status !== 'done') return { kind: 'pending' }
  const text = (voice.transcript ?? '').trim()
  if (!text) return { kind: 'noSpeech' }
  const summary = (voice.summary ?? '').trim()
  if (!summary || expired || voice.audio_expired) return { kind: 'text', text }
  return { kind: 'summary', summary, full: text }
}

export function transcriptLine(state: TranscriptState): string {
  switch (state.kind) {
    case 'pending':
      return 'Transcription…'
    case 'unavailable':
      return 'Transcription indisponible'
    case 'noSpeech':
      return '(aucune parole détectée)'
    case 'text':
      return state.text
    case 'summary':
      return `✨ Résumé : ${state.summary}`
  }
}

/** Where a click at `x` on a bar `width` wide falls, 0…1. */
export function seekFraction(x: number, width: number): number {
  return width > 0 ? Math.min(1, Math.max(0, x / width)) : 0
}
```

`text.ts` : `import { voicePreview } from './voice'` ; signature `previewText(kind: string, body: string, deleted: boolean, voiceMs?: number | null)` ; après la ligne `system` : `if (kind === 'voice') return voicePreview(voiceMs)`. Commentaire de tête de la fonction : « photos marked 📷, voice messages 🎤 ».

`alert.ts` : `import { voicePreview } from './voice'` ; le type de `message` gagne `voice?: { duration_ms: number } | null` ; le calcul du corps :

```ts
  if (message.kind === 'image') {
    body = '📷 Photo'
  } else if (message.kind === 'voice') {
    body = voicePreview(message.voice?.duration_ms)
  } else {
```

- [ ] **Step 4: File d'envoi et session**

`outbox.ts` :

1. `OutboxApi` : `sendMessage(…, send: { client_id: string; kind: 'text' | 'image' | 'voice'; … })` et `upload(file: Blob, purpose?: 'message' | 'voice'): Promise<Upload>`.
2. `OutboxItem` : `kind: 'text' | 'image' | 'voice'`, et après `jpeg` :
   ```ts
     /** The m4a of a voice message (#14), until it has a media id. */
     audio: Blob | null
     /** The take's length, shown by the pending bubble. */
     duration_ms: number | null
   ```
3. `sendText` et `sendPhoto` passent `audio: null, duration_ms: null` à `enqueue`. Nouvelle méthode après `sendPhoto` :
   ```ts
     sendVoice(conversationId: Uuid, audio: Blob, durationMs: number, replyTo: Uuid | null): Promise<void> {
       this.enqueue({ conversation_id: conversationId, kind: 'voice', body: '', reply_to_id: replyTo, jpeg: null, audio, duration_ms: durationMs })
       return this.flush()
     }
   ```
4. Dans `drain()`, après le bloc de la photo :
   ```ts
           if (item.kind === 'voice' && !mediaId) {
             mediaId = (await this.api.upload(item.audio!, 'voice')).id
             this.replace(item.client_id, { media_id: mediaId, audio: null })
           }
   ```
   et le corps envoyé devient `body: item.body || (item.kind === 'text' ? null : ''),`.
5. Commentaire de tête : « a photo or a voice message is uploaded once and keeps its media id ».

`session.svelte.ts`, après `sendPhoto` :

```ts
  sendVoice(conversationId: Uuid, audio: Blob, durationMs: number, replyTo: Uuid | null): void {
    void this.outboxQueue.sendVoice(conversationId, audio, durationMs, replyTo)
  }
```

- [ ] **Step 5: Aperçus**

- `rows.ts` : `previewText(pending.kind, pending.body, false, pending.duration_ms)` et `previewText(last.kind, last.body, !!last.deleted_at, last.voice?.duration_ms)`.
- `Bubble.svelte` (citation) : `previewText(original.kind, original.body, !!original.deleted_at, original.voice?.duration_ms)`.
- `ConversationView.svelte` : `replyPreview` → `previewText(reply.kind, reply.body, !!reply.deleted_at, reply.voice?.duration_ms)`. (`editPreview` ne voit jamais de vocal : `menuActions` ne propose « Modifier » que pour `text` et `image`.)

- [ ] **Step 6: Vérifier**

Run: `cd web && npm test && npm run check`
Expected: PASS, `svelte-check found 0 errors`.

- [ ] **Step 7: Commit**

```bash
git add web/src
git commit -m "feat(web): voice message model, texts and outbox (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 5: Web : enregistreur et barre de saisie

**Files:**
- Create: `web/src/lib/voice/recorder.ts`, `web/src/lib/voice/recorder.test.ts`
- Modify: `web/src/ui/Composer.svelte` (micro, barre d'enregistrement, réécoute, navigateur sans `audio/mp4`)
- Modify: `web/src/ui/ConversationView.svelte` (`sendVoice`, erreurs du micro, abandon en changeant de conversation)
- Create: `web/src/ui/voicePlayback.svelte.ts` (un seul vocal joué à la fois ; la tâche 6 s'en sert)

**Interfaces:**
- Consumes: `VOICE_MAX_MS`, `isSendable`, `formatDuration` (tâche 4) ; `Session.sendVoice` (tâche 4).
- Produces: `voicePlayback` (`current: string | null`, `expired: Record<string, true>`, `claim(id)`, `release(id)`, `stop()`) ; `recorder.ts` : `VOICE_MIME = 'audio/mp4'`, `type RecorderPhase = 'idle' | 'recording' | 'review'`, `interface RecorderEnv`, `browserEnv(): RecorderEnv`, `canRecordVoice(win?: Window): boolean`, `class Recorder { phase; take: Blob | null; onChange; start(); elapsed(); pause(); finish(): Promise<{ blob: Blob; durationMs: number } | null>; discard() }` ; `Composer` : props `onVoice(blob, durationMs)`, `onVoiceError(message)`, méthode `discardVoice()` ; `data-testid` `voice-recording`, `voice-elapsed`.

- [ ] **Step 1: Tests de l'enregistreur (ils échouent)**

`web/src/lib/voice/recorder.test.ts` :

```ts
import { describe, expect, it } from 'vitest'
import { Recorder, type RecorderEnv } from './recorder'
import { VOICE_MAX_MS } from '../logic/voice'

/** A MediaRecorder that hands one chunk over when stopped, and a clock and timers under control. */
function fakeEnv(options: { refuse?: boolean } = {}) {
  let now = 0
  const timers: { at: number; fn: () => void }[] = []
  const stopped: string[] = []
  class FakeRecorder {
    state: 'inactive' | 'recording' = 'inactive'
    ondataavailable: ((e: { data: Blob }) => void) | null = null
    onstop: (() => void) | null = null
    start() { this.state = 'recording' }
    stop() {
      this.state = 'inactive'
      this.ondataavailable?.({ data: new Blob([new Uint8Array([1, 2, 3])], { type: 'audio/mp4' }) })
      queueMicrotask(() => this.onstop?.())
    }
  }
  const env: RecorderEnv = {
    async getUserMedia() {
      if (options.refuse) throw new DOMException('denied', 'NotAllowedError')
      return { getTracks: () => [{ stop: () => stopped.push('track') }] } as unknown as MediaStream
    },
    createRecorder: () => new FakeRecorder() as unknown as MediaRecorder,
    now: () => now,
    setTimeout: (fn, ms) => { const t = { at: now + ms, fn }; timers.push(t); return t },
    clearTimeout: (id) => { const i = timers.indexOf(id as (typeof timers)[number]); if (i >= 0) timers.splice(i, 1) },
  }
  const advance = async (ms: number) => {
    now += ms
    for (const t of timers.filter((t) => t.at <= now)) { timers.splice(timers.indexOf(t), 1); t.fn() }
    await new Promise((r) => setTimeout(r, 0))
  }
  return { env, advance, stopped }
}

describe('Recorder (#14)', () => {
  it('records, pauses into review, then hands the take over', async () => {
    const { env, advance, stopped } = fakeEnv()
    const recorder = new Recorder(env)
    await recorder.start()
    expect(recorder.phase).toBe('recording')
    await advance(2_400)
    expect(recorder.elapsed()).toBe(2_400)
    await recorder.pause()
    expect(recorder.phase).toBe('review')
    expect(recorder.take?.size).toBe(3)
    expect(stopped).toEqual(['track'])
    const take = await recorder.finish()
    expect(take?.durationMs).toBe(2_400)
    expect(take?.blob.type).toBe('audio/mp4')
    expect(recorder.phase).toBe('idle')
  })

  it('a take under a second is dropped', async () => {
    const { env, advance } = fakeEnv()
    const recorder = new Recorder(env)
    await recorder.start()
    await advance(600)
    expect(await recorder.finish()).toBeNull()
    expect(recorder.phase).toBe('idle')
  })

  it('stops by itself at 5:00', async () => {
    const { env, advance } = fakeEnv()
    const recorder = new Recorder(env)
    await recorder.start()
    await advance(VOICE_MAX_MS)
    expect(recorder.phase).toBe('review')
    expect(recorder.elapsed()).toBe(VOICE_MAX_MS)
  })

  it('a refused microphone throws NotAllowedError and stays idle', async () => {
    const { env } = fakeEnv({ refuse: true })
    const recorder = new Recorder(env)
    await expect(recorder.start()).rejects.toMatchObject({ name: 'NotAllowedError' })
    expect(recorder.phase).toBe('idle')
  })

  it('discard drops everything and releases the microphone', async () => {
    const { env, stopped } = fakeEnv()
    const recorder = new Recorder(env)
    await recorder.start()
    recorder.discard()
    expect(recorder.phase).toBe('idle')
    expect(recorder.take).toBeNull()
    expect(stopped).toEqual(['track'])
  })
})
```

Run: `cd web && npx vitest run src/lib/voice/recorder.test.ts`
Expected: FAIL (module introuvable).

- [ ] **Step 2: L'enregistreur**

`web/src/lib/voice/recorder.ts` :

```ts
// Records one voice message at a time (#14) with MediaRecorder in audio/mp4 (AAC), the one format
// every client plays. Stops by itself at VOICE_MAX_MS; « ⏸ » ends the take and keeps it to listen
// to; a take under VOICE_MIN_MS is not sent. Firefox records no audio/mp4: no microphone there.

import { VOICE_MAX_MS, isSendable } from '../logic/voice'

export const VOICE_MIME = 'audio/mp4'

export type RecorderPhase = 'idle' | 'recording' | 'review'

/** What the recorder needs from the browser (a fake in tests). */
export interface RecorderEnv {
  getUserMedia(constraints: MediaStreamConstraints): Promise<MediaStream>
  createRecorder(stream: MediaStream): MediaRecorder
  now(): number
  setTimeout(fn: () => void, ms: number): unknown
  clearTimeout(id: unknown): void
}

export function browserEnv(): RecorderEnv {
  return {
    getUserMedia: (constraints) => navigator.mediaDevices.getUserMedia(constraints),
    createRecorder: (stream) => new MediaRecorder(stream, { mimeType: VOICE_MIME, audioBitsPerSecond: 48_000 }),
    now: () => performance.now(),
    setTimeout: (fn, ms) => window.setTimeout(fn, ms),
    clearTimeout: (id) => window.clearTimeout(id as number),
  }
}

/** Chrome, Edge and Safari: yes. Firefox: no (it plays voice messages, it does not record them). */
export function canRecordVoice(win: Window = window): boolean {
  const recorder = (win as Window & { MediaRecorder?: typeof MediaRecorder }).MediaRecorder
  return !!recorder && recorder.isTypeSupported(VOICE_MIME) && !!win.navigator.mediaDevices?.getUserMedia
}

export class Recorder {
  phase: RecorderPhase = 'idle'
  /** The finished take (`review`). */
  take: Blob | null = null
  /** Called on every phase change. */
  onChange: () => void = () => {}

  private recorder: MediaRecorder | null = null
  private stream: MediaStream | null = null
  private chunks: Blob[] = []
  private startedAt = 0
  private durationMs = 0
  private limit: unknown = null
  private stopped: Promise<void> | null = null

  constructor(private env: RecorderEnv) {}

  /** Asks for the microphone; a refusal rejects with a DOMException `NotAllowedError`. */
  async start(): Promise<void> {
    this.discard()
    const stream = await this.env.getUserMedia({ audio: true })
    const recorder = this.env.createRecorder(stream)
    this.chunks = []
    recorder.ondataavailable = (event) => {
      if (event.data.size) this.chunks.push(event.data)
    }
    this.stopped = new Promise((resolve) => {
      recorder.onstop = () => {
        this.finished()
        resolve()
      }
    })
    this.stream = stream
    this.recorder = recorder
    recorder.start()
    this.startedAt = this.env.now()
    this.phase = 'recording'
    this.limit = this.env.setTimeout(() => void this.pause(), VOICE_MAX_MS)
    this.onChange()
  }

  /** Time recorded so far, then the take's length. */
  elapsed(): number {
    return this.phase === 'recording' ? Math.min(VOICE_MAX_MS, this.env.now() - this.startedAt) : this.durationMs
  }

  /** « ⏸ », or 5:00: the take ends and can be listened to. */
  async pause(): Promise<void> {
    if (this.phase !== 'recording' || !this.recorder) return
    this.durationMs = this.elapsed()
    this.recorder.stop()
    await this.stopped
  }

  /** « Envoyer »: the take, or null under a second (dropped). Always back to idle. */
  async finish(): Promise<{ blob: Blob; durationMs: number } | null> {
    await this.pause()
    const take = this.take
    const durationMs = this.durationMs
    this.discard()
    return take && take.size > 0 && isSendable(durationMs) ? { blob: take, durationMs } : null
  }

  /** « Supprimer », another conversation, leaving the page: nothing is kept. */
  discard(): void {
    this.clearLimit()
    if (this.recorder && this.recorder.state !== 'inactive') {
      this.recorder.onstop = null
      this.recorder.stop()
    }
    this.releaseMicrophone()
    this.recorder = null
    this.chunks = []
    this.take = null
    this.durationMs = 0
    this.stopped = null
    if (this.phase !== 'idle') {
      this.phase = 'idle'
      this.onChange()
    }
  }

  private finished(): void {
    this.clearLimit()
    this.releaseMicrophone()
    this.take = new Blob(this.chunks, { type: VOICE_MIME })
    this.phase = 'review'
    this.onChange()
  }

  private clearLimit(): void {
    if (this.limit !== null) this.env.clearTimeout(this.limit)
    this.limit = null
  }

  private releaseMicrophone(): void {
    this.stream?.getTracks().forEach((track) => track.stop())
    this.stream = null
  }
}
```

Run: `cd web && npx vitest run src/lib/voice/recorder.test.ts`
Expected: PASS.

- [ ] **Step 3: La barre de saisie**

Dans `Composer.svelte` :

1. Script : importer
   ```ts
     import { formatDuration } from '../lib/logic/voice'
     import { Recorder, browserEnv, canRecordVoice, type RecorderPhase } from '../lib/voice/recorder'
     import { voicePlayback } from './voicePlayback.svelte'
   ```
   et créer `web/src/ui/voicePlayback.svelte.ts` (la tâche 6 s'en sert dans les bulles) :

   ```ts
   // One voice message plays at a time (#14): a bubble that starts claims `current`, the others pause.
   // The conversation view stops it when it changes conversation or goes away.

   class VoicePlayback {
     current: string | null = $state(null)
     /** Media whose file the server no longer has (410), learnt while playing. */
     expired: Record<string, true> = $state({})

     claim(mediaId: string) {
       this.current = mediaId
     }

     release(mediaId: string) {
       if (this.current === mediaId) this.current = null
     }

     stop() {
       this.current = null
     }
   }

   export const voicePlayback = new VoicePlayback()
   ```
2. Props : ajouter `onVoice, onVoiceError` à la déstructuration et au type :
   ```ts
       /** A finished voice take (#14), at least a second long. */
       onVoice: (audio: Blob, durationMs: number) => void
       /** The microphone could not be used: the message to show. */
       onVoiceError: (message: string) => void
   ```
3. État, après `sendingPhoto` :
   ```ts
     const NO_RECORDING = 'Ton navigateur ne sait pas enregistrer de vocal. Chrome, Edge et Safari le savent.'
     const MIC_BLOCKED = 'Le micro est bloqué pour Bije. Autorise-le dans les réglages du site (icône à gauche de l’adresse), puis réessaie.'
     const canRecord = canRecordVoice()
     const recorder = new Recorder(browserEnv())
     let phase = $state<RecorderPhase>('idle')
     let elapsed = $state(0)
     let listening = $state(false)
     let takeAudio: HTMLAudioElement | null = null
     recorder.onChange = () => {
       phase = recorder.phase
       elapsed = recorder.elapsed()
     }
     // The running time, while recording.
     $effect(() => {
       if (phase !== 'recording') return
       const id = setInterval(() => (elapsed = recorder.elapsed()), 200)
       return () => clearInterval(id)
     })
     $effect(() => () => discardVoice())

     /** The microphone stands where « Envoyer » is while there is nothing to send. */
     const showsMicrophone = $derived(!editing && !canSend)

     async function startVoice() {
       voicePlayback.stop()
       try {
         await recorder.start()
       } catch (e) {
         onVoiceError(e instanceof DOMException && e.name === 'NotAllowedError' ? MIC_BLOCKED : 'Impossible de lancer l’enregistrement.')
       }
     }

     function stopListening() {
       takeAudio?.pause()
       if (takeAudio) URL.revokeObjectURL(takeAudio.src)
       takeAudio = null
       listening = false
     }

     /** « ▶︎ » once paused: the take from its start. */
     function listen() {
       if (listening) {
         takeAudio?.pause()
         listening = false
         return
       }
       if (!takeAudio && recorder.take) {
         takeAudio = new Audio(URL.createObjectURL(recorder.take))
         takeAudio.onended = () => (listening = false)
       }
       void takeAudio?.play().then(() => (listening = true)).catch(() => (listening = false))
     }

     async function sendVoice() {
       stopListening()
       const take = await recorder.finish()
       if (take) onVoice(take.blob, take.durationMs)
     }

     /** « Supprimer », and the conversation view when it changes conversation. */
     export function discardVoice() {
       stopListening()
       recorder.discard()
     }
   ```
4. Markup : envelopper la `<div class="bar">` existante dans `{#if phase !== 'idle'} … {:else} … {/if}` :
   ```svelte
     {#if phase !== 'idle'}
       <div class="bar recording" data-testid="voice-recording">
         <button class="icon danger" onclick={discardVoice} aria-label="Supprimer" title="Supprimer le vocal">
           <svg viewBox="0 0 24 24" width="22" height="22"><path fill="currentColor" d="M9 3h6l1 2h4v2H4V5h4l1-2zm-3 6h12l-1 12H7L6 9z"/></svg>
         </button>
         <span class="dot" class:live={phase === 'recording'} aria-hidden="true"></span>
         <span class="elapsed" data-testid="voice-elapsed">{formatDuration(elapsed)}</span>
         <span class="spacer"></span>
         {#if phase === 'recording'}
           <button class="icon" onclick={() => recorder.pause()} aria-label="Pause" title="Pause">⏸</button>
         {:else}
           <button class="icon" onclick={listen} aria-label={listening ? 'Pause' : 'Écouter'} title={listening ? 'Pause' : 'Écouter'}>{listening ? '⏸' : '▶︎'}</button>
         {/if}
         <button class="send" onclick={sendVoice} aria-label="Envoyer le vocal" title="Envoyer le vocal">
           <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M12 4l7 7-1.4 1.4L13 7.8V20h-2V7.8l-4.6 4.6L5 11z"/></svg>
         </button>
       </div>
     {:else}
       <div class="bar"> … (inchangé jusqu'au bouton d'envoi) … </div>
     {/if}
   ```
   Dans la barre normale, le bouton `.send` existant passe dans la branche `{:else}` de :
   ```svelte
       {#if showsMicrophone}
         {#if canRecord}
           <button class="send mic" onclick={startVoice} aria-label="Enregistrer un vocal" title="Enregistrer un vocal">
             <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M12 15a3 3 0 0 0 3-3V6a3 3 0 0 0-6 0v6a3 3 0 0 0 3 3zm5-3a5 5 0 0 1-10 0H5a7 7 0 0 0 6 6.9V21h2v-2.1a7 7 0 0 0 6-6.9h-2z"/></svg>
           </button>
         {:else}
           <span class="send mic unsupported" role="img" aria-label={NO_RECORDING} title={NO_RECORDING}>
             <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M12 15a3 3 0 0 0 3-3V6a3 3 0 0 0-6 0v6a3 3 0 0 0 3 3zm5-3a5 5 0 0 1-10 0H5a7 7 0 0 0 6 6.9V21h2v-2.1a7 7 0 0 0 6-6.9h-2z"/></svg>
           </span>
         {/if}
       {:else}
         <button class="send" …existant…>…</button>
       {/if}
   ```
5. Styles :
   ```css
     .recording { align-items: center; min-height: 40px; }
     .dot { width: 10px; height: 10px; border-radius: 50%; background: var(--meta); flex: none; }
     .dot.live { background: #e0245e; animation: blink 1s infinite; }
     @keyframes blink { 50% { opacity: 0.3; } }
     .elapsed { font-variant-numeric: tabular-nums; }
     .spacer { flex: 1; }
     .danger { color: var(--failure); }
     .mic.unsupported { background: var(--meta); opacity: 0.35; cursor: help; }
   ```

- [ ] **Step 4: La vue de conversation**

Dans `ConversationView.svelte` :

1. Après `sendPhoto` :
   ```ts
     /** A voice take (#14), quoting the message shown when « Envoyer » was clicked. */
     function sendVoice(audio: Blob, durationMs: number) {
       error = null
       session.sendVoice(conversationId, audio, durationMs, reply?.id ?? null)
       reply = null
       tick().then(toBottom)
     }

     // Another conversation, or leaving it: an unsent take is dropped (the player stops: task 6).
     $effect(() => {
       void conversationId
       return () => composer?.discardVoice()
     })
   ```
2. `<Composer … onSend={send} onPhoto={sendPhoto} onVoice={sendVoice} onVoiceError={(m) => (error = m)} … />`.

- [ ] **Step 5: Vérifier**

Run: `cd web && npm test && npm run check`
Expected: PASS, 0 erreur.

À la main : `cd server && cargo build && cd ../web && npm run build`, serveur local (`WEB_DIR=$PWD/dist` côté serveur, voir `web/e2e/env.ts` pour les variables), Chrome : le micro remplace « Envoyer » quand le champ est vide, l'autorisation du site est demandée au premier clic, « ⏸ » puis « ▶︎ » rejoue la prise, « Envoyer le vocal » ajoute une bulle en attente. Bloquer le micro dans les réglages du site : le message s'affiche. Firefox : le micro grisé avec l'infobulle.

- [ ] **Step 6: Commit**

```bash
git add web/src
git commit -m "feat(web): record voice messages from the composer (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 6: Web : lecteur dans la bulle, transcription, parcours Playwright

**Files:**
- Create: `web/src/ui/VoiceMessage.svelte`
- Modify: `web/src/ui/Bubble.svelte` (contenu `voice`)
- Modify: `web/src/ui/ConversationView.svelte` (arrêt de la lecture en changeant de conversation)
- Create: `web/e2e/fake-whisper.mjs`
- Modify: `web/e2e/env.ts` (`WHISPER_PORT`, `WHISPER_URL`), `web/e2e/server.sh` (lance le faux Whisper)
- Modify: `web/e2e/web.spec.ts` (nouveau parcours)

**Interfaces:**
- Consumes: `transcriptState`, `transcriptLine`, `formatDuration`, `seekFraction` (tâche 4) ; `OutboxItem.duration_ms` (tâche 4) ; `Composer.discardVoice`, `voicePlayback` (`current`, `expired`, `claim(id)`, `release(id)`, `stop()`) (tâche 5).
- Produces: `VoiceMessage.svelte` (props `mediaId: string | null`, `voice: Voice | null`, `durationMs: number`) ; `data-testid` `voice`, `voice-transcript`.

- [ ] **Step 1: Le parcours Playwright (il échoue)**

`web/e2e/fake-whisper.mjs` :

```js
// A stand-in for whisper-server in the end-to-end tests (#14): every POST gets the same transcript,
// in the shape of whisper.cpp's `/inference` answer.
import { createServer } from 'node:http'

const port = Number(process.argv[2] ?? 8398)
createServer((request, response) => {
  request.resume()
  request.on('end', () => {
    response.writeHead(200, { 'Content-Type': 'application/json' })
    response.end(JSON.stringify({ text: ' Bonjour depuis le faux Whisper.' }))
  })
}).listen(port, '127.0.0.1')
```

`web/e2e/env.ts` : `export const WHISPER_PORT = 8398` ; dans `serverEnv` :

```ts
  WHISPER_URL: `http://127.0.0.1:${WHISPER_PORT}/inference`,
  WHISPER_TIMEOUT_SECS: '10',
```

`web/e2e/server.sh` : le script `node -e` lance aussi le faux Whisper et l'arrête avec le serveur :

```bash
exec node --experimental-strip-types -e "
import('./env.ts').then(({ SERVER, serverEnv, WHISPER_PORT }) => {
  const { spawn } = require('node:child_process')
  const whisper = spawn('node', ['fake-whisper.mjs', String(WHISPER_PORT)], { stdio: 'inherit' })
  const child = spawn(SERVER, [], { env: serverEnv, stdio: 'inherit' })
  for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => { whisper.kill(signal); child.kill(signal) })
  child.on('exit', (code) => { whisper.kill(); process.exit(code ?? 0) })
})"
```

(Si le plan 1 attend d'autres variables pour Whisper — `AI_TOKEN` obligatoire avec `WHISPER_URL`, autre chemin —, les reprendre de `server/.env.example`.)

Dans `web.spec.ts` : `import { readFileSync } from 'node:fs'` en tête, puis à la fin :

```ts
const VOICE_M4A = new URL('../../server/tests/fixtures/voice-2s.m4a', import.meta.url)

/** No real microphone in the test browser: a MediaRecorder that hands over the 2-second fixture. */
async function fakeMicrophone(page: Page) {
  await page.addInitScript((base64: string) => {
    const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0))
    class FakeRecorder {
      static isTypeSupported(type: string) { return type.startsWith('audio/mp4') }
      state = 'inactive'
      ondataavailable: ((event: { data: Blob }) => void) | null = null
      onstop: (() => void) | null = null
      start() { this.state = 'recording' }
      stop() {
        this.state = 'inactive'
        this.ondataavailable?.({ data: new Blob([bytes], { type: 'audio/mp4' }) })
        setTimeout(() => this.onstop?.(), 0)
      }
    }
    Object.defineProperty(window, 'MediaRecorder', { value: FakeRecorder, configurable: true })
    Object.defineProperty(navigator, 'mediaDevices', {
      value: { getUserMedia: async () => ({ getTracks: () => [{ stop() {} }] }) },
      configurable: true,
    })
  }, readFileSync(VOICE_M4A).toString('base64'))
}

test('a voice message: recorded, sent, transcribed live; one from the app plays (#14)', async ({ page, request }) => {
  await fakeMicrophone(page)
  const { tom, conversation } = await directWithTom(page, request)
  await page.goto(`/c/${conversation}`)

  // The microphone stands where « Envoyer » is while the field is empty.
  const mic = page.getByRole('button', { name: 'Enregistrer un vocal' })
  await expect(mic).toBeVisible()
  await page.getByTestId('composer').fill('x')
  await expect(mic).toBeHidden()
  await page.getByTestId('composer').fill('')

  // Under a second: nothing is sent.
  await mic.click()
  await expect(page.getByTestId('voice-recording')).toBeVisible()
  await page.getByRole('button', { name: 'Envoyer le vocal' }).click()
  await expect(page.getByTestId('voice-recording')).toBeHidden()
  await expect(page.getByTestId('voice')).toHaveCount(0)

  // A real take: sent, then its transcript arrives by message.updated.
  await mic.click()
  await page.waitForTimeout(1_500)
  await page.getByRole('button', { name: 'Envoyer le vocal' }).click()
  const mine = page.getByTestId('voice').last()
  await expect(mine).toBeVisible()
  await expect(mine.getByTestId('voice-transcript')).toHaveText('Bonjour depuis le faux Whisper.', { timeout: 30_000 })
  await expect(mine).toContainText('0:02')
  await expect(page.getByTestId('messages')).not.toContainText('modifié')

  // Tom's app sends one: Léa's list shows it, and her browser fetches the audio when she plays it.
  const upload = await request.post(`${BASE}/media`, {
    headers: { Authorization: `Bearer ${tom.token}` },
    multipart: { purpose: 'voice', file: { name: 'voice.m4a', mimeType: 'audio/mp4', buffer: readFileSync(VOICE_M4A) } },
  })
  expect(upload.ok()).toBe(true)
  const media = await upload.json()
  expect(media.duration_ms).toBeGreaterThan(1_000)
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'voice', body: '', media_id: media.id, reply_to_id: null })
  await expect(page.getByTestId('voice')).toHaveCount(2)
  await expect(page.getByTestId('conversation-row').first()).toContainText('🎤 Message vocal (0:02)')
  const fetched = page.waitForResponse((response) => response.url().endsWith(`/media/${media.id}`))
  await page.getByTestId('voice').last().getByRole('button', { name: 'Écouter le vocal' }).click()
  expect([200, 206]).toContain((await fetched).status())
})
```

Run: `cd server && cargo build && cd ../web && npm run build && npx playwright test -g "a voice message"`
Expected: FAIL (aucun élément `voice`).

- [ ] **Step 2: Un seul lecteur à la fois**

`web/src/ui/voicePlayback.svelte.ts` existe déjà (tâche 5, étape 3) : rien à faire.

- [ ] **Step 3: La vue du vocal**

`web/src/ui/VoiceMessage.svelte` :

```svelte
<script lang="ts">
  import type { Voice } from '../lib/api/types'
  import { formatDuration, seekFraction, transcriptLine, transcriptState } from '../lib/logic/voice'
  import { voicePlayback } from './voicePlayback.svelte'

  // A voice message in its bubble (#14): ▶︎, a bar to click, the length (the position while
  // playing), then the transcript, or the summary past a minute. Expired: « Audio expiré ».
  let { mediaId, voice, durationMs }: { mediaId: string | null; voice: Voice | null; durationMs: number } = $props()

  let audio: HTMLAudioElement | undefined = $state()
  let playing = $state(false)
  let position = $state(0)
  let showsFull = $state(false)

  const expired = $derived(!!voice?.audio_expired || (!!mediaId && !!voicePlayback.expired[mediaId]))
  const transcript = $derived(transcriptState(voice, expired))
  const progress = $derived(durationMs > 0 ? Math.min(1, position / durationMs) : 0)

  // Another bubble started, or the conversation changed: pause.
  $effect(() => {
    if (mediaId && voicePlayback.current !== mediaId && audio && !audio.paused) audio.pause()
  })

  function play() {
    if (!audio || !mediaId) return
    voicePlayback.claim(mediaId)
    void audio.play().catch(() => {})
  }

  function toggle() {
    if (!audio) return
    if (audio.paused) play()
    else audio.pause()
  }

  function seekTo(fraction: number) {
    if (!audio || !mediaId) return
    audio.currentTime = (durationMs / 1000) * fraction
    position = durationMs * fraction
    if (audio.paused) play()
  }

  function clicked(event: MouseEvent) {
    const rect = (event.currentTarget as HTMLElement).getBoundingClientRect()
    seekTo(seekFraction(event.clientX - rect.left, rect.width))
  }

  function key(event: KeyboardEvent) {
    const step = 5_000 / Math.max(durationMs, 1)
    if (event.key === 'ArrowRight') seekTo(Math.min(1, progress + step))
    else if (event.key === 'ArrowLeft') seekTo(Math.max(0, progress - step))
    else return
    event.preventDefault()
  }

  /** The browser could not load the file: gone (410), or another failure. */
  async function failed() {
    playing = false
    if (!mediaId) return
    const response = await fetch(`/media/${mediaId}`, { headers: { Range: 'bytes=0-0' } }).catch(() => null)
    if (response?.status === 410) voicePlayback.expired[mediaId] = true
  }
</script>

<div class="voice" data-testid="voice">
  {#if expired}
    <p class="expired">Audio expiré</p>
  {:else}
    <div class="player">
      <button class="play" onclick={toggle} disabled={!mediaId} aria-label={playing ? 'Pause' : 'Écouter le vocal'} title={playing ? 'Pause' : 'Écouter le vocal'}>
        {#if playing}
          <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M7 5h4v14H7zm6 0h4v14h-4z"/></svg>
        {:else}
          <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M8 5v14l11-7z"/></svg>
        {/if}
      </button>
      <div class="track" role="slider" tabindex="0" aria-label="Position" aria-valuemin={0} aria-valuemax={100}
        aria-valuenow={Math.round(progress * 100)} onclick={clicked} onkeydown={key}>
        <div class="fill" style:width="{progress * 100}%"></div>
      </div>
      <span class="time">{formatDuration(playing || position > 0 ? position : durationMs)}</span>
      {#if mediaId}
        <audio bind:this={audio} src="/media/{mediaId}" preload="none"
          onplay={() => (playing = true)}
          onpause={() => (playing = false)}
          onended={() => { playing = false; position = 0; if (mediaId) voicePlayback.release(mediaId) }}
          ontimeupdate={() => { if (audio) position = audio.currentTime * 1000 }}
          onerror={failed}></audio>
      {/if}
    </div>
  {/if}
  {#if transcript.kind === 'summary'}
    <p class="transcript" data-testid="voice-transcript">{transcriptLine(transcript)}</p>
    {#if showsFull}<p class="transcript">{transcript.full}</p>{/if}
    <button class="more" onclick={() => (showsFull = !showsFull)}>{showsFull ? 'Masquer la transcription' : 'Voir la transcription'}</button>
  {:else}
    <p class="transcript" class:muted={transcript.kind !== 'text'} data-testid="voice-transcript">{transcriptLine(transcript)}</p>
  {/if}
</div>

<style>
  .voice { display: grid; gap: 4px; min-width: 220px; }
  .player { display: flex; align-items: center; gap: 8px; }
  .play { width: 32px; height: 32px; border-radius: 50%; border: 0; background: rgb(127 127 127 / 0.2); color: inherit; display: grid; place-items: center; flex: none; }
  .play:disabled { opacity: 0.4; }
  .track { flex: 1; height: 24px; display: flex; align-items: center; cursor: pointer; position: relative; }
  .track::before { content: ''; position: absolute; left: 0; right: 0; height: 4px; border-radius: 2px; background: currentColor; opacity: 0.3; }
  .fill { position: relative; height: 4px; border-radius: 2px; background: currentColor; }
  .time { font-size: 0.75em; font-variant-numeric: tabular-nums; opacity: 0.8; }
  .expired { margin: 0; font-size: 0.85em; opacity: 0.8; }
  .transcript { margin: 0; font-size: 0.9em; white-space: pre-wrap; }
  .transcript.muted { font-style: italic; opacity: 0.8; }
  .more { justify-self: start; border: 0; background: none; padding: 0; color: inherit; font-weight: 600; font-size: 0.82em; text-decoration: underline; }
</style>
```

- [ ] **Step 4: La bulle et la conversation**

`Bubble.svelte` : `import VoiceMessage from './VoiceMessage.svelte'` ; après le bloc `{#if kind === 'image' && !deleted} … {/if}` :

```svelte
          {#if kind === 'voice' && !deleted}
            <VoiceMessage mediaId={message?.media_id ?? null} voice={message?.voice ?? null}
              durationMs={message?.voice?.duration_ms ?? item?.duration_ms ?? 0} />
          {/if}
```

`ConversationView.svelte` : `import { voicePlayback } from './voicePlayback.svelte'` ; dans l'`$effect` de la tâche 5, le retour devient `return () => { composer?.discardVoice(); voicePlayback.stop() }`.

- [ ] **Step 5: Vérifier**

Run: `cd web && npm test && npm run check`
Expected: PASS, 0 erreur.

Run: `cd server && cargo build && cd ../web && npm run build && npm run e2e`
Expected: tous les parcours PASS, dont « a voice message ».

Note : le Chromium de Playwright ne décode pas l'AAC ; le parcours vérifie que le fichier est demandé (200 ou 206), pas le son. La lecture se vérifie à la main dans Chrome et Safari : ▶︎ joue, un clic sur la barre avance, un autre vocal arrête le premier, changer de conversation arrête la lecture.

- [ ] **Step 6: Commit**

```bash
git add web
git commit -m "feat(web): play voice messages and show their transcript (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 7: Android kit : modèle, base (version 4), envoi, textes

**Files:**
- Modify: `android/kit/src/main/java/com/riento/bije/kit/model/Dtos.kt` (`VoiceDto`, `MessageDto.voice`, `UploadResponse.durationMs`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Records.kt` (`MessageRecord.voice`, `OutboxRecord.hasUpload`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Db.kt` (`VERSION = 4`, `migrate`, `SCHEMA`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/net/ApiClient.kt` (`MediaPurpose.VOICE`), `net/HttpApiClient.kt` (`Multipart.body`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Store.kt` (`enqueueVoice`), `sync/Outbox.kt`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/session/LiveSession.kt` (`sendVoice`, après `sendPhoto`)
- Create: `android/kit/src/main/java/com/riento/bije/kit/presentation/Voice.kt`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Queries.kt` (`previewText` et ses deux appels), `presentation/MessageText.kt`, `presentation/LocalAlert.kt`, `presentation/ReactionStats.kt`
- Create: `android/kit/src/test/java/com/riento/bije/kit/presentation/VoiceTest.kt`
- Modify: `android/kit/src/test/java/com/riento/bije/kit/store/DbMigrationTest.kt`, `sync/OutboxTest.kt`, `model/ContractFixturesTest.kt`, `net/HttpApiClientTest.kt`

**Interfaces:**
- Produces (mêmes noms que BijeKit, en Kotlin) :
  - `@Serializable data class VoiceDto(val durationMs: Long, val status: String = "pending", val transcript: String? = null, val summary: String? = null, val audioExpired: Boolean = false)` ; `MessageDto.voice: VoiceDto? = null` ; `MessageRecord.voice: VoiceDto? = null` (dernier paramètre) ; `UploadResponse.durationMs: Long? = null`.
  - `MediaPurpose.VOICE` (`wire = "voice"`, `fileName = "voice.m4a"`, `mime = "audio/mp4"`) ; `Multipart.body(file: ByteArray, purpose, boundary)`.
  - `Store.enqueueVoice(conversationId, audio: ByteArray, durationMs: Long, replyToId, authorId, now): String` ; `OutboxRecord.hasUpload`.
  - `LiveSession.sendVoice(audio: ByteArray, durationMs: Long, conversationId: String, replyToId: String?)`.
  - `object Voice { MAX_MS = 300_000L; MIN_MS = 1_000L; isSendable(Long); duration(Long); preview(Long?); transcript(VoiceDto?, expired = false): VoiceTranscript; spoken(VoiceDto?, expired = false) }` ; `sealed interface VoiceTranscript { val line: String; Pending; Unavailable; NoSpeech; Text(text); Summary(summary, full) }`.
  - `Queries.previewText(kind, body, deleted, voiceDurationMs: Long? = null)` ; `MessageText.accessibilityLabel(…, receipt, voice: VoiceDto? = null, zone)`.

- [ ] **Step 1: Tests (ils échouent)**

`android/kit/src/test/java/com/riento/bije/kit/presentation/VoiceTest.kt` :

```kotlin
package com.riento.bije.kit.presentation

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.Fixture
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.UploadResponse
import com.riento.bije.kit.model.VoiceDto
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.MediaPurpose
import com.riento.bije.kit.net.Multipart
import com.riento.bije.kit.store.ApplyOutcome
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.sync.Outbox
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Voice messages (#14) in the kit: port of BijeKit `VoiceTests`. */
@RunWith(RobolectricTestRunner::class)
class VoiceTest {
    private fun voice(status: String = "pending", transcript: String? = null, summary: String? = null, ms: Long = 42_000, expired: Boolean = false) =
        VoiceDto(ms, status, transcript, summary, expired)

    @Test
    fun durationRoundsToTheSecond() {
        assertEquals("0:00", Voice.duration(0))
        assertEquals("0:42", Voice.duration(42_000))
        assertEquals("0:42", Voice.duration(42_499))
        assertEquals("0:43", Voice.duration(42_500))
        assertEquals("1:35", Voice.duration(95_000))
        assertEquals("5:00", Voice.duration(Voice.MAX_MS))
        assertEquals("0:00", Voice.duration(-600))
    }

    @Test
    fun sendableFromOneSecond() {
        assertFalse(Voice.isSendable(999))
        assertTrue(Voice.isSendable(1_000))
    }

    @Test
    fun previews() {
        assertEquals("🎤 Message vocal (0:42)", Voice.preview(42_000))
        assertEquals("🎤 Message vocal", Voice.preview(null))
        assertEquals("🎤 Message vocal (0:42)", Queries.previewText("voice", "", false, 42_000))
        assertEquals("Message supprimé", Queries.previewText("voice", "", true, 42_000))
        assertEquals("🎤 Message vocal", ReactionStats.starText("voice", ""))
    }

    @Test
    fun transcriptStates() {
        assertEquals(VoiceTranscript.Pending, Voice.transcript(null))
        assertEquals(VoiceTranscript.Pending, Voice.transcript(voice()))
        assertEquals(VoiceTranscript.Unavailable, Voice.transcript(voice("failed")))
        assertEquals(VoiceTranscript.NoSpeech, Voice.transcript(voice("done", " \n")))
        assertEquals(VoiceTranscript.Text("Salut"), Voice.transcript(voice("done", "Salut")))
        val long = voice("done", "Tout le texte", "En bref", 95_000)
        assertEquals(VoiceTranscript.Summary("En bref", "Tout le texte"), Voice.transcript(long))
        assertEquals(VoiceTranscript.Text("Tout le texte"), Voice.transcript(long.copy(summary = null)))
        assertEquals(VoiceTranscript.Text("Tout le texte"), Voice.transcript(long.copy(audioExpired = true)))
        assertEquals(VoiceTranscript.Text("Tout le texte"), Voice.transcript(long, expired = true))
        assertEquals("Transcription…", VoiceTranscript.Pending.line)
        assertEquals("Transcription indisponible", VoiceTranscript.Unavailable.line)
        assertEquals("(aucune parole détectée)", VoiceTranscript.NoSpeech.line)
        assertEquals("✨ Résumé : En bref", Voice.transcript(long).line)
    }

    @Test
    fun spokenLabels() {
        assertEquals("Message vocal, 0:42. Transcription : Salut", Voice.spoken(voice("done", "Salut")))
        assertEquals("Message vocal, 1:35. Résumé : Bref", Voice.spoken(voice("done", "Tout", "Bref", 95_000)))
        assertEquals("Message vocal, 0:42, audio expiré. Transcription : Salut", Voice.spoken(voice("done", "Salut", expired = true)))
        assertEquals("Message vocal, 0:03. Transcription indisponible", Voice.spoken(voice("failed", ms = 3_000)))
    }

    @Test
    fun localAlertBody() {
        val message = Make.message("v1", "g", seq = 1, body = "", kind = "voice", createdAt = Make.t0).copy(voice = voice())
        val content = LocalAlert.content(
            message, Make.ME, "Moi", listOf("Tom"), "Tom", true,
            LocalAlert.Conversation("direct", null, null), now = Make.t0.plusSeconds(5),
        )
        assertEquals("🎤 Message vocal (0:42)", content?.body)
    }

    @Test
    fun messageDecodesVoiceAndOlderShapes() {
        val json = """{"id":"m","conversation_id":"g","seq":1,"author_id":"tom","kind":"voice","body":"","media_id":"a","created_at":"2026-10-12T10:00:00Z","voice":{"duration_ms":42000,"status":"done","transcript":"Salut","summary":null,"audio_expired":false}}"""
        assertEquals(voice("done", "Salut"), BijeJson.decodeFromString<MessageDto>(json).voice)
        assertFalse(BijeJson.decodeFromString<VoiceDto>("""{"duration_ms":1000,"status":"pending"}""").audioExpired)
        assertNull(Fixture.decode<MessageDto>("message").voice)
        assertEquals("pending", Fixture.decode<MessageDto>("voice_message_pending").voice?.status)
        assertNotNull(Fixture.decode<MessageDto>("voice_message").voice?.transcript)
        assertNotNull(Fixture.decode<UploadResponse>("upload_voice").durationMs)
    }

    @Test
    fun multipartForVoice() {
        val text = String(Multipart.body(byteArrayOf(0, 1), MediaPurpose.VOICE, "XYZ").data)
        assertTrue(text.contains("name=\"purpose\"\r\n\r\nvoice\r\n"))
        assertTrue(text.contains("filename=\"voice.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n"))
    }

    @Test
    fun voiceSurvivesTheStoreAndPreviews() {
        val store = Store.inMemory()
        val message = Make.message("v1", "g", seq = 1, body = "", kind = "voice").copy(voice = voice("done", "Salut"))
        store.applySnapshot(Make.snapshot(listOf(message)), cursor = 1)
        assertEquals(message.voice, store.message("v1")?.voice)
        val preview = store.db.read { Queries.conversationList(it, Make.ME) }.single().lastMessage?.text
        assertEquals("🎤 Message vocal (0:42)", preview)
    }

    @Test
    fun updatedEventBringsTheTranscript() {
        val store = Store.inMemory()
        val message = Make.message("v1", "g", seq = 1, body = "", kind = "voice").copy(voice = voice())
        store.applySnapshot(Make.snapshot(listOf(message)), cursor = 10)
        val done = message.copy(voice = voice("done", "Salut"))
        assertEquals(ApplyOutcome.APPLIED, store.applyEvents(listOf(Make.event(11, EventPayload.MessageUpdated(done), "g")), 11, me = Make.ME))
        assertEquals(VoiceTranscript.Text("Salut"), Voice.transcript(store.message("v1")?.voice))
        assertNull("a transcript is not an edit", store.message("v1")?.editedAt)
    }

    @Test
    fun voiceIsUploadedAsVoiceThenSent() = runBlocking<Unit> {
        val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
        val clientId = store.enqueueVoice("g", byteArrayOf(1, 2, 3), 4_200, null, Make.ME)
        val pending = store.message(MessageRecord.localId(clientId))!!
        assertEquals("voice", pending.kind)
        assertEquals(4_200L, pending.voice?.durationMs)
        val api = FakeApiClient()
        api.uploadHandler = { data, purpose ->
            assertEquals(MediaPurpose.VOICE, purpose)
            assertArrayEquals(byteArrayOf(1, 2, 3), data)
            UploadResponse("a1", 0, 0, 3, "audio/mp4", durationMs = 4_180)
        }
        api.sendHandler = { sent ->
            MessageDto(id = "s1", conversationId = sent.conversationId, seq = 1, authorId = Make.ME, kind = sent.kind,
                body = sent.body ?: "", mediaId = sent.mediaId, clientId = sent.clientId, createdAt = Make.t0, voice = VoiceDto(4_180))
        }
        Outbox(api, store).flush()
        assertEquals("voice", api.sent.single().kind)
        assertEquals("a1", api.sent.single().mediaId)
        assertEquals("", api.sent.single().body)
        assertEquals(DeliveryStatus.SENT, store.message("s1")?.status)
        assertEquals(4_180L, store.message("s1")?.voice?.durationMs)
    }

    @Test
    fun uploadedVoiceIsNotReuploaded() = runBlocking<Unit> {
        val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
        store.enqueueVoice("g", byteArrayOf(1), 2_000, null, Make.ME)
        val api = FakeApiClient()
        api.uploadHandler = { _, _ -> UploadResponse("a1", 0, 0, 1, "audio/mp4", durationMs = 2_000) }
        api.sendHandler = { throw ApiError.Transport("offline") }
        Outbox(api, store).flush()
        api.sendHandler = { sent ->
            MessageDto(id = "s1", conversationId = sent.conversationId, seq = 1, authorId = Make.ME, kind = sent.kind,
                mediaId = sent.mediaId, clientId = sent.clientId, createdAt = Make.t0)
        }
        Outbox(api, store).flush()
        assertEquals(1, api.calls.count { it.startsWith("upload") })
        assertEquals("a1", api.sent.last().mediaId)
    }
}
```


`DbMigrationTest.kt` : dans `writeVersion1`, la chaîne de `replace` gagne `.replace(", voice TEXT", "")`. Ajouter :

```kotlin
    /** Version 3 (#95) had no voice column; voice messages it synced lack their voice data: resync. */
    @Test
    fun version3GainsTheVoiceColumnAndResyncsFromZero() {
        val v3 = object : SQLiteOpenHelper(context, name, null, 3) {
            override fun onCreate(db: SQLiteDatabase) = Db.SCHEMA.map { it.replace(", voice TEXT", "") }.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v3.writableDatabase.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42')")
        v3.close()
        val store = Store.onDisk(context, name)
        assertEquals(0L, store.cursor())
        assertTrue(store.db.read { db -> db.rawQuery("PRAGMA table_info(messages)", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(1)) } } }.contains("voice"))
    }
```

`ContractFixturesTest.kt`, map `decoders` : ajouter (s'ils n'y sont pas déjà, le plan 1 a pu les mettre) :

```kotlin
        "voice_message_pending" to { BijeJson.decodeFromString<MessageDto>(it) },
        "voice_message" to { BijeJson.decodeFromString<MessageDto>(it) },
        "upload_voice" to { BijeJson.decodeFromString<UploadResponse>(it) },
```

`HttpApiClientTest.kt` : rien à changer (l'appel `Multipart.body(bytes, MediaPurpose.AVATAR, "XYZ")` est positionnel).

- [ ] **Step 2: Modèle et base**

1. `Dtos.kt`, avant `MessageDto` :
   ```kotlin
   /** A voice message's length and transcript (#14); null on other kinds and from older servers. */
   @Serializable
   data class VoiceDto(
       val durationMs: Long,
       /** "pending" | "done" | "failed" */
       val status: String = "pending",
       /** null until done; "" when no speech was detected. */
       val transcript: String? = null,
       /** Only past a minute, when the AI could make one. */
       val summary: String? = null,
       /** The server deleted the audio (retention): « Audio expiré ». */
       val audioExpired: Boolean = false,
   )
   ```
   `MessageDto` gagne en dernier `/** Voice messages only (#14). */ val voice: VoiceDto? = null` ; `UploadResponse` gagne `val durationMs: Long? = null` en dernier.
2. `Records.kt`, `MessageRecord` : dernier paramètre `/** Voice messages only (#14), stored as JSON. */ val voice: VoiceDto? = null` ; dans `values()` : `put("voice", voice?.let { BijeJson.encodeToString(VoiceDto.serializer(), it) })` ; `of(dto, …)` passe `dto.voice` ; `pending(…)` gagne `voice: VoiceDto? = null` en dernier et le passe ; `from(c)` lit `c.strOrNull("voice")?.let { runCatching { BijeJson.decodeFromString(VoiceDto.serializer(), it) }.getOrNull() }`. `OutboxRecord` gagne :
   ```kotlin
       /** Photos and voice messages upload their bytes (`imageData`, whatever the kind) before the send. */
       val hasUpload get() = kind == "image" || kind == "voice"
   ```
3. `Db.kt` : `const val VERSION = 4` ; dans `migrate` :
   ```kotlin
               if (oldVersion < 4) {
                   // #14. Voice messages synced by an older app lack their voice data: the next sync is a snapshot.
                   db.execSQL("ALTER TABLE messages ADD COLUMN voice TEXT")
                   db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
               }
   ```
   et dans `SCHEMA`, la table `messages` finit par `status TEXT NOT NULL, localOrder INTEGER NOT NULL, voice TEXT)`. Commentaires de l'outbox : `kind` « text | image | voice », `imageData` « bytes to upload (JPEG, or m4a for a voice) ».

- [ ] **Step 3: Envoi**

1. `ApiClient.kt` :
   ```kotlin
   /** `purpose` of `POST /media`, and the file part it carries (a JPEG, or the m4a of a voice message, #14). */
   enum class MediaPurpose(val wire: String, val fileName: String = "photo.jpg", val mime: String = "image/jpeg") {
       MESSAGE("message"), AVATAR("avatar"), VOICE("voice", "voice.m4a", "audio/mp4"),
   }
   ```
2. `HttpApiClient.kt`, `Multipart.body(file: ByteArray, purpose: MediaPurpose, boundary: …)` : lignes `filename=\"${purpose.fileName}\"` et `Content-Type: ${purpose.mime}`, `out.write(file)` ; dans `uploadMedia`, renommer le paramètre `jpeg` en `file` (interface `ApiClient` et `FakeApiClient` compris, appel positionnel ailleurs).
3. `Store.kt` :
   ```kotlin
       /** Optimistic voice send (#14): the m4a waits in the outbox until uploaded; the pending bubble shows [durationMs]. */
       fun enqueueVoice(
           conversationId: String, audio: ByteArray, durationMs: Long, replyToId: String?, authorId: String, now: Instant = Instant.now(),
       ) = enqueue(conversationId, "voice", "", audio, replyToId, authorId, now, VoiceDto(durationMs))
   ```
   `enqueue` gagne `voice: VoiceDto? = null` en dernier et le passe à `MessageRecord.pending(…, voice = voice)`.
4. `Outbox.kt` : `if (item.hasUpload && mediaId == null) {`, `val bytes = item.imageData`, `val purpose = if (item.kind == "voice") MediaPurpose.VOICE else MediaPurpose.MESSAGE`, `api.uploadMedia(bytes, purpose) { onProgress(item.clientId, it) }` ; les trois `if (item.kind == "image") onProgress(item.clientId, null)` deviennent `if (item.hasUpload) …`.
5. `LiveSession.kt`, après `sendPhoto` :
   ```kotlin
       /** A recorded voice message (#14), at least [Voice.MIN_MS] long: queued like a photo. */
       fun sendVoice(audio: ByteArray, durationMs: Long, conversationId: String, replyToId: String?) {
           io.launch {
               store.enqueueVoice(conversationId, audio, durationMs, replyToId, me)
               outbox.flush()
           }
       }
   ```

- [ ] **Step 4: Textes**

`android/kit/src/main/java/com/riento/bije/kit/presentation/Voice.kt` :

```kotlin
package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.VoiceDto

/** Rules and texts of voice messages (#14), as BijeKit `Voice`. */
object Voice {
    /** The recording stops by itself at 5:00. */
    const val MAX_MS = 300_000L
    /** Shorter takes are not sent. */
    const val MIN_MS = 1_000L

    fun isSendable(durationMs: Long) = durationMs >= MIN_MS

    /** « 0:42 », « 5:00 »: rounded to the nearest second. */
    fun duration(ms: Long): String {
        val seconds = maxOf(0L, (ms + 500) / 1000)
        return "${seconds / 60}:${(seconds % 60).toString().padStart(2, '0')}"
    }

    /** List preview, quote, notification. */
    fun preview(durationMs: Long?) = if (durationMs == null) "🎤 Message vocal" else "🎤 Message vocal (${duration(durationMs)})"

    /** [expired]: the app learnt from a 410 that the audio is gone (then never the summary). */
    fun transcript(voice: VoiceDto?, expired: Boolean = false): VoiceTranscript {
        if (voice == null) return VoiceTranscript.Pending
        return when (voice.status) {
            "failed" -> VoiceTranscript.Unavailable
            "done" -> {
                val text = voice.transcript.orEmpty().trim()
                val summary = voice.summary.orEmpty().trim()
                when {
                    text.isEmpty() -> VoiceTranscript.NoSpeech
                    summary.isEmpty() || expired || voice.audioExpired -> VoiceTranscript.Text(text)
                    else -> VoiceTranscript.Summary(summary, text)
                }
            }
            else -> VoiceTranscript.Pending
        }
    }

    /** TalkBack: « Message vocal, 0:42. Transcription : … ». */
    fun spoken(voice: VoiceDto?, expired: Boolean = false): String {
        var head = voice?.let { "Message vocal, ${duration(it.durationMs)}" } ?: "Message vocal"
        if (expired || voice?.audioExpired == true) head += ", audio expiré"
        return when (val t = transcript(voice, expired)) {
            is VoiceTranscript.Text -> "$head. Transcription : ${t.text}"
            is VoiceTranscript.Summary -> "$head. Résumé : ${t.summary}"
            else -> "$head. ${t.line}"
        }
    }
}

/** The transcript line of a voice bubble. */
sealed interface VoiceTranscript {
    val line: String

    data object Pending : VoiceTranscript { override val line = "Transcription…" }
    data object Unavailable : VoiceTranscript { override val line = "Transcription indisponible" }
    data object NoSpeech : VoiceTranscript { override val line = "(aucune parole détectée)" }
    data class Text(val text: String) : VoiceTranscript { override val line get() = text }
    /** Past a minute: the summary first, the whole text behind « Voir la transcription ». */
    data class Summary(val summary: String, val full: String) : VoiceTranscript { override val line get() = "✨ Résumé : $summary" }
}
```

- `Queries.kt` : `fun previewText(kind: String, body: String, deleted: Boolean, voiceDurationMs: Long? = null)`, après la ligne `system` : `if (kind == "voice") return Voice.preview(voiceDurationMs)` ; appels l. ~223 `previewText(last.kind, last.body, last.isDeleted, last.voice?.durationMs)` et l. ~274 `previewText(target.kind, target.body, target.isDeleted, target.voice?.durationMs)`.
- `MessageText.kt`, `accessibilityLabel` : paramètre `voice: VoiceDto? = null` après `receipt` ; `val content = if (kind == "voice" && !deleted) Voice.spoken(voice) else Queries.previewText(kind, body, deleted)`.
- `LocalAlert.kt` : branche `message.kind == "voice" -> Voice.preview(message.voice?.durationMs)` après celle de l'image.
- `ReactionStats.kt`, `starText` : première ligne `if (kind == "voice") return Voice.preview(null)`.

- [ ] **Step 5: Vérifier par la CI**

Pas de Java sur ce Mac. Pousser la branche et ouvrir la PR en brouillon (elle déclenche le job `android`) :

```bash
git add android
git commit -m "feat(android): kit models, stores and sends voice messages (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
git push -u origin feat/voice-clients
gh pr create --draft --base develop --title "Messages vocaux : les quatre clients (#14)" --body "Plan : docs/superpowers/plans/archive/2026-10-12-voice-messages-2-clients.md. En cours."
gh run list --branch feat/voice-clients --workflow android.yml --limit 1
gh run watch <id affiché> --exit-status
```

Expected: le run `android` passe (`:kit:testDebugUnitTest`, `:app:testDebugUnitTest`, `:app:assembleDebug`, `:app:lintDebug`). En cas d'échec : `gh run view <id> --log-failed`, corriger, nouveau commit, pousser, attendre le run suivant.

(Si la PR existe déjà, un simple `git push` relance la CI.)

---

### Task 8: Android : enregistreur, barre de saisie, permission du micro

**Files:**
- Modify: `android/app/src/main/AndroidManifest.xml` (`RECORD_AUDIO`)
- Create: `android/app/src/main/java/com/riento/bije/ui/conversation/VoiceRecorder.kt`
- Create: `android/app/src/main/java/com/riento/bije/ui/conversation/VoiceRecordingBar.kt` (barre et dialogue « micro refusé »)
- Modify: `android/app/src/main/java/com/riento/bije/ui/conversation/Composer.kt`
- Modify: `android/app/src/main/java/com/riento/bije/ui/conversation/ConversationScreen.kt`
- Create: `android/app/src/test/java/com/riento/bije/ui/conversation/ComposerVoiceTest.kt`

**Interfaces:**
- Consumes: `Voice.MAX_MS`, `Voice.isSendable`, `Voice.duration`, `LiveSession.sendVoice` (tâche 7).
- Produces: `data class VoiceTakeState(phase: Phase = IDLE, elapsedMs: Long = 0, isListening: Boolean = false) { enum class Phase { IDLE, RECORDING, REVIEW } }` ; `class VoiceRecorder(context)` : `state: StateFlow<VoiceTakeState>`, `start()`, `tick()`, `pause()`, `toggleListening()`, `finish(): Pair<ByteArray, Long>?`, `discard()` ; `@Composable VoiceRecordingBar(state, onDiscard, onPause, onListen, onSend)` ; `@Composable MicrophoneDeniedDialog(onDismiss)` ; `Composer(…, voice: VoiceTakeState = VoiceTakeState(), onStartVoice: (() -> Unit)? = null, onDiscardVoice: () -> Unit = {}, onPauseVoice: () -> Unit = {}, onListenVoice: () -> Unit = {}, onSendVoice: () -> Unit = {})` ; tags `composer.mic`, `voice.recording`, `voice.discard`, `voice.pause`, `voice.listen`, `voice.send`, `voice.elapsed`.

- [ ] **Step 1: Test Compose (il échoue)**

`android/app/src/test/java/com/riento/bije/ui/conversation/ComposerVoiceTest.kt` :

```kotlin
package com.riento.bije.ui.conversation

import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** The composer's voice part (#14): the microphone stands where « Envoyer » is, then the recording bar. */
@RunWith(RobolectricTestRunner::class)
class ComposerVoiceTest {
    @get:Rule val compose = createComposeRule()

    private fun show(draft: TextFieldState, voice: VoiceTakeState = VoiceTakeState(), onStart: () -> Unit = {}, onSendVoice: () -> Unit = {}) =
        compose.setContent {
            BijeTheme {
                Composer(
                    draft, isEditing = false, enabled = true, focusRequest = 0, onTyping = {}, onSend = {}, onPickPhoto = {},
                    onTakePhoto = null, onPasteImage = {}, voice = voice, onStartVoice = onStart, onSendVoice = onSendVoice,
                )
            }
        }

    @Test
    fun microphoneWhileEmptyThenSend() {
        val draft = TextFieldState()
        var started = 0
        show(draft, onStart = { started++ })
        compose.onNodeWithTag("composer.mic").assertIsDisplayed().performClick()
        assertEquals(1, started)
        compose.onNodeWithTag("composer.send").assertDoesNotExist()
        draft.setTextAndPlaceCursorAtEnd("Salut")
        compose.waitForIdle()
        compose.onNodeWithTag("composer.send").assertIsDisplayed()
        compose.onNodeWithTag("composer.mic").assertDoesNotExist()
    }

    @Test
    fun recordingBarShowsTheTimeAndSends() {
        var sent = 0
        show(TextFieldState(), VoiceTakeState(VoiceTakeState.Phase.RECORDING, 42_000), onSendVoice = { sent++ })
        compose.onNodeWithTag("voice.elapsed").assertTextEquals("0:42")
        compose.onNodeWithTag("voice.pause").assertIsDisplayed()
        compose.onNodeWithTag("composer.text").assertDoesNotExist()
        compose.onNodeWithTag("voice.send").performClick()
        assertEquals(1, sent)
    }

    @Test
    fun pausedTakeCanBeListenedTo() {
        show(TextFieldState(), VoiceTakeState(VoiceTakeState.Phase.REVIEW, 5_000))
        compose.onNodeWithTag("voice.listen").assertIsDisplayed()
        compose.onNodeWithTag("voice.pause").assertDoesNotExist()
    }
}
```

- [ ] **Step 2: Permission**

`AndroidManifest.xml`, après `POST_NOTIFICATIONS` :

```xml
    <!-- Voice messages (#14): asked on the first tap on the microphone. -->
    <uses-permission android:name="android.permission.RECORD_AUDIO" />
```

- [ ] **Step 3: L'enregistreur**

`android/app/src/main/java/com/riento/bije/ui/conversation/VoiceRecorder.kt` :

```kotlin
package com.riento.bije.ui.conversation

import android.content.Context
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import android.os.SystemClock
import com.riento.bije.kit.presentation.Voice
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.io.File

/** Where the composer's voice take stands (#14). */
data class VoiceTakeState(val phase: Phase = Phase.IDLE, val elapsedMs: Long = 0, val isListening: Boolean = false) {
    enum class Phase { IDLE, RECORDING, REVIEW }
}

/**
 * Records one voice message at a time (#14, iPhone `VoiceRecorder`): AAC in MPEG-4, mono, 44.1 kHz,
 * 48 kbit/s, stopped by itself at [Voice.MAX_MS]. « ⏸ » ends the take and keeps it for listening;
 * « Envoyer » hands its bytes over; « Supprimer » or leaving the conversation drops it.
 * Main thread only. RECORD_AUDIO must be granted before [start].
 */
class VoiceRecorder(private val context: Context) {
    private val _state = MutableStateFlow(VoiceTakeState())
    val state: StateFlow<VoiceTakeState> = _state.asStateFlow()
    private var recorder: MediaRecorder? = null
    private var listener: MediaPlayer? = null
    private var file: File? = null
    private var startedAt = 0L

    /** Throws when the microphone cannot be opened. */
    fun start() {
        discard()
        val output = File(context.cacheDir, "voice/voice-${System.currentTimeMillis()}.m4a").apply { parentFile?.mkdirs() }
        val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else @Suppress("DEPRECATION") MediaRecorder()
        try {
            r.setAudioSource(MediaRecorder.AudioSource.MIC)
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            r.setAudioChannels(1)
            r.setAudioSamplingRate(44_100)
            r.setAudioEncodingBitRate(48_000)
            r.setMaxDuration(Voice.MAX_MS.toInt())
            r.setOnInfoListener { _, what, _ -> if (what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_DURATION_REACHED) stopRecording() }
            r.setOutputFile(output.absolutePath)
            r.prepare()
            r.start()
        } catch (e: Exception) {
            r.release()
            output.delete()
            throw e
        }
        recorder = r
        file = output
        startedAt = SystemClock.elapsedRealtime()
        _state.value = VoiceTakeState(VoiceTakeState.Phase.RECORDING)
    }

    /** The running time; the screen calls it about every 200 ms while recording. */
    fun tick() {
        val s = _state.value
        if (s.phase == VoiceTakeState.Phase.RECORDING) {
            _state.value = s.copy(elapsedMs = minOf(Voice.MAX_MS, SystemClock.elapsedRealtime() - startedAt))
        }
    }

    /** « ⏸ »: the take ends here and can be listened to. */
    fun pause() = stopRecording()

    /** « ▶︎ » / « ⏸ » once paused. */
    fun toggleListening() {
        val f = file ?: return
        if (_state.value.phase != VoiceTakeState.Phase.REVIEW) return
        val player = listener ?: MediaPlayer().apply {
            setDataSource(f.absolutePath)
            prepare()
            setOnCompletionListener { _state.value = _state.value.copy(isListening = false) }
        }.also { listener = it }
        if (player.isPlaying) player.pause() else player.start()
        _state.value = _state.value.copy(isListening = player.isPlaying)
    }

    /** « Envoyer »: the take's bytes and length, null when shorter than [Voice.MIN_MS] (dropped). */
    fun finish(): Pair<ByteArray, Long>? {
        stopRecording()
        val durationMs = _state.value.elapsedMs
        val bytes = file?.takeIf { it.exists() && it.length() > 0 }?.readBytes()
        discard()
        return if (bytes != null && Voice.isSendable(durationMs)) bytes to durationMs else null
    }

    /** « Supprimer », leaving the conversation: nothing is kept. */
    fun discard() {
        listener?.release()
        listener = null
        recorder?.let { runCatching { it.stop() }; it.release() }
        recorder = null
        file?.delete()
        file = null
        _state.value = VoiceTakeState()
    }

    private fun stopRecording() {
        val r = recorder ?: return
        if (_state.value.phase != VoiceTakeState.Phase.RECORDING) return
        val elapsed = SystemClock.elapsedRealtime() - startedAt
        val stopped = runCatching { r.stop() }.isSuccess // fails when stopped right after starting: no usable take
        r.release()
        recorder = null
        val measured = if (stopped) file?.let(::durationOf) else 0L
        _state.value = VoiceTakeState(VoiceTakeState.Phase.REVIEW, minOf(Voice.MAX_MS, measured ?: elapsed))
    }

    private fun durationOf(f: File): Long? = runCatching {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(f.absolutePath)
            retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLong()
        } finally {
            retriever.release()
        }
    }.getOrNull()
}
```

- [ ] **Step 4: La barre et le dialogue**

`android/app/src/main/java/com/riento/bije/ui/conversation/VoiceRecordingBar.kt` :

```kotlin
package com.riento.bije.ui.conversation

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.Voice
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing

/** The composer while a voice message is recorded (#14): « Supprimer », a red dot, the time, « ⏸ » or « ▶︎ », « Envoyer ». */
@Composable
fun VoiceRecordingBar(state: VoiceTakeState, onDiscard: () -> Unit, onPause: () -> Unit, onListen: () -> Unit, onSend: () -> Unit) {
    val palette = Bije.palette
    val recording = state.phase == VoiceTakeState.Phase.RECORDING
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = Spacing.xs).testTag("voice.recording"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        IconButton(onDiscard, Modifier.testTag("voice.discard").semantics { contentDescription = "Supprimer" }) {
            Icon(Icons.Filled.Delete, null, tint = palette.failure)
        }
        Box(Modifier.size(10.dp).background(if (recording) Color(0xFFE0245E) else palette.secondaryText, CircleShape))
        Text(Voice.duration(state.elapsedMs), Modifier.padding(start = Spacing.s).testTag("voice.elapsed"), style = MaterialTheme.typography.bodyLarge)
        Spacer(Modifier.weight(1f))
        if (recording) {
            IconButton(onPause, Modifier.testTag("voice.pause").semantics { contentDescription = "Pause" }) {
                Icon(Icons.Filled.Pause, null, tint = palette.accent)
            }
        } else {
            IconButton(onListen, Modifier.testTag("voice.listen").semantics { contentDescription = if (state.isListening) "Pause" else "Écouter" }) {
                Icon(if (state.isListening) Icons.Filled.Pause else Icons.Filled.PlayArrow, null, tint = palette.accent)
            }
        }
        IconButton(onSend, Modifier.testTag("voice.send").semantics { contentDescription = "Envoyer" }) {
            Box(Modifier.size(34.dp).background(palette.primary, RoundedCornerShape(17.dp)), contentAlignment = Alignment.Center) {
                Icon(Icons.AutoMirrored.Filled.Send, null, Modifier.size(18.dp), tint = palette.onBrand)
            }
        }
    }
}

/** « Accès au micro refusé »: how to allow it, with a button to the app's settings. */
@Composable
fun MicrophoneDeniedDialog(onDismiss: () -> Unit) {
    val context = LocalContext.current
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Accès au micro refusé") },
        text = { Text("Pour enregistrer un vocal, autorise Bije à utiliser le micro dans Paramètres > Applications > Bije > Autorisations.") },
        confirmButton = {
            TextButton({
                onDismiss()
                context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)))
            }) { Text("Ouvrir les paramètres") }
        },
        dismissButton = { TextButton(onDismiss) { Text("Annuler") } },
    )
}
```

- [ ] **Step 5: La barre de saisie**

`Composer.kt` :

1. Paramètres, après `onRemovePhoto` :
   ```kotlin
       /** Voice messages (#14): the take under way (its bar replaces the field) and the microphone button. */
       voice: VoiceTakeState = VoiceTakeState(),
       onStartVoice: (() -> Unit)? = null,
       onDiscardVoice: () -> Unit = {},
       onPauseVoice: () -> Unit = {},
       onListenVoice: () -> Unit = {},
       onSendVoice: () -> Unit = {},
   ```
2. Dans le `Column { … }` du corps : si `voice.phase != VoiceTakeState.Phase.IDLE`, afficher `VoiceRecordingBar(voice, onDiscardVoice, onPauseVoice, onListenVoice, onSendVoice)` à la place de `pendingPhoto?.let { … }` et de la `Row` ; sinon le contenu actuel.
3. Dans la `Row`, remplacer le bloc `val canSend = … ; IconButton(onSend, …) { … }` par :
   ```kotlin
               val canSend = enabled && (pendingPhoto != null || draft.text.isNotBlank())
               if (onStartVoice != null && !isEditing && pendingPhoto == null && draft.text.isBlank()) {
                   IconButton(onStartVoice, Modifier.testTag("composer.mic").semantics { contentDescription = "Enregistrer un vocal" }, enabled = enabled) {
                       Box(Modifier.size(34.dp).background(if (enabled) palette.primary else palette.placeholder, RoundedCornerShape(17.dp)), contentAlignment = Alignment.Center) {
                           Icon(Icons.Filled.Mic, null, Modifier.size(18.dp), tint = palette.onBrand)
                       }
                   }
               } else {
                   IconButton(onSend, Modifier.testTag("composer.send").semantics { contentDescription = if (isEditing) "Enregistrer" else "Envoyer" }, enabled = canSend || (isEditing && enabled)) {
                       Box(Modifier.size(34.dp).background(if (canSend || isEditing) palette.primary else palette.placeholder, RoundedCornerShape(17.dp)), contentAlignment = Alignment.Center) {
                           Icon(if (isEditing) Icons.Filled.Check else Icons.AutoMirrored.Filled.Send, null, Modifier.size(18.dp), tint = palette.onBrand)
                       }
                   }
               }
   ```
   avec `import androidx.compose.material.icons.filled.Mic`.

- [ ] **Step 6: L'écran de conversation**

`ConversationScreen.kt` (imports : `android.Manifest`, `android.content.pm.PackageManager`, `androidx.core.content.ContextCompat`, `kotlinx.coroutines.delay`) :

1. Après le bloc des photos (`hasCamera`) :
   ```kotlin
       // Voice messages (#14): one take at a time, dropped when the conversation is left.
       val recorder = remember(conversationId) { VoiceRecorder(context) }
       val voice by recorder.state.collectAsState()
       var micDenied by remember { mutableStateOf(false) }
       DisposableEffect(recorder) { onDispose { recorder.discard() } }
       LaunchedEffect(voice.phase) {
           while (voice.phase == VoiceTakeState.Phase.RECORDING) {
               recorder.tick()
               delay(200)
           }
       }
       fun beginRecording() {
           runCatching { recorder.start() }.onFailure {
               Toast.makeText(context, "Impossible de lancer l'enregistrement.", Toast.LENGTH_LONG).show()
           }
       }
       val micPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
           if (granted) beginRecording() else micDenied = true
       }
       fun startVoice() {
           if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
               beginRecording()
           } else {
               micPermission.launch(Manifest.permission.RECORD_AUDIO)
           }
       }
       /** « Envoyer » of the recording bar. Under a second the take is dropped without a word. */
       fun sendVoice() {
           val (audio, durationMs) = recorder.finish() ?: return
           val reply = replyTo?.message?.id
           replyTo = null
           live.sendVoice(audio, durationMs, conversationId, reply)
           release(SummaryGate.Event.MESSAGE_SENT)
           model.barHeld = false
           scope.launch { listState.animateScrollToItem(0) }
       }
   ```
2. L'appel `Composer(…)` gagne :
   ```kotlin
                       voice = voice,
                       onStartVoice = if (editing == null) ({ startVoice() }) else null,
                       onDiscardVoice = recorder::discard,
                       onPauseVoice = recorder::pause,
                       onListenVoice = recorder::toggleListening,
                       onSendVoice = ::sendVoice,
   ```
3. À la fin de `ConversationScreen`, à côté des autres feuilles : `if (micDenied) MicrophoneDeniedDialog { micDenied = false }`.

(`release(...)` et `model.barHeld` sont ceux qu'utilise déjà `send()` pour une photo ; si `release` est déclaré après ce bloc, déplacer le bloc vocal juste après `send()`.)

- [ ] **Step 7: Vérifier par la CI et commit**

```bash
git add android
git commit -m "feat(android): record and send voice messages from the composer (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
git push
gh run list --branch feat/voice-clients --workflow android.yml --limit 1
gh run watch <id affiché> --exit-status
```

Expected: le run passe, dont `ComposerVoiceTest` et `:app:lintDebug` (la permission est déclarée, donc pas d'avertissement `MissingPermission`). L'essai sur un vrai téléphone se fait avec l'APK de la release (tâche 10).

---

### Task 9: Android : lecteur Media3 dans la bulle, transcription

**Files:**
- Modify: `android/gradle/libs.versions.toml` (`media3 = "1.11.1"`, `media3-exoplayer`)
- Modify: `android/app/build.gradle.kts` (`implementation(libs.media3.exoplayer)`)
- Create: `android/app/src/main/java/com/riento/bije/ui/conversation/VoicePlayer.kt`
- Create: `android/app/src/main/java/com/riento/bije/ui/conversation/VoiceMessage.kt`
- Modify: `android/app/src/main/java/com/riento/bije/ui/conversation/MessageBubble.kt` (`BubbleActions`, `Content`, description TalkBack)
- Modify: `android/app/src/main/java/com/riento/bije/ui/conversation/ConversationScreen.kt`
- Create: `android/app/src/test/java/com/riento/bije/ui/conversation/VoiceMessageTest.kt`

**Interfaces:**
- Consumes: `MessageRecord.voice`, `Voice.duration`, `Voice.transcript`, `Voice.spoken`, `VoiceTranscript` (tâche 7) ; `MediaAuth.url` (existant) ; `VoiceRecorder`, `beginRecording` (tâche 8).
- Produces: `data class VoicePlayback(currentId: String? = null, isPlaying: Boolean = false, positionMs: Long = 0, expired: Set<String> = emptySet())` ; `val LocalVoicePlayback = compositionLocalOf { VoicePlayback() }` ; `class VoicePlayer(context, serverUrl: String, token: () -> String?)` : `state: StateFlow<VoicePlayback>`, `errors: SharedFlow<String>`, `toggle(mediaId)`, `seek(mediaId, fraction, durationMs)`, `tick()`, `stop()`, `release()` ; `@Composable VoiceMessage(message, playback, textColor, metaColor, onToggle, onSeek)` ; `BubbleActions.onToggleVoice: (String) -> Unit`, `BubbleActions.onSeekVoice: (String, Double) -> Unit` ; tags `bubble.voice`, `bubble.voice.play`, `bubble.voice.expired`, `bubble.voice.transcript`, `bubble.voice.full`, `bubble.voice.more`.

- [ ] **Step 1: Test Compose (il échoue)**

`android/app/src/test/java/com/riento/bije/ui/conversation/VoiceMessageTest.kt` :

```kotlin
package com.riento.bije.ui.conversation

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.VoiceDto
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** A voice message in its bubble (#14): player, transcript, summary, expired audio. */
@RunWith(RobolectricTestRunner::class)
class VoiceMessageTest {
    @get:Rule val compose = createComposeRule()

    private fun message(voice: VoiceDto?, mediaId: String? = "a1") = MessageRecord(
        "v1", "g", 1, "tom", "voice", "", mediaId, null, null, Instant.EPOCH, null, null, DeliveryStatus.SENT, 0, voice,
    )

    private fun show(message: MessageRecord, playback: VoicePlayback = VoicePlayback(), onToggle: (String) -> Unit = {}) =
        compose.setContent { BijeTheme { VoiceMessage(message, playback, Color.Black, Color.Gray, onToggle) { _, _ -> } } }

    @Test
    fun pendingShowsTheLengthAndWaitsForTheTranscript() {
        var toggled: String? = null
        show(message(VoiceDto(42_000)), onToggle = { toggled = it })
        compose.onNodeWithText("0:42").assertIsDisplayed()
        compose.onNodeWithTag("bubble.voice.transcript").assertTextEquals("Transcription…")
        compose.onNodeWithTag("bubble.voice.play").performClick()
        assertEquals("a1", toggled)
    }

    @Test
    fun summaryThenTheWholeTranscript() {
        show(message(VoiceDto(95_000, "done", "Tout le texte", "En bref")))
        compose.onNodeWithTag("bubble.voice.transcript").assertTextEquals("✨ Résumé : En bref")
        compose.onNodeWithTag("bubble.voice.full").assertDoesNotExist()
        compose.onNodeWithText("Voir la transcription").performClick()
        compose.onNodeWithTag("bubble.voice.full").assertTextEquals("Tout le texte")
        compose.onNodeWithText("Masquer la transcription").assertIsDisplayed()
    }

    @Test
    fun expiredShowsTheWholeTranscript() {
        show(message(VoiceDto(95_000, "done", "Tout le texte", "En bref")), VoicePlayback(expired = setOf("a1")))
        compose.onNodeWithTag("bubble.voice.expired").assertTextEquals("Audio expiré")
        compose.onNodeWithTag("bubble.voice.play").assertDoesNotExist()
        compose.onNodeWithTag("bubble.voice.transcript").assertTextEquals("Tout le texte")
    }

    @Test
    fun failedAndSilent() {
        show(message(VoiceDto(3_000, "failed")))
        compose.onNodeWithTag("bubble.voice.transcript").assertTextEquals("Transcription indisponible")
    }

    @Test
    fun playingShowsThePosition() {
        show(message(VoiceDto(42_000, "done", "")), VoicePlayback(currentId = "a1", isPlaying = true, positionMs = 12_000))
        compose.onNodeWithText("0:12").assertIsDisplayed()
        compose.onNodeWithTag("bubble.voice.transcript").assertTextEquals("(aucune parole détectée)")
    }
}
```

- [ ] **Step 2: Dépendance Media3**

`libs.versions.toml` : `[versions]` gagne `media3 = "1.11.1"` (dernière stable au 2026-10-12 ; `minSdk` 23 et `compileSdk` 36 minimum, compatibles avec `minSdk = 26`, `compileSdk = 37`, AGP 9.4.1, Kotlin 2.4.20) ; `[libraries]` gagne :

```toml
media3-exoplayer = { module = "androidx.media3:media3-exoplayer", version.ref = "media3" }
```

`app/build.gradle.kts`, après `implementation(libs.okhttp)` : `implementation(libs.media3.exoplayer)`.

- [ ] **Step 3: Le lecteur**

`android/app/src/main/java/com/riento/bije/ui/conversation/VoicePlayer.kt` :

```kotlin
package com.riento.bije.ui.conversation

import android.content.Context
import androidx.annotation.OptIn
import androidx.compose.runtime.compositionLocalOf
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.riento.bije.kit.net.MediaAuth
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** What the bubbles read (#14): which voice message plays, where, and which audio files are gone. */
data class VoicePlayback(
    val currentId: String? = null,
    val isPlaying: Boolean = false,
    val positionMs: Long = 0,
    /** Media whose file the server no longer has (410), learnt while playing. */
    val expired: Set<String> = emptySet(),
)

val LocalVoicePlayback = compositionLocalOf { VoicePlayback() }

/**
 * Plays the voice messages of one conversation, one at a time (#14): Media3 ExoPlayer streams
 * `GET /media/{id}` with the Bearer header and partial requests (`Range`). Main thread only.
 */
@OptIn(UnstableApi::class)
class VoicePlayer(context: Context, private val serverUrl: String, private val token: () -> String?) {
    private val _state = MutableStateFlow(VoicePlayback())
    val state: StateFlow<VoicePlayback> = _state.asStateFlow()
    private val _errors = MutableSharedFlow<String>(extraBufferCapacity = 1)
    /** « Impossible de lire ce vocal. », shown once by the screen. */
    val errors: SharedFlow<String> = _errors

    private val http = DefaultHttpDataSource.Factory()
    private val exo = ExoPlayer.Builder(context).setMediaSourceFactory(DefaultMediaSourceFactory(http)).build().apply {
        addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                _state.update { it.copy(isPlaying = isPlaying) }
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_ENDED) stop()
            }

            override fun onPlayerError(error: PlaybackException) {
                val id = _state.value.currentId ?: return
                if (isGone(error)) _state.update { it.copy(expired = it.expired + id) } else _errors.tryEmit("Impossible de lire ce vocal.")
                stop()
            }
        })
    }

    /** ▶︎ / ⏸ of a bubble. */
    fun toggle(mediaId: String) {
        if (_state.value.currentId == mediaId) {
            if (exo.isPlaying) exo.pause() else exo.play()
        } else {
            play(mediaId, 0)
        }
    }

    /** A tap on the bar: moves the current message there, or starts another one from there. */
    fun seek(mediaId: String, fraction: Double, durationMs: Long) {
        val target = (durationMs * fraction.coerceIn(0.0, 1.0)).toLong()
        if (_state.value.currentId == mediaId) {
            exo.seekTo(target)
            _state.update { it.copy(positionMs = target) }
        } else {
            play(mediaId, target)
        }
    }

    /** The position, read about every 200 ms by the screen while something plays. */
    fun tick() {
        if (_state.value.currentId != null) _state.update { it.copy(positionMs = exo.currentPosition) }
    }

    fun stop() {
        exo.stop()
        exo.clearMediaItems()
        _state.update { it.copy(currentId = null, isPlaying = false, positionMs = 0) }
    }

    fun release() {
        stop()
        exo.release()
    }

    private fun play(mediaId: String, startMs: Long) {
        exo.stop()
        http.setDefaultRequestProperties(token()?.let { mapOf("Authorization" to "Bearer $it") } ?: emptyMap())
        exo.setMediaItem(MediaItem.fromUri(MediaAuth.url(serverUrl, mediaId, thumbnail = false)), startMs)
        exo.prepare()
        exo.play()
        _state.update { it.copy(currentId = mediaId, positionMs = startMs) }
    }

    private fun isGone(error: PlaybackException): Boolean =
        generateSequence<Throwable>(error) { it.cause }.any { it is HttpDataSource.InvalidResponseCodeException && it.responseCode == 410 }
}
```

- [ ] **Step 4: La vue du vocal**

`android/app/src/main/java/com/riento/bije/ui/conversation/VoiceMessage.kt` :

```kotlin
package com.riento.bije.ui.conversation

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.Voice
import com.riento.bije.kit.presentation.VoiceTranscript
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.ui.theme.Spacing

/**
 * A voice message inside its bubble (#14): ▶︎, a bar to tap, the length (the position while playing),
 * then the transcript, or the summary past a minute with « Voir la transcription ». Expired audio:
 * « Audio expiré » instead of the player, and the whole transcript.
 */
@Composable
fun VoiceMessage(
    message: MessageRecord, playback: VoicePlayback, textColor: Color, metaColor: Color,
    onToggle: (String) -> Unit, onSeek: (String, Double) -> Unit,
) {
    val mediaId = message.mediaId
    val voice = message.voice
    val expired = voice?.audioExpired == true || (mediaId != null && mediaId in playback.expired)
    val current = mediaId != null && playback.currentId == mediaId
    val playing = current && playback.isPlaying
    val durationMs = voice?.durationMs ?: 0L
    var showsFull by rememberSaveable(message.id) { mutableStateOf(false) }
    val small = MaterialTheme.typography.bodyMedium
    Column(Modifier.widthIn(min = 200.dp).testTag("bubble.voice"), verticalArrangement = Arrangement.spacedBy(Spacing.xs)) {
        if (expired) {
            Text("Audio expiré", Modifier.testTag("bubble.voice.expired"), color = metaColor, style = small)
        } else {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(
                    { mediaId?.let(onToggle) },
                    Modifier.size(40.dp).testTag("bubble.voice.play").semantics { contentDescription = if (playing) "Pause" else "Écouter le vocal" },
                    enabled = mediaId != null,
                ) {
                    Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, null, tint = textColor)
                }
                val progress = if (current && durationMs > 0) (playback.positionMs.toFloat() / durationMs).coerceIn(0f, 1f) else 0f
                Box(
                    Modifier.weight(1f).height(28.dp).pointerInput(mediaId) {
                        detectTapGestures { offset -> mediaId?.let { onSeek(it, (offset.x / size.width).toDouble()) } }
                    },
                    contentAlignment = Alignment.CenterStart,
                ) {
                    Box(Modifier.fillMaxWidth().height(4.dp).background(textColor.copy(alpha = 0.3f), CircleShape))
                    Box(Modifier.fillMaxWidth(progress).height(4.dp).background(textColor, CircleShape))
                }
                Text(
                    Voice.duration(if (current) playback.positionMs else durationMs),
                    Modifier.padding(start = Spacing.s), color = metaColor, style = MaterialTheme.typography.labelSmall,
                )
            }
        }
        when (val t = Voice.transcript(voice, expired)) {
            is VoiceTranscript.Summary -> {
                Text(t.line, Modifier.testTag("bubble.voice.transcript"), color = textColor, style = small)
                if (showsFull) Text(t.full, Modifier.testTag("bubble.voice.full"), color = textColor, style = small)
                Text(
                    if (showsFull) "Masquer la transcription" else "Voir la transcription",
                    Modifier.clickable { showsFull = !showsFull }.testTag("bubble.voice.more"),
                    color = metaColor, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.labelMedium,
                )
            }
            is VoiceTranscript.Text -> Text(t.line, Modifier.testTag("bubble.voice.transcript"), color = textColor, style = small)
            else -> Text(t.line, Modifier.testTag("bubble.voice.transcript"), color = metaColor, fontStyle = FontStyle.Italic, style = small)
        }
    }
}
```

- [ ] **Step 5: La bulle et l'écran**

`MessageBubble.kt` :

1. `BubbleActions` gagne :
   ```kotlin
       /** Voice messages (#14): ▶︎ / ⏸, and a tap on the bar (media id, fraction 0..1). */
       val onToggleVoice: (String) -> Unit = {},
       val onSeekVoice: (String, Double) -> Unit = { _, _ -> },
   ```
2. Dans `Content`, après le bloc `if (message.kind == "image") { … }` :
   ```kotlin
       if (message.kind == "voice") {
           VoiceMessage(message, LocalVoicePlayback.current, textColor, metaColor, actions.onToggleVoice, actions.onSeekVoice)
       }
   ```
3. La description TalkBack : l'appel `MessageText.accessibilityLabel(…, row.receipt)` gagne `voice = message.voice?.let { v -> if (message.mediaId in LocalVoicePlayback.current.expired) v.copy(audioExpired = true) else v }` (lire `LocalVoicePlayback.current` dans une `val` hors du bloc `semantics`, qui n'est pas composable).

`ConversationScreen.kt` (imports : `androidx.compose.runtime.CompositionLocalProvider`, `kotlinx.coroutines.isActive`) :

1. Près du `recorder` de la tâche 8 :
   ```kotlin
       val voicePlayer = remember(conversationId) { VoicePlayer(context, live.serverUrl) { live.tokens.token() } }
       val playback by voicePlayer.state.collectAsState()
       // Leaving the conversation stops the playback.
       DisposableEffect(voicePlayer) { onDispose { voicePlayer.release() } }
       LaunchedEffect(playback.isPlaying) {
           while (isActive && voicePlayer.state.value.isPlaying) {
               voicePlayer.tick()
               delay(200)
           }
       }
       LaunchedEffect(voicePlayer) {
           voicePlayer.errors.collect { Toast.makeText(context, it, Toast.LENGTH_LONG).show() }
       }
   ```
   et `beginRecording()` commence par `voicePlayer.stop()` (déplacer la déclaration de `voicePlayer` avant `beginRecording`).
2. Envelopper la `LazyColumn` dans `CompositionLocalProvider(LocalVoicePlayback provides playback) { … }`.
3. Dans `BubbleActions(…)` de la liste :
   ```kotlin
                                       onToggleVoice = voicePlayer::toggle,
                                       onSeekVoice = { id, fraction -> voicePlayer.seek(id, fraction, row.message.voice?.durationMs ?: 0) },
   ```

- [ ] **Step 6: Vérifier par la CI et commit**

```bash
git add android
git commit -m "feat(android): play voice messages with Media3 and show their transcript (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
git push
gh run list --branch feat/voice-clients --workflow android.yml --limit 1
gh run watch <id affiché> --exit-status
```

Expected: le run passe, dont `VoiceMessageTest` ; `assembleDebug` résout `androidx.media3:media3-exoplayer:1.11.1`.

---

### Task 10: Tableau des fonctionnalités, vérification complète, PR

**Files:**
- Modify: `docs/fonctionnalites.md` (section « Messages », date de mise à jour)

**Interfaces:**
- Consumes: tout ce qui précède.
- Produces: la PR `feat/voice-clients` → `develop`, prête à relire.

- [ ] **Step 1: Le tableau**

Dans `docs/fonctionnalites.md` : `Dernière mise à jour : 2026-10-12.` devient la date du jour ; dans la section « Messages », après la ligne « Enregistrer une photo (#93) », ajouter (espaces insécables U+00A0 avant `:` et `;`) :

```markdown
| Messages vocaux, transcription et résumé (#14) | ✅ | ✅ | ✅ | ✅ | ✅ | un toucher sur le micro (à la place d'« Envoyer » quand le champ est vide), 5 min au plus, moins d'une seconde n'est pas envoyé ; transcription sous le lecteur, résumé par l'IA au-delà d'une minute ; un seul vocal joué à la fois ; « Audio expiré » si le serveur a effacé le fichier ; aperçu et notification « 🎤 Message vocal (0:42) » ; web : enregistrement dans Chrome, Edge et Safari, Firefox les lit seulement |
```

Vérifier les espaces insécables :

Run: `grep -n 'Messages vocaux' docs/fonctionnalites.md | grep -c $' :'`
Expected: `1`.

- [ ] **Step 2: Tout vérifier**

Run: `cd ios/BijeKit && swift test`
Expected: PASS.

Run: `cd ios && xcodegen generate && xcodebuild build -project Bije.xcodeproj -scheme Bije -destination 'generic/platform=iOS Simulator' && xcodebuild build -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS'`
Expected: `** BUILD SUCCEEDED **` deux fois.

Run: `cd ios && xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/VoiceMessageTests -only-testing:BijeUITests/ComposerClearTests -only-testing:BijeUITests/MarkdownPreviewTests`
Expected: PASS.

Run: `cd web && npm test && npm run check && cd ../server && cargo build && cd ../web && npm run build && npm run e2e`
Expected: PASS (tous les parcours Playwright).

Run: `gh pr checks --watch`
Expected: `android` (et les autres jobs déclenchés) verts.

Parcours croisé à la main, serveur local avec le faux Whisper (`node web/e2e/fake-whisper.mjs 8398`, `WHISPER_URL=http://127.0.0.1:8398/inference`) : un vocal envoyé depuis le simulateur iPhone s'écoute dans Chrome ; un vocal envoyé depuis Chrome s'écoute sur l'iPhone et sur le Mac ; les deux reçoivent leur transcription sans rechargement. Android : installer l'APK de debug produit par la CI (`gh run download <id> -n android-test-reports` ne contient que les rapports : l'essai Android sur téléphone se fait sur l'APK de la release `android-*` après fusion dans `main`, à noter dans la PR).

- [ ] **Step 3: Commit, PR prête**

```bash
git add docs/fonctionnalites.md
git commit -m "docs: voice messages in the feature table (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
git push
gh pr edit --title "Messages vocaux : les quatre clients (#14)" --body "$(cat <<'BODY'
Plan 2 de #14 : `docs/superpowers/plans/archive/2026-10-12-voice-messages-2-clients.md` (spec `docs/superpowers/specs/2026-10-12-voice-messages-design.md`). Le serveur et la tour sont dans le plan 1, déjà fusionné.

- iPhone et Mac : micro dans la barre de saisie, réécoute, envoi par la file des photos ; lecteur dans la bulle, transcription, résumé, « Audio expiré ». Autorisation du micro (Info.plist, entitlement Mac `audio-input`). Base locale `v8-voice`.
- Web : `MediaRecorder` en `audio/mp4` (Chrome, Edge, Safari ; Firefox lit seulement), `<audio>` dans la bulle, parcours Playwright avec faux micro et faux Whisper.
- Android : `MediaRecorder` AAC, permission `RECORD_AUDIO`, Media3 ExoPlayer 1.11.1, base locale version 4.
- `docs/fonctionnalites.md` : nouvelle ligne.

Tests : `swift test`, tests UI `VoiceMessageTests` et `ComposerClearTests`, `npm test`, `npm run check`, `npm run e2e`, CI Android. Essai Android sur téléphone : après la release `android-*`.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd
BODY
)"
gh pr ready
```

Expected: la PR n'est plus en brouillon, tous les contrôles verts.

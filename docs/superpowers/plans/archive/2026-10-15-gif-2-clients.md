# GIF, plan 2 : iPhone, Mac, web, Android — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Sur l'iPhone, le Mac, le web et Android, une entrée « GIF » du menu « + » ouvre un sélecteur Klipy (recherche, tendances, envoi d'un toucher), ses propres GIF et WebP animés partent tels quels, et un message `image` animé joue en boucle dans la bulle (au plus 3 à la fois, première image si « Réduire les animations ») et dans la visionneuse.

**Architecture:** Chaque noyau (BijeKit, `web/src/lib`, `kit`) reçoit le même modèle (`image` dans le message, `gifId` dans la file d'envoi), les mêmes règles pures testées sans interface (reconnaissance d'un GIF ou WebP animé par ses octets, avec des cas partagés `contract/cases/animated_images.json` ; recherche différée de 400 ms et annulée ; choix des bulles qui jouent ; textes) et le même envoi : un GIF à soi suit la file des photos sans conversion JPEG, un GIF de Klipy part par `POST /media` `purpose=gif` avec son `gif_id`, mêmes reprises et même « échec ». L'affichage joue le fichier d'origine (`GET /media/{id}`) et montre la vignette JPEG (`/thumb`, première image) quand la bulle ne joue pas : aucun client n'a besoin d'arrêter une animation, seulement de choisir l'adresse. Moteurs : ImageIO (`CGImageSource`, une image décodée par changement de trame) sur iPhone et Mac, `<img>` sur le web, Coil (`coil-gif`) sur Android.

**Tech Stack:** Swift (SwiftUI, ImageIO, GRDB, Nuke, XCTest, XcodeGen), Svelte 5 + TypeScript (Vitest, Playwright), Kotlin (Compose, Coil 3 + `coil-gif`, SQLiteOpenHelper, kotlinx.serialization, coroutines-test, Robolectric).

**Spec:** `docs/superpowers/specs/2026-10-15-gif-design.md` (sections « Apps », « Tests », avec les commits d14263d, 3ea15a9 et 8f25190 : texte d'invite « Rechercher sur KLIPY », logo officiel « Powered by KLIPY » à côté du champ). **API consommée :** plan 1, `docs/superpowers/plans/archive/2026-10-15-gif-1-server.md`, et les exemples `contract/fixtures/gif_message.json`, `gif_search.json`, `upload_gif.json`.

## Global Constraints

- **Avant de commencer** : le plan 1 est fusionné dans `develop` (ou fait sur la même branche). Travailler dans un worktree à soi :
  ```bash
  cd ~/code/bijsender && git fetch -q origin
  git worktree add -b feat/gif-clients ../bije-gif-clients origin/develop
  cd ../bije-gif-clients
  ls contract/fixtures | grep gif
  ```
  On attend `gif_message.json`, `gif_search.json`, `upload_gif.json`. **S'ils manquent** (plan 1 pas encore fusionné), la tâche 1, étape 1, les crée avec le contenu exact ci-dessous ; le plan 1 les possède et écrit exactement ces octets (sinon garder les siens et adapter les valeurs attendues des tests de ce plan).
- **Exemples du contrat** (identiques au spec ; le plan 1 ajoute aussi `"image":null` aux autres messages des exemples, ce qui ne change rien aux tests de ce plan) :
  - `contract/fixtures/gif_message.json` :
    ```json
    {"id":"a0000000-0000-4000-8000-00000000000b","conversation_id":"c0000000-0000-4000-8000-00000000000a","seq":9,"author_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","kind":"image","body":"","media_id":"8c7b6a5f-4e3d-4c2b-9a1f-0e9d8c7b6a5f","reply_to_id":"a0000000-0000-4000-8000-000000000005","client_id":"0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d","created_at":"2026-09-30T15:08:00Z","edited_at":null,"deleted_at":null,"voice":null,"link_preview":null,"file":null,"image":{"mime":"image/webp","width":498,"height":280,"animated":true}}
    ```
  - `contract/fixtures/gif_search.json` :
    ```json
    {"items":[{"id":"chat-qui-danse-7Hx2","title":"Chat qui danse","width":220,"height":124},{"id":"bravo-applaudissements-k3Lm","title":"Bravo","width":200,"height":200}],"has_next":true}
    ```
  - `contract/fixtures/upload_gif.json` :
    ```json
    {"id":"8c7b6a5f-4e3d-4c2b-9a1f-0e9d8c7b6a5f","width":498,"height":280,"size":184320,"mime":"image/webp","duration_ms":null,"file_name":null}
    ```
- API (spec, plan 1) : `MessageDto.image = {mime, width, height, animated}` pour un message `image`, `null` sinon et une fois supprimé, absent d'un serveur ancien (→ photo fixe). `POST /media` `purpose=message` garde un GIF ou WebP animé tel quel (201, `mime` `image/gif` ou `image/webp`). `POST /media` `purpose=gif` + partie texte `gif_id`, sans partie `file`. `GET /gifs/trending?page=N`, `GET /gifs/search?q=…&page=N` → `{"items":[{"id","title","width","height"}],"has_next"}`. `GET /gifs/preview/{id}` (jeton comme `/media` ; cookie sur le web). Erreurs : 503 `gifs_unavailable`, 429 `rate_limited`, 404 `not_found` (aperçu ou `gif_id` inconnu), 400 `media_invalid` (fichier animé hors limites), 413 `media_too_large`.
- **Tests de bout en bout contre un faux Klipy** : le serveur lit `KLIPY_API_KEY`, `KLIPY_API_URL` (défaut `https://api.klipy.com/api/v1` ; les appels vont à `${KLIPY_API_URL}/{clé}/gifs/…`), `KLIPY_FILE_HOST` (seul hôte des fichiers, défaut `static.klipy.com`) et `KLIPY_ALLOW_PRIVATE` (`true` : fichiers en `http` et sur `127.0.0.1`), comme le définit le plan 1. Le faux Klipy (tâche 10, `web/e2e/fake-klipy.mjs`, port 8397) sert aussi au test UI iPhone manuel (tâche 7).
- **Textes exacts** (français) :
  - menu « + » : « GIF » sur les quatre clients (sans points de suspension sur le web : le panneau s'ouvre dans la page, pas une fenêtre du système) ;
  - champ du sélecteur, texte d'invite : « Rechercher sur KLIPY » (KLIPY en majuscules, obligatoire) ;
  - logo officiel à côté du champ, visible tant que la feuille est ouverte : `docs/brand/klipy/powered-by-klipy-black.svg` en thème clair, `powered-by-klipy-white.svg` en thème sombre, libellé d'accessibilité « Propulsé par KLIPY » ; aucun filigrane sur le GIF envoyé ;
  - erreurs dans la feuille : « Recherche de GIF indisponible pour le moment » (503, 429, réseau, toute autre erreur), « Aucun GIF trouvé » (première page vide) ;
  - badge de la bulle, aperçu de la liste, citation, barre « Réponse à… », notification locale : « GIF » (la légende est ignorée, comme dans la push) ;
  - libellé d'accessibilité de la bulle : « GIF, toucher pour agrandir » (« Photo, toucher pour agrandir » pour une photo, inchangé) ;
  - avant l'envoi d'un GIF à soi : « Ce GIF est trop lourd (15 Mo au plus) » ; **tranché ici** : « Ce GIF est trop grand (1 024 px de côté au plus) » (espace fine insécable U+202F dans « 1 024 »), pour ne pas laisser partir un fichier que le serveur refuserait ;
  - cellule de la grille : libellé d'accessibilité = `title` du GIF, « GIF » s'il est vide.
- **Limites côté app** (tranché ici) : 15 000 000 octets au plus (« 15 Mo », même convention que les fichiers : `25 Mo` = 25 000 000) et 1 024 px de côté au plus, lus dans l'en-tête ; le reste (500 images, 400 millions de pixels, fichier illisible) est vérifié par le serveur, et la bulle passe en « échec » comme une photo refusée. Le plan 1 doit accepter au moins 15 000 000 octets.
- **Animé** = au moins 2 images complètes, lues dans les octets (GIF : descripteurs d'image dont les sous-blocs se terminent ; WebP : morceau `VP8X` et au moins 2 morceaux `ANMF` complets). Même algorithme dans les trois noyaux, cas partagés `contract/cases/animated_images.json` (tâche 2). Un GIF ou WebP fixe garde le chemin JPEG actuel.
- **Lecture** : une bulle animée joue `GET /media/{id}` ; sinon elle montre `GET /media/{id}/thumb` (vignette JPEG = première image, faite par le serveur). Au plus 3 bulles animées jouent : parmi celles à l'écran, les plus récentes (un envoi en attente compte comme le plus récent). « Réduire les animations » (iOS/macOS `accessibilityReduceMotion`, web `prefers-reduced-motion: reduce`, Android `ValueAnimator.areAnimatorsEnabled() == false`) : aucune bulle ne joue, la grille du sélecteur montre la première image aussi (tranché ici) ; la visionneuse joue toujours.
- **Taille de la bulle** : `image.width` × `image.height` ramenés dans 240 × 320 pt (dp, px CSS), jamais agrandis au-delà de la taille d'origine sauf jusqu'à 120 de large ; sans `image` (photo, serveur ancien) : comportement actuel.
- **Envoi depuis le sélecteur** : toucher un GIF l'envoie et ferme la feuille ; la réponse en cours s'applique et disparaît ; le texte du champ reste ; pas en modification d'un message (le « + » y est déjà caché). Pas de légende. La bulle en attente montre l'aperçu (`/gifs/preview/{id}`, déjà en cache) avec le badge « GIF ».
- **Enregistrer** : le fichier d'origine, nommé `Bije-AAAA-MM-JJ-HHMMSS.gif` ou `.webp` selon `image.mime` (`.jpg` sinon).
- Menu « Fichier » / « Choisir un fichier » / « Joindre un fichier… » : inchangé (un GIF choisi là part en fichier, tranché ici). Mac « Coller l'image » d'une image sans fichier (NSImage du presse-papiers) : JPEG comme aujourd'hui ; un fichier GIF collé ou glissé part animé.
- Base locale : iPhone/Mac migration GRDB `v16-gif` après `v15-ai-memory` (colonnes `messages.image`, `outbox.gifId`) ; Android `Db.VERSION = 12` (mêmes colonnes). Les deux remettent le curseur à zéro (les GIF déjà reçus gagnent leur `image` au prochain snapshot). Tâches 1 et 11, étape 1 : vérifier les derniers numéros sur `origin/develop`, renuméroter si besoin.
- Vérifications :
  - BijeKit : `cd ios/BijeKit && swift test`
  - app : `cd ios && xcodegen generate && xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGNING_ALLOWED=NO build -quiet` puis la même avec `-scheme BijeMac -destination 'platform=macOS'` ; tests UI iPhone : `xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/<Classe>` ; **tests UI Mac : ne pas les lancer sans l'accord de Justin** (ils prennent la souris et le clavier) ;
  - web : `cd web && npm test && npm run check`, puis `cd server && cargo build && cd ../web && npm run build && npm run e2e` (Postgres local lancé) ;
  - Android : **pas de Java sur ce Mac** ; la CI GitHub (`.github/workflows/android.yml` : `:kit:testDebugUnitTest :app:testDebugUnitTest :app:assembleDebug :app:lintDebug`) tourne sur les PR vers `develop`. La tâche 11 ouvre une PR brouillon ; chaque tâche Android pousse puis attend `gh run watch <id> --exit-status`. Ne **jamais** lancer `gh workflow run android.yml` (un `workflow_dispatch` publie une pré-version signée).
- Chaque PR qui ajoute une fonctionnalité met à jour `docs/fonctionnalites.md` (tâche 14), avec l'espace insécable U+00A0 avant `:` `;` `?` `!`.
- Code, identifiants, commentaires, commits en anglais ; textes affichés en français. Chaque commit :
  ```bash
  git commit -m "<message>" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
  ```

## Review Focus

- **Un GIF de la photothèque ou du clavier qui n'est pas animé, ou qui l'est à moitié** (GIF fixe, WebP fixe, fichier tronqué après la première image) : il suit le chemin JPEG, jamais l'envoi tel quel que le serveur refuserait (cas partagés `animated_images.json`, tâches 2, 8, 12).
- **Taper vite puis effacer dans le sélecteur** (« c », « ch », « chat », puis champ vide) : une seule requête par pause de 400 ms, la réponse d'une recherche dépassée n'écrase jamais la plus récente, un champ vidé revient aux tendances (tests `GifSearchModelTests` tâche 4, `gifSearch.test.ts` tâche 8, `GifSearchTest` tâche 12).
- **GIF de Klipy envoyé hors ligne ou après une heure** (le cache de recherche du serveur a expiré) : la bulle reste en attente avec l'aperçu, l'envoi part une seule fois au retour du réseau par `gif_id` (le serveur relit l'`id` chez Klipy), un 404 met la bulle en « échec » avec « Réessayer » (tests d'outbox tâches 3, 8, 12).
- **Une longue conversation pleine de GIF** : jamais plus de 3 bulles chargent le fichier animé ; en remontant, les plus récentes à l'écran prennent les places (tests `AnimatedSlotsTests` tâche 5, `animated.test.ts` tâche 8, `AnimatedSlotsTest` tâche 12).
- **App plus ancienne ou serveur plus ancien** : sans `image`, le message reste une photo fixe ; un GIF reçu avant la mise à jour de l'app gagne son `image` au snapshot qui suit la migration (tests de décodage et de migration tâches 1 et 11).

---

### Task 1: BijeKit : modèle, base locale, aperçu « GIF », exemples du contrat

**Files:**
- Create (seulement s'ils manquent) : `contract/fixtures/gif_message.json`, `contract/fixtures/gif_search.json`, `contract/fixtures/upload_gif.json` (contenu exact dans « Global Constraints »)
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift:213-266` (`ImageDTO`, `MessageDTO.image`, `GifItem`, `GifPage`)
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/GifText.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Records.swift:106-218` (`MessageRecord.image`, `OutboxRecord.gifId`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Schema.swift:300-307` (migration `v16-gif`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Queries.swift:256-266, 287-288, 333-335` (`previewText(…, animated:)` et ses deux appels)
- Modify: `ios/BijeKit/Sources/BijeKit/Presentation/MessageText.swift:13-22`, `LocalAlert.swift:58-61`, `SavedPhoto.swift`
- Modify: `ios/Bije/Screens/ConversationView.swift:1074-1086` (barre « Réponse à… »), `ios/Bije/Design/MessageBubble.swift:177` (libellé VoiceOver)
- Create: `ios/BijeKit/Tests/BijeKitTests/GifModelTests.swift`
- Modify: `ios/BijeKit/Tests/BijeKitTests/ContractFixturesTests.swift`, `SchemaMigrationTests.swift`, `SavedPhotoTests.swift`, `LocalAlertTests.swift`

**Interfaces:**
- Consumes: les trois exemples du contrat.
- Produces: `ImageDTO { mime: String, width: Int, height: Int, animated: Bool }` (`init(mime:width:height:animated:)`, décodage tolérant) ; `MessageDTO.image: ImageDTO?` (init : paramètre `image: ImageDTO? = nil` en dernier) ; `GifItem: Codable, Equatable, Identifiable, Hashable, Sendable { id, title: String, width, height: Int }` ; `GifPage: Codable, Equatable, Sendable { items: [GifItem], hasNext: Bool }` ; `MessageRecord.image: ImageDTO?` (init en attente : paramètre `image: ImageDTO? = nil` après `file`) ; `OutboxRecord.gifId: String?` (défaut `nil`) ; `Queries.previewText(kind:body:deleted:voiceDurationMs:fileName:animated:)` (`animated: Bool = false`) ; `MessageText.accessibilityLabel(…, animated: Bool = false, calendar:)` ; `GifText` (constantes ci-dessous) ; `SavedPhoto.fileName(for:timeZone:mime:)` (`mime: String? = nil`).

- [ ] **Step 1: Exemples du contrat et numéro de migration**

Run:
```bash
ls contract/fixtures | grep gif
git show origin/develop:ios/BijeKit/Sources/BijeKit/Store/Schema.swift | grep registerMigration | tail -1
```
Expected: les trois fichiers `gif_message.json`, `gif_search.json`, `upload_gif.json` ; dernière migration `v15-ai-memory`. Fichiers absents : les créer avec le contenu exact de « Global Constraints » (une ligne, retour à la ligne final). Migration différente : prendre le numéro suivant et remplacer `v16-gif` et `upTo: "v15-ai-memory"` dans cette tâche.

- [ ] **Step 2: Écrire les tests qui échouent**

`ios/BijeKit/Tests/BijeKitTests/GifModelTests.swift` :

```swift
import GRDB
import XCTest
@testable import BijeKit

/// GIF messages (#13, docs/superpowers/specs/2026-10-15-gif-design.md): the model, its storage, its texts.
final class GifModelTests: XCTestCase {
    private let gif = ImageDTO(mime: "image/webp", width: 498, height: 280, animated: true)

    func testImageDecodesOrIsAbsent() throws {
        let old = #"{"id":"m","conversation_id":"g","seq":1,"author_id":"tom","kind":"image","body":"","created_at":"2026-09-30T15:00:00Z"}"#
        XCTAssertNil(try BijeJSON.decoder().decode(MessageDTO.self, from: Data(old.utf8)).image, "an older server")
        let partial = #"{"id":"m","conversation_id":"g","seq":1,"author_id":"tom","kind":"image","body":"","created_at":"2026-09-30T15:00:00Z","image":{"mime":"image/jpeg","width":2048,"height":1536}}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(MessageDTO.self, from: Data(partial.utf8)).image,
                       ImageDTO(mime: "image/jpeg", width: 2048, height: 1536, animated: false))
    }

    func testTheImageIsStored() throws {
        let store = try Store.inMemory()
        var message = Make.message("m1", in: "g", seq: 1)
        message.kind = "image"
        message.body = ""
        message.mediaId = "media1"
        message.image = gif
        var snapshot = Make.snapshot()
        snapshot.messages = [message]
        try store.applySnapshot(snapshot, cursor: 1)
        let stored = try store.reader.read { db in try MessageRecord.fetchOne(db, key: "m1") }
        XCTAssertEqual(stored?.image, gif)
    }

    func testPreviewsSayGifAndIgnoreTheCaption() {
        XCTAssertEqual(Queries.previewText(kind: "image", body: "Trop drôle", deleted: false, animated: true), "GIF")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "", deleted: false, animated: true), "GIF")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "", deleted: false), "📷 Photo")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "La plage", deleted: false), "📷 La plage")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "", deleted: true, animated: true), "Message supprimé")
        XCTAssertEqual(MessageText.accessibilityLabel(authorName: "Tom", isMine: false, date: Make.t0, kind: "image",
                                                      body: "", deleted: false, status: .sent, animated: true,
                                                      calendar: Calendar(identifier: .gregorian)).hasSuffix(" : GIF"), true)
    }

    func testTextsOfThePicker() {
        XCTAssertEqual(GifText.searchPlaceholder, "Rechercher sur KLIPY")
        XCTAssertEqual(GifText.attribution, "Propulsé par KLIPY")
        XCTAssertEqual(GifText.unavailable, "Recherche de GIF indisponible pour le moment")
        XCTAssertEqual(GifText.noResults, "Aucun GIF trouvé")
        XCTAssertEqual(GifText.tooLarge, "Ce GIF est trop lourd (15 Mo au plus)")
        XCTAssertEqual(GifText.tooWide, "Ce GIF est trop grand (1\u{202F}024 px de côté au plus)")
        XCTAssertEqual(GifText.bubbleLabel, "GIF, toucher pour agrandir")
        XCTAssertEqual(GifText.cellLabel(GifItem(id: "a", title: " ", width: 1, height: 1)), "GIF")
        XCTAssertEqual(GifText.cellLabel(GifItem(id: "a", title: "Chat qui danse", width: 1, height: 1)), "Chat qui danse")
    }
}
```

(Si `Snapshot.messages` est en `let`, construire le `Snapshot` à la main comme dans `Support/Factories.swift`.)

Dans `ContractFixturesTests.swift`, après `testFileAnswersDecodeWithTheCurrentTypes` :

```swift
    /// The GIF examples (#13): an animated message, the search page, the upload of a GIF.
    func testGifAnswersDecodeWithTheCurrentTypes() throws {
        let message = try Fixture.decode(MessageDTO.self, "gif_message")
        XCTAssertEqual(message.kind, "image")
        XCTAssertEqual(message.body, "")
        XCTAssertEqual(message.authorId, tom)
        XCTAssertEqual(message.replyToId, "a0000000-0000-4000-8000-000000000005")
        XCTAssertEqual(message.image, ImageDTO(mime: "image/webp", width: 498, height: 280, animated: true))
        let upload = try Fixture.decode(UploadResponse.self, "upload_gif")
        XCTAssertEqual(upload.id, message.mediaId)
        XCTAssertEqual(upload.mime, "image/webp")
        XCTAssertEqual(upload.width, 498)
        XCTAssertNil(upload.fileName)
        let page = try Fixture.decode(GifPage.self, "gif_search")
        XCTAssertTrue(page.hasNext)
        XCTAssertEqual(page.items, [GifItem(id: "chat-qui-danse-7Hx2", title: "Chat qui danse", width: 220, height: 124),
                                    GifItem(id: "bravo-applaudissements-k3Lm", title: "Bravo", width: 200, height: 200)])
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "message").image)
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "file_message").image)
    }
```

Dans `SchemaMigrationTests.swift`, à la fin de la classe :

```swift
    /// GIFs received by an older app have no `image`: the updated app resyncs from scratch.
    func testGifMigrationAddsTheColumnsAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v15-ai-memory")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "messages").map(\.name).contains("image"))
            XCTAssertTrue(try db.columns(in: "outbox").map(\.name).contains("gifId"))
        }
    }
```

Dans `SavedPhotoTests.swift` :

```swift
    func testAGifKeepsItsExtension() {
        let date = ISO8601DateFormatter().date(from: "2026-10-12T14:30:05Z")!
        XCTAssertEqual(SavedPhoto.fileName(for: date, timeZone: paris, mime: "image/gif"), "Bije-2026-10-12-163005.gif")
        XCTAssertEqual(SavedPhoto.fileName(for: date, timeZone: paris, mime: "image/webp"), "Bije-2026-10-12-163005.webp")
        XCTAssertEqual(SavedPhoto.fileName(for: date, timeZone: paris, mime: "image/jpeg"), "Bije-2026-10-12-163005.jpg")
        XCTAssertEqual(SavedPhoto.fileName(for: date, timeZone: paris, mime: nil), "Bije-2026-10-12-163005.jpg")
    }
```

Dans `LocalAlertTests.swift`, à la fin de `testTextLikeThePush` :

```swift
        var animated = message(body: "Légende ignorée", kind: "image")
        animated.image = ImageDTO(mime: "image/gif", width: 10, height: 10, animated: true)
        XCTAssertEqual(content(animated, direct)?.body, "GIF")
```

Run: `cd ios/BijeKit && swift test --filter "GifModelTests|ContractFixturesTests|SchemaMigrationTests|SavedPhotoTests|LocalAlertTests"`
Expected: FAIL (compilation : `ImageDTO`, `GifItem`, `GifText` inconnus).

- [ ] **Step 3: Modèle**

`DTOs.swift`, après `FileDTO` (ligne 225) :

```swift
/// The picture of an `image` message (#13): its stored type, size in pixels, and whether it moves (a GIF or a
/// WebP kept as is). nil on other kinds, once deleted, and from older servers (a still photo then).
public struct ImageDTO: Codable, Equatable, Hashable, Sendable {
    public var mime: String
    public var width: Int
    public var height: Int
    public var animated: Bool

    public init(mime: String, width: Int, height: Int, animated: Bool) {
        self.mime = mime
        self.width = width
        self.height = height
        self.animated = animated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mime = try c.decodeIfPresent(String.self, forKey: .mime) ?? "image/jpeg"
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        animated = try c.decodeIfPresent(Bool.self, forKey: .animated) ?? false
    }
}

/// One result of `GET /gifs/trending` or `/gifs/search` (#13): Klipy's id, its title, the preview's size.
public struct GifItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var width: Int
    public var height: Int

    public init(id: String, title: String, width: Int, height: Int) {
        self.id = id
        self.title = title
        self.width = width
        self.height = height
    }
}

/// A page of GIF results; `hasNext` asks for `page + 1`.
public struct GifPage: Codable, Equatable, Sendable {
    public var items: [GifItem]
    public var hasNext: Bool

    public init(items: [GifItem], hasNext: Bool) {
        self.items = items
        self.hasNext = hasNext
    }
}
```

`MessageDTO` : après `public var file: FileDTO?`, ajouter

```swift
    /// Image messages (#13): type, size and `animated`; nil from older servers.
    public var image: ImageDTO?
```

et dans l'init, paramètre `image: ImageDTO? = nil` après `file: FileDTO? = nil`, avec `self.image = image` à la fin.

`ios/BijeKit/Sources/BijeKit/Presentation/GifText.swift` :

```swift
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
```

- [ ] **Step 4: Base locale**

`Records.swift`, `MessageRecord` : après `public var file: FileDTO?`

```swift
    /// Image messages (#13), stored as JSON; `animated` decides the bubble and the previews.
    public var image: ImageDTO?
```

`init(_ dto:localOrder:)` : `image = dto.image` après `file = dto.file`. `init(pendingClientId:…)` : paramètre `image: ImageDTO? = nil` après `file: FileDTO? = nil`, et `self.image = image` après `self.file = file`.

`OutboxRecord` : après `public var file: FileDTO?`

```swift
    /// A GIF chosen in the picker (#13): uploaded by its Klipy id (`purpose=gif`), never from bytes.
    public var gifId: String? = nil
```

`Schema.swift`, après `v15-ai-memory` :

```swift
        migrator.registerMigration("v16-gif") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "image", .text)               // ImageDTO as JSON, NULL for other kinds (#13)
            }
            try db.alter(table: "outbox") { t in
                t.add(column: "gifId", .text)               // a GIF chosen in the picker, uploaded by its id
            }
            // Same reason as v5: GIFs received by an older app have no `image`, they would stay still.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
```

- [ ] **Step 5: Textes**

`Queries.swift:256-266` devient :

```swift
    /// Text of a message as a one-line preview. An animated image is « GIF », caption ignored (like the push).
    public static func previewText(kind: String, body: String, deleted: Bool, voiceDurationMs: Int? = nil,
                                   fileName: String? = nil, animated: Bool = false) -> String {
        if deleted { return "Message supprimé" }
        if kind == "system" { return body }
        if kind == "voice" { return Voice.preview(durationMs: voiceDurationMs) }
        if kind == "file" { return FileAttachment.preview(name: fileName) }
        if kind == "image" && animated { return GifText.preview }
        let plain = MarkdownDocument.cached(body).plainText
        if kind == "image" { return plain.isEmpty ? "📷 Photo" : "📷 \(plain)" }
        return plain
    }
```

Ses appels gagnent l'argument : liste (`Queries.swift:287-288`) `animated: last.image?.animated == true` ; citation (`Queries.swift:333-335`) `animated: target.image?.animated == true` ; barre « Réponse à… » (`ConversationView.swift:1078-1081`) `animated: context.message.image?.animated == true`.

`MessageText.swift:13-22` : paramètre `animated: Bool = false` juste avant `calendar: Calendar = .current`, et la branche par défaut devient
`default: content = Queries.previewText(kind: kind, body: body, deleted: deleted, animated: animated)`. Dans `MessageBubble.swift:177`, l'appel de `MessageText.accessibilityLabel(` passe `animated: message.image?.animated == true` (avant `calendar` s'il est passé, sinon en dernier).

`LocalAlert.swift:59-61` :

```swift
        if message.kind == "image" {
            body = message.image?.animated == true ? GifText.preview : "📷 Photo"
        } else if message.kind == "voice" {
```

`SavedPhoto.swift`, `fileName` :

```swift
    /// `Bije-2026-10-12-163005.jpg`, `.gif` or `.webp` after the stored type (#13): the file is saved as served.
    public static func fileName(for date: Date, timeZone: TimeZone = .current, mime: String? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let ext = switch mime ?? "" {
        case "image/gif": "gif"
        case "image/webp": "webp"
        default: "jpg"
        }
        return "Bije-\(formatter.string(from: date)).\(ext)"
    }
```

(Garder les lignes actuelles de création du `DateFormatter` si elles diffèrent ; seule l'extension change.)

- [ ] **Step 6: Lancer les tests**

Run: `cd ios/BijeKit && swift test`
Expected: PASS (tous).

- [ ] **Step 7: Commit**

```bash
git add contract/fixtures/gif_message.json contract/fixtures/gif_search.json contract/fixtures/upload_gif.json \
  ios/BijeKit ios/Bije/Screens/ConversationView.swift ios/Bije/Design/MessageBubble.swift
git commit -m "feat(ios): image metadata on messages, GIF previews (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

(Les fichiers du contrat ne sont ajoutés que s'ils ont été créés à l'étape 1 ; `git add` d'un fichier inchangé ne fait rien.)

---

### Task 2: BijeKit : reconnaître un GIF animé et l'envoyer tel quel

**Files:**
- Create: `contract/cases/animated_images.json`
- Create: `ios/BijeKit/Sources/BijeKit/Media/AnimatedImageSniffer.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Store+Outbox.swift:14-21` (`enqueueImage(…, image:)`)
- Modify: `ios/BijeKit/Sources/BijeKit/Session/LiveSession+Actions.swift:26-33` (`sendPhoto` choisit la voie)
- Modify: `ios/BijeKit/Sources/BijeKit/Session/Validation.swift:47-75` (`AnimatedImageError` → texte)
- Create: `ios/BijeKit/Tests/BijeKitTests/AnimatedImageSnifferTests.swift`
- Modify: `ios/BijeKit/Tests/BijeKitTests/OutboxTests.swift`

**Interfaces:**
- Consumes: `ImageDTO`, `GifText`, `MessageRecord.init(pendingClientId:…, image:)` (tâche 1).
- Produces: `AnimatedImageInfo: Equatable, Sendable { mime: String, width: Int, height: Int }` ; `AnimatedImageSniffer.sniff(_ data: Data) -> AnimatedImageInfo?` ; `AnimatedImageSniffer.maxBytes = 15_000_000`, `maxSide = 1024` ; `AnimatedImageSniffer.check(_ data: Data, _ info: AnimatedImageInfo) throws` ; `AnimatedImageError: Error, Equatable { case tooLarge, tooWide }` ; `Store.enqueueImage(conversationId:jpeg:caption:replyToId:authorId:image:now:)` (`image: ImageDTO? = nil`, avant `now`) ; `LiveSession.sendPhoto(_:caption:in:replyTo:)` inchangé en signature, qui envoie un animé tel quel.

- [ ] **Step 1: Les cas partagés**

`contract/cases/animated_images.json` (octets réels : GIF et WebP de 4 × 4 px à 2 images, leurs versions fixes, et deux fichiers tronqués au milieu de la seconde image) :

```json
{
  "cases": [
    { "name": "GIF animé, 2 images", "base64": "R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7", "animated": { "mime": "image/gif", "width": 4, "height": 4 } },
    { "name": "WebP animé, 2 images", "base64": "UklGRsQAAABXRUJQVlA4WAoAAAACAAAAAwAAAwAAQU5JTQYAAAAAAAAAAABBTk1GSgAAAAAAAAAAAAMAAAMAAGQAAAJWUDggMgAAADABAJ0BKgQABAABQCYloAADcAD+8ut///mwP/bz/wR6Af//0uD//pcH//S4P/SkAAAAQU5NRkYAAAAAAAAAAAADAAADAABkAAAAVlA4IC4AAAA0AQCdASoEAAQAAAAmJaAAA3AA/vtV4///S4P/+lwf/9Lg/9Lg//rV5Vesq6AA", "animated": { "mime": "image/webp", "width": 4, "height": 4 } },
    { "name": "GIF fixe", "base64": "R0lGODdhBAAEAIEAAP8AAAAAAAAAAAAAACwAAAAABAAEAAAICQABCBxIsCCAgAA7", "animated": null },
    { "name": "WebP fixe", "base64": "UklGRjwAAABXRUJQVlA4IDAAAADQAQCdASoEAAQAAUAmJaACdLoB+AADsAD+8ut//NgVzXPv9//S4P0uD9Lg/9KQAAA=", "animated": null },
    { "name": "PNG", "base64": "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg==", "animated": null },
    { "name": "GIF coupé dans la seconde image", "base64": "R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAA==", "animated": null },
    { "name": "WebP coupé dans la seconde image", "base64": "UklGRsQAAABXRUJQVlA4WAoAAAACAAAAAwAAAwAAQU5JTQYAAAAAAAAAAABBTk1GSgAAAAAAAAAAAAMAAAMAAGQAAAJWUDggMgAAADABAJ0BKgQABAABQCYloAADcAD+8ut///mwP/bz/wR6Af//0uD//pcH//S4P/SkAAAAQU5NRkYAAAAAAAAAAAADAAADAAA=", "animated": null },
    { "name": "vide", "base64": "", "animated": null },
    { "name": "en-tête GIF seul", "base64": "R0lGODlh", "animated": null }
  ]
}
```

Algorithme (le même dans les trois noyaux ; c'est lui que les cas fixent) :
- **GIF** : commence par `GIF87a` ou `GIF89a`, au moins 13 octets ; largeur et hauteur en petit-boutiste aux octets 6-7 et 8-9 ; table de couleurs globale si `octet[10] & 0x80` (taille `3 << ((octet[10] & 7) + 1)`). Ensuite, bloc par bloc : `0x3B` fin ; `0x21` extension (sauter l'étiquette puis les sous-blocs) ; `0x2C` image (10 octets d'en-tête, table locale si `octet[9] & 0x80`, 1 octet de taille de code, sous-blocs) comptée seulement si ses sous-blocs se terminent par un bloc de longueur 0 dans le fichier ; tout autre octet arrête. Animé dès 2 images comptées.
- **WebP** : `RIFF` aux octets 0-3, `WEBP` aux octets 8-11 ; morceaux à partir de l'octet 12 (`fourcc` 4 octets, taille 4 octets petit-boutiste, données complétées à une taille paire) ; un morceau dont les données dépassent la fin arrête la lecture. `VP8X` (10 octets au moins) donne la taille du canevas : `1 + u24(données[4..7])` × `1 + u24(données[7..10])`. Animé si `VP8X` lu et au moins 2 morceaux `ANMF` complets.

- [ ] **Step 2: Écrire les tests qui échouent**

`ios/BijeKit/Tests/BijeKitTests/AnimatedImageSnifferTests.swift` :

```swift
import XCTest
@testable import BijeKit

/// Own GIFs and WebPs (#13): animated ones are sent as is, still ones become a JPEG.
final class AnimatedImageSnifferTests: XCTestCase {
    private struct Cases: Decodable {
        struct Case: Decodable {
            struct Info: Decodable { let mime: String; let width: Int; let height: Int }
            let name: String
            let base64: String
            let animated: Info?
        }
        let cases: [Case]
    }

    /// Shared cases (`contract/cases/animated_images.json`, read by every client).
    func testSharedCases() throws {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/animated_images.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url)).cases
        XCTAssertEqual(cases.count, 9)
        for item in cases {
            let data = try XCTUnwrap(Data(base64Encoded: item.base64), item.name)
            let expected = item.animated.map { AnimatedImageInfo(mime: $0.mime, width: $0.width, height: $0.height) }
            XCTAssertEqual(AnimatedImageSniffer.sniff(data), expected, item.name)
        }
    }

    func testLimitsAreCheckedBeforeSending() throws {
        let info = AnimatedImageInfo(mime: "image/gif", width: 1024, height: 300)
        XCTAssertNoThrow(try AnimatedImageSniffer.check(Data(count: 15_000_000), info))
        XCTAssertThrowsError(try AnimatedImageSniffer.check(Data(count: 15_000_001), info)) {
            XCTAssertEqual($0 as? AnimatedImageError, .tooLarge)
        }
        XCTAssertThrowsError(try AnimatedImageSniffer.check(Data(count: 10), AnimatedImageInfo(mime: "image/webp", width: 300, height: 1025))) {
            XCTAssertEqual($0 as? AnimatedImageError, .tooWide)
        }
        XCTAssertEqual(UserFacingError.message(for: AnimatedImageError.tooLarge), GifText.tooLarge)
        XCTAssertEqual(UserFacingError.message(for: AnimatedImageError.tooWide), GifText.tooWide)
    }
}
```

Dans `OutboxTests.swift`, après `testPhotoIsUploadedThenSentAndProgressReported` :

```swift
    /// An own animated GIF (#13) is queued as is, with its `image`, and uploaded as a photo (`purpose=message`).
    func testAnimatedImageIsQueuedAsIs() async throws {
        let gif = try XCTUnwrap(Data(base64Encoded: "R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7"))
        let image = ImageDTO(mime: "image/gif", width: 4, height: 4, animated: true)
        let clientId = try store.enqueueImage(conversationId: "g", jpeg: gif, caption: "", replyToId: "m0",
                                              authorId: Make.me, image: image)
        XCTAssertEqual(try rows(store).last?.image, image, "the pending bubble knows it moves")
        api.uploadHandler = { data, purpose in
            XCTAssertEqual(purpose, .message)
            XCTAssertEqual(data, gif)
            return UploadResponse(id: "media1", width: 4, height: 4, size: data.count, mime: "image/gif")
        }
        await Outbox(api: api, store: store, onProgress: { _, _ in }).flush()
        XCTAssertEqual(api.sentRequests.first?.mediaId, "media1")
        XCTAssertEqual(api.sentRequests.first?.replyToId, "m0")
        XCTAssertNil(try store.pendingImageData(clientId: clientId))
    }
```

Run: `cd ios/BijeKit && swift test --filter "AnimatedImageSnifferTests|OutboxTests"`
Expected: FAIL (compilation : `AnimatedImageSniffer` inconnu, `enqueueImage` sans `image:`).

- [ ] **Step 3: Le lecteur d'octets**

`ios/BijeKit/Sources/BijeKit/Media/AnimatedImageSniffer.swift` :

```swift
import Foundation

/// An animated GIF or WebP as read from its bytes: type and size in pixels.
public struct AnimatedImageInfo: Equatable, Sendable {
    public var mime: String
    public var width: Int
    public var height: Int

    public init(mime: String, width: Int, height: Int) {
        self.mime = mime
        self.width = width
        self.height = height
    }
}

public enum AnimatedImageError: Error, Equatable, Sendable {
    /// Over 15 Mo: the server would answer 413.
    case tooLarge
    /// A side over 1 024 px: the server would answer 400 `media_invalid`.
    case tooWide
}

/// Tells an animated GIF or WebP (at least 2 complete frames) from anything else, without decoding it
/// (#13). The same walk as the web and Android, pinned by `contract/cases/animated_images.json`.
public enum AnimatedImageSniffer {
    public static let maxBytes = 15_000_000
    public static let maxSide = 1024

    public static func sniff(_ data: Data) -> AnimatedImageInfo? {
        let bytes = [UInt8](data)
        return gif(bytes) ?? webp(bytes)
    }

    public static func check(_ data: Data, _ info: AnimatedImageInfo) throws {
        if data.count > maxBytes { throw AnimatedImageError.tooLarge }
        if max(info.width, info.height) > maxSide { throw AnimatedImageError.tooWide }
    }

    private static func gif(_ b: [UInt8]) -> AnimatedImageInfo? {
        guard b.count >= 13, Array(b[0..<6]) == Array("GIF87a".utf8) || Array(b[0..<6]) == Array("GIF89a".utf8) else {
            return nil
        }
        let width = Int(b[6]) | Int(b[7]) << 8
        let height = Int(b[8]) | Int(b[9]) << 8
        var p = 13
        if b[10] & 0x80 != 0 { p += 3 << (Int(b[10] & 7) + 1) }
        var frames = 0
        /// Skips data sub-blocks from `p`; false when the file ends first.
        func skipSubBlocks() -> Bool {
            while p < b.count {
                let n = Int(b[p])
                p += 1
                if n == 0 { return true }
                p += n
            }
            return false
        }
        while p < b.count {
            switch b[p] {
            case 0x3B:
                return nil
            case 0x21:
                p += 2
                if !skipSubBlocks() { return nil }
            case 0x2C:
                guard p + 10 <= b.count else { return nil }
                let packed = b[p + 9]
                p += 10
                if packed & 0x80 != 0 { p += 3 << (Int(packed & 7) + 1) }
                p += 1
                if !skipSubBlocks() { return nil }
                frames += 1
                if frames >= 2 { return AnimatedImageInfo(mime: "image/gif", width: width, height: height) }
            default:
                return nil
            }
        }
        return nil
    }

    private static func webp(_ b: [UInt8]) -> AnimatedImageInfo? {
        guard b.count >= 12, Array(b[0..<4]) == Array("RIFF".utf8), Array(b[8..<12]) == Array("WEBP".utf8) else {
            return nil
        }
        var p = 12
        var size: (Int, Int)?
        var frames = 0
        func u32(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
        func u24(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 }
        while p + 8 <= b.count {
            let fourcc = String(decoding: b[p..<p + 4], as: UTF8.self)
            let length = u32(p + 4)
            let start = p + 8
            guard length >= 0, start + length <= b.count else { break }
            if fourcc == "VP8X", length >= 10 { size = (1 + u24(start + 4), 1 + u24(start + 7)) }
            if fourcc == "ANMF" { frames += 1 }
            p = start + length + (length & 1)
        }
        guard let size, frames >= 2 else { return nil }
        return AnimatedImageInfo(mime: "image/webp", width: size.0, height: size.1)
    }
}
```

`Validation.swift`, dans `UserFacingError.message(for:)`, après le bloc `ImagePreparationError` :

```swift
        if let error = error as? AnimatedImageError {
            return error == .tooLarge ? GifText.tooLarge : GifText.tooWide
        }
```

- [ ] **Step 4: L'envoi**

`Store+Outbox.swift:14-21` :

```swift
    /// Optimistic photo send. `jpeg` is the already prepared upload (see `ImagePreparer`), or an animated GIF or
    /// WebP kept as is with its `image` (#13); it stays in the outbox until the upload succeeds.
    @discardableResult
    public func enqueueImage(conversationId: String, jpeg: Data, caption: String, replyToId: String?,
                             authorId: String, image: ImageDTO? = nil, now: Date = Date()) throws -> String {
        try enqueue(conversationId: conversationId, kind: "image", body: caption, imageData: jpeg,
                    replyToId: replyToId, authorId: authorId, now: now, image: image)
    }
```

et `enqueue(…)` gagne `image: ImageDTO? = nil` après `moving fileURL: URL? = nil`, passé à `MessageRecord(pendingClientId:…, file: file, image: image)`.

`LiveSession+Actions.swift:26-33` :

```swift
    /// An animated GIF or WebP leaves as is (#13), after the size checks; anything else is converted off the
    /// main thread (HEIC → JPEG sRGB ≤ 2048 px). Then queued like a text.
    public func sendPhoto(_ original: Data, caption: String, in conversationId: String, replyTo replyToId: String?) async throws {
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if let animated = AnimatedImageSniffer.sniff(original) {
            try AnimatedImageSniffer.check(original, animated)
            try store.enqueueImage(conversationId: conversationId, jpeg: original, caption: trimmed,
                                   replyToId: replyToId, authorId: me,
                                   image: ImageDTO(mime: animated.mime, width: animated.width,
                                                   height: animated.height, animated: true))
        } else {
            let prepared = try await Self.prepareOffMain(original)
            try store.enqueueImage(conversationId: conversationId, jpeg: prepared.jpeg, caption: trimmed,
                                   replyToId: replyToId, authorId: me)
        }
        flushOutbox()
    }
```

- [ ] **Step 5: Lancer les tests**

Run: `cd ios/BijeKit && swift test`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add contract/cases/animated_images.json ios/BijeKit
git commit -m "feat(ios): send own animated GIF and WebP as is (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 3: BijeKit : routes `/gifs`, envoi d'un GIF de Klipy par la file

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Network/APIClient.swift:38-42` (`gifsTrending`, `gifsSearch`, `uploadGif`)
- Modify: `ios/BijeKit/Sources/BijeKit/Network/HTTPAPIClient.swift:134-154`
- Modify: `ios/BijeKit/Sources/BijeKit/Network/Multipart.swift:6-35` (`MultipartBody(gifId:boundary:)`)
- Modify: `ios/BijeKit/Sources/BijeKit/Network/MediaAuth.swift` (`gifPreviewURL`, jeton aussi sur `/gifs/`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Store+Outbox.swift` (`enqueueGif`)
- Modify: `ios/BijeKit/Sources/BijeKit/Sync/Outbox.swift:46-92` (un `gifId` part par `uploadGif`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Queries.swift:81-92, 304-347` (`MessageRow.pendingGifId`)
- Modify: `ios/BijeKit/Sources/BijeKit/Session/LiveSession+Actions.swift` (`gifs(query:page:)`, `sendGif`)
- Modify: `ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift`
- Create: `ios/BijeKit/Tests/BijeKitTests/GifSendTests.swift`
- Modify: `ios/BijeKit/Tests/BijeKitTests/HTTPAPIClientTests.swift`

**Interfaces:**
- Consumes: `GifItem`, `GifPage`, `ImageDTO`, `OutboxRecord.gifId` (tâche 1).
- Produces: `APIClient.gifsTrending(page: Int) async throws -> GifPage` ; `APIClient.gifsSearch(query: String, page: Int) async throws -> GifPage` ; `APIClient.uploadGif(id: String) async throws -> UploadResponse` ; `MultipartBody.init(gifId: String, boundary: String = …)` ; `MediaAuth.gifPreviewURL(baseURL: URL, id: String) -> URL` ; `Store.enqueueGif(conversationId:gifId:width:height:replyToId:authorId:now:) throws -> String` ; `MessageRow.pendingGifId: String?` ; `LiveSession.gifs(query: String, page: Int) async throws -> GifPage` (texte vide = tendances) ; `LiveSession.sendGif(_ item: GifItem, in conversationId: String, replyTo replyToId: String?) throws`.

- [ ] **Step 1: Écrire les tests qui échouent**

`FakeAPIClient.swift`, avec les autres scripts :

```swift
    /// GIF pages by request: "trending:<page>" or "search:<query>:<page>".
    var gifPages: [String: Result<GifPage, Error>] = [:]
    /// `uploadGif`: the Klipy id.
    var gifUploadHandler: ((String) throws -> UploadResponse)?
```

et avec les autres méthodes :

```swift
    func gifsTrending(page: Int) async throws -> GifPage {
        record("gifs:trending:\(page)")
        guard let result = gifPages["trending:\(page)"] else { throw Self.unscripted }
        return try result.get()
    }

    func gifsSearch(query: String, page: Int) async throws -> GifPage {
        record("gifs:search:\(query):\(page)")
        guard let result = gifPages["search:\(query):\(page)"] else { throw Self.unscripted }
        return try result.get()
    }

    func uploadGif(id: String) async throws -> UploadResponse {
        record("upload:gif:\(id)")
        guard let gifUploadHandler else { throw Self.unscripted }
        return try gifUploadHandler(id)
    }
```

`ios/BijeKit/Tests/BijeKitTests/GifSendTests.swift` :

```swift
import GRDB
import XCTest
@testable import BijeKit

/// A GIF chosen in the picker (#13): shown at once, uploaded by its id, the same retries as a photo.
final class GifSendTests: XCTestCase {
    private var store: Store!
    private var api: FakeAPIClient!
    private let item = GifItem(id: "chat-qui-danse-7Hx2", title: "Chat qui danse", width: 220, height: 124)

    override func setUpWithError() throws {
        store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        api = FakeAPIClient()
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind,
                       body: request.body ?? "", mediaId: request.mediaId, replyToId: request.replyToId,
                       clientId: request.clientId, createdAt: Make.t0,
                       image: ImageDTO(mime: "image/webp", width: 498, height: 280, animated: true))
        }
    }

    private func page() throws -> [MessageRow] {
        try store.reader.read { db in try Queries.messagePage(db, conversationId: "g", me: Make.me, limit: 10) }
    }

    func testThePendingBubbleShowsThePreviewThenTheServerMessage() async throws {
        let clientId = try store.enqueueGif(conversationId: "g", gifId: item.id, width: item.width, height: item.height,
                                            replyToId: "m0", authorId: Make.me)
        let pending = try XCTUnwrap(try page().first { $0.message.clientId == clientId })
        XCTAssertEqual(pending.message.kind, "image")
        XCTAssertEqual(pending.message.body, "")
        XCTAssertEqual(pending.message.image, ImageDTO(mime: "image/webp", width: 220, height: 124, animated: true))
        XCTAssertEqual(pending.pendingGifId, item.id)
        XCTAssertNil(pending.pendingImage)

        api.gifUploadHandler = { id in
            XCTAssertEqual(id, "chat-qui-danse-7Hx2")
            return UploadResponse(id: "media9", width: 498, height: 280, size: 184_320, mime: "image/webp")
        }
        await Outbox(api: api, store: store, onProgress: { _, _ in }).flush()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("upload") }, ["upload:gif:chat-qui-danse-7Hx2"])
        XCTAssertEqual(api.sentRequests.first?.kind, "image")
        XCTAssertEqual(api.sentRequests.first?.mediaId, "media9")
        XCTAssertEqual(api.sentRequests.first?.replyToId, "m0")
        let sent = try XCTUnwrap(try page().first { $0.message.clientId == clientId })
        XCTAssertEqual(sent.message.status, .sent)
        XCTAssertNil(sent.pendingGifId)
    }

    func testOfflineKeepsItPendingAndUploadsOnce() async throws {
        let clientId = try store.enqueueGif(conversationId: "g", gifId: item.id, width: 220, height: 124,
                                            replyToId: nil, authorId: Make.me)
        api.gifUploadHandler = { _ in UploadResponse(id: "media9", width: 498, height: 280, size: 1, mime: "image/webp") }
        let send = api.sendHandler
        api.sendHandler = { _, _ in throw APIError.transport(.notConnectedToInternet) }
        await Outbox(api: api, store: store, onProgress: { _, _ in }).flush()
        XCTAssertEqual(try page().first { $0.message.clientId == clientId }?.message.status, .pending)
        api.sendHandler = send
        await Outbox(api: api, store: store, onProgress: { _, _ in }).flush()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("upload") }.count, 1, "the media id is kept: never uploaded twice")
        XCTAssertEqual(api.sentRequests.last?.mediaId, "media9")
    }

    func testAnUnknownGifFailsLikeARefusedPhoto() async throws {
        let clientId = try store.enqueueGif(conversationId: "g", gifId: item.id, width: 220, height: 124,
                                            replyToId: nil, authorId: Make.me)
        api.gifUploadHandler = { _ in throw APIError.http(status: 404, code: "not_found", message: "unknown gif") }
        await Outbox(api: api, store: store, onProgress: { _, _ in }).flush()
        XCTAssertEqual(try page().first { $0.message.clientId == clientId }?.message.status, .failed)
    }

    func testTheSessionSearchesOrShowsTheTrends() async throws {
        let live = LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                               tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(),
                               connectivity: ConnectivityMonitor(), networkUpdates: AsyncStream { _ in })
        defer { live.stop() }
        let page = GifPage(items: [item], hasNext: false)
        api.gifPages = ["trending:1": .success(page), "search:chat:2": .success(page)]
        _ = try await live.gifs(query: "", page: 1)
        _ = try await live.gifs(query: "chat", page: 2)
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("gifs") }, ["gifs:trending:1", "gifs:search:chat:2"])
        XCTAssertEqual(GifQuery.normalized("  chat \n"), "chat")
        XCTAssertEqual(GifQuery.normalized(String(repeating: "é", count: 120)), String(repeating: "é", count: 100))
    }

    func testMediaAuthCoversThePreviews() {
        let base = URL(string: "http://localhost:8080")!
        XCTAssertEqual(MediaAuth.gifPreviewURL(baseURL: base, id: "chat qui/danse").absoluteString,
                       "http://localhost:8080/gifs/preview/chat%20qui%2Fdanse")
        let preview = MediaAuth.authorize(URLRequest(url: MediaAuth.gifPreviewURL(baseURL: base, id: "a")), baseURL: base, token: "tok")
        XCTAssertEqual(preview.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        let elsewhere = MediaAuth.authorize(URLRequest(url: URL(string: "https://static.klipy.com/gifs/preview/a")!),
                                            baseURL: base, token: "tok")
        XCTAssertNil(elsewhere.value(forHTTPHeaderField: "Authorization"))
    }

    func testTheGifMultipartHasNoFile() {
        let body = String(decoding: MultipartBody(gifId: "chat-qui-danse-7Hx2", boundary: "XYZ").data, as: UTF8.self)
        XCTAssertEqual(body, "--XYZ\r\nContent-Disposition: form-data; name=\"purpose\"\r\n\r\ngif\r\n"
                       + "--XYZ\r\nContent-Disposition: form-data; name=\"gif_id\"\r\n\r\nchat-qui-danse-7Hx2\r\n--XYZ--\r\n")
    }
}
```

Dans `HTTPAPIClientTests.swift` :

```swift
    func testGifRoutes() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("gif_search")) }
        let trending = try await client().gifsTrending(page: 1)
        XCTAssertEqual(trending.items.count, 2)
        _ = try await client().gifsSearch(query: "chat qui danse & co", page: 3)
        XCTAssertEqual(StubURLProtocol.captured.map { $0.url?.absoluteString },
                       ["http://localhost:8080/gifs/trending?page=1",
                        "http://localhost:8080/gifs/search?q=chat%20qui%20danse%20%26%20co&page=3"])
        respond(503, #"{"error":{"code":"gifs_unavailable","message":"GIF search is not configured"}}"#)
        do {
            _ = try await client().gifsTrending(page: 1)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? APIError)?.code, "gifs_unavailable")
        }
    }
```

Run: `cd ios/BijeKit && swift test --filter "GifSendTests|HTTPAPIClientTests"`
Expected: FAIL (compilation : `enqueueGif`, `gifsTrending`, `MultipartBody(gifId:)` inconnus).

- [ ] **Step 2: Client HTTP**

`APIClient.swift`, après `uploadFile` :

```swift
    /// `GET /gifs/trending?page=N` (#13).
    func gifsTrending(page: Int) async throws -> GifPage
    /// `GET /gifs/search?q=…&page=N`; `query` is already trimmed and at most 100 characters.
    func gifsSearch(query: String, page: Int) async throws -> GifPage
    /// `POST /media` `purpose=gif` with the Klipy id: the server fetches and stores the GIF.
    func uploadGif(id: String) async throws -> UploadResponse
```

`HTTPAPIClient.swift`, après `uploadFile` :

```swift
    public func gifsTrending(page: Int) async throws -> GifPage {
        try await send("GET", "/gifs/trending?page=\(page)")
    }

    public func gifsSearch(query: String, page: Int) async throws -> GifPage {
        try await send("GET", "/gifs/search?q=\(Self.pathEncode(query))&page=\(page)")
    }

    public func uploadGif(id: String) async throws -> UploadResponse {
        try await upload(MultipartBody(gifId: id), progress: { _ in })
    }
```

`Multipart.swift`, dans `MultipartBody`, après l'init existant :

```swift
    /// `purpose=gif` (#13): the Klipy id in a `gif_id` text part, and no `file` part.
    public init(gifId: String, boundary: String = "bije-\(UUID().uuidString.lowercased())") {
        self.boundary = boundary
        var body = Data()
        func line(_ text: String) { body.append(Data((text + "\r\n").utf8)) }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"purpose\"")
        line("")
        line("gif")
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"gif_id\"")
        line("")
        line(gifId.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: ""))
        line("--\(boundary)--")
        self.data = body
    }
```

`MediaAuth.swift` :

```swift
    /// `GET /gifs/preview/{id}` (#13), authorised like a media.
    public static func gifPreviewURL(baseURL: URL, id: String) -> URL {
        URL(string: baseURL.absoluteString + "/gifs/preview/" + HTTPAPIClient.pathEncode(id))!
    }
```

et dans `authorize`, la condition `url.path.hasPrefix("/media/")` devient `url.path.hasPrefix("/media/") || url.path.hasPrefix("/gifs/")` (commentaire : « `/media/*` and the GIF previews `/gifs/*` »).

- [ ] **Step 3: File d'envoi**

`Store+Outbox.swift`, après `enqueueImage` :

```swift
    /// A GIF chosen in the picker (#13): no bytes, no caption; the pending bubble shows the preview of `gifId`
    /// at the preview's size, the outbox uploads it by id (`purpose=gif`).
    @discardableResult
    public func enqueueGif(conversationId: String, gifId: String, width: Int, height: Int, replyToId: String?,
                           authorId: String, now: Date = Date()) throws -> String {
        let clientId = UUID().uuidString.lowercased()
        try writer.write { db in
            let order = try Self.nextLocalOrder(db)
            try MessageRecord(pendingClientId: clientId, conversationId: conversationId, authorId: authorId,
                              kind: "image", body: "", replyToId: replyToId, createdAt: now, localOrder: order,
                              image: ImageDTO(mime: "image/webp", width: width, height: height, animated: true)).insert(db)
            var entry = OutboxRecord(clientId: clientId, conversationId: conversationId, kind: "image", body: "",
                                     replyToId: replyToId, imageData: nil, mediaId: nil, localOrder: order, file: nil)
            entry.gifId = gifId
            try entry.insert(db)
        }
        return clientId
    }
```

`Outbox.swift:744-763`, le début du bloc d'upload devient :

```swift
                if item.hasUpload, mediaId == nil {
                    let clientId = item.clientId
                    let progress = onProgress
                    let upload: UploadResponse
                    if let gifId = item.gifId {
                        // A GIF of the picker (#13): the server fetches it from Klipy by id.
                        upload = try await api.uploadGif(id: gifId)
                    } else {
                        // A file's bytes wait on disk, a photo's or a voice message's in the entry.
                        guard let bytes = item.kind == "file" ? store.outboxFileData(clientId: item.clientId) : item.imageData else {
                            try store.failOutbox(clientId: item.clientId)
                            continue
                        }
                        if item.kind == "file" {
                            let file = item.file ?? FileDTO(name: FileAttachment.defaultName, size: bytes.count,
                                                            mime: FileAttachment.defaultMime)
                            upload = try await api.uploadFile(bytes, name: file.name, mime: file.mime) { progress(clientId, $0) }
                        } else {
                            let purpose: MediaPurpose = item.kind == "voice" ? .voice : .message
                            upload = try await api.uploadMedia(bytes, purpose: purpose) { progress(clientId, $0) }
                        }
                    }
                    try store.setOutboxMedia(clientId: item.clientId, mediaId: upload.id)
                    mediaId = upload.id
                }
```

`Queries.swift` : `MessageRow` gagne, après `pendingImage`,

```swift
    /// The Klipy id of a picker GIF still being sent (#13): the bubble shows its preview.
    public var pendingGifId: String? = nil
```

et dans `messagePage`, après la lecture de `pendingImages` (ligne 311) :

```swift
        let pendingGifs = Dictionary(uniqueKeysWithValues: try Row.fetchAll(db, sql: """
            SELECT clientId, gifId FROM outbox WHERE gifId IS NOT NULL
            AND clientId IN (\(databaseQuestionMarks(count: pendingClientIds.count)))
            """, arguments: StatementArguments(pendingClientIds)).map { ($0["clientId"] as String, $0["gifId"] as String) })
```

et la construction du `MessageRow` (ligne 345-347) ajoute `pendingGifId: message.clientId.flatMap { pendingGifs[$0] }` après `pendingImage:`. `pendingClientIds` ne retient que les lignes sans `seq` : une fois le message acquitté, `pendingGifId` vaut `nil`.

- [ ] **Step 4: Session**

`LiveSession+Actions.swift`, après `sendPhoto` :

```swift
    /// The picker's page (#13): the trends without text, else the search (text trimmed, at most 100 characters).
    public func gifs(query: String, page: Int) async throws -> GifPage {
        let text = GifQuery.normalized(query)
        return text.isEmpty ? try await api.gifsTrending(page: page) : try await api.gifsSearch(query: text, page: page)
    }

    /// A GIF touched in the picker (#13): shown at once, sent by its id, with the reply under way.
    public func sendGif(_ item: GifItem, in conversationId: String, replyTo replyToId: String?) throws {
        try store.enqueueGif(conversationId: conversationId, gifId: item.id, width: item.width, height: item.height,
                             replyToId: replyToId, authorId: me)
        flushOutbox()
    }
```

`GifQuery` est créé à la tâche 4 ; pour compiler ici, l'ajouter dès maintenant dans `ios/BijeKit/Sources/BijeKit/Presentation/GifSearchModel.swift` (le fichier que la tâche 4 complète) :

```swift
import Foundation

/// The text sent to `GET /gifs/search` (#13): trimmed, at most 100 characters counted as the server counts
/// them (Unicode scalars, like the web's code points and Android's), so it never answers 400.
public enum GifQuery {
    public static let maxLength = 100

    public static func normalized(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: trimmed.unicodeScalars.prefix(maxLength))
        return String(scalars)
    }
}
```

- [ ] **Step 5: Lancer les tests**

Run: `cd ios/BijeKit && swift test`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add ios/BijeKit
git commit -m "feat(ios): GIF search routes and picker GIFs sent through the outbox (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 4: BijeKit : recherche différée et annulée

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Presentation/GifSearchModel.swift` (créé à la tâche 3 avec `GifQuery`)
- Create: `ios/BijeKit/Tests/BijeKitTests/GifSearchModelTests.swift`

**Interfaces:**
- Consumes: `GifItem`, `GifPage` (tâche 1), `GifQuery.normalized` (tâche 3).
- Produces: `GifLoader = @Sendable (_ query: String, _ page: Int) async throws -> GifPage` ; `GifSearchPhase: Equatable { case loading, results, empty, unavailable }` ; `@MainActor @Observable final class GifSearchModel` avec `init(debounce: Duration = .milliseconds(400), load: @escaping GifLoader)`, `items: [GifItem]`, `phase: GifSearchPhase`, `hasNext: Bool`, `query: String` (lecture), `start()`, `search(_ text: String)`, `loadMore(after item: GifItem)`, `settle() async` (attend la tâche en cours, pour les tests).

Règles (tranchées ici, mêmes sur le web et Android) : `start()` charge les tendances tout de suite ; `search(_:)` attend 400 ms sans nouvelle frappe puis charge la page 1 du texte normalisé (vide → tendances) ; chaque nouvelle frappe annule l'attente et la requête en cours, et le résultat d'une requête dépassée est ignoré ; un texte qui ne change pas une fois normalisé ne relance rien ; `loadMore(after:)` charge la page suivante quand `item` est l'un des 6 derniers, si `hasNext`, au plus une à la fois, et la page 20 est la dernière ; erreur sur la page 1 → `unavailable` (liste vidée), sur une page suivante → `hasNext = false`, liste gardée ; page 1 vide → `empty`.

- [ ] **Step 1: Écrire les tests qui échouent**

`ios/BijeKit/Tests/BijeKitTests/GifSearchModelTests.swift` :

```swift
import XCTest
@testable import BijeKit

private actor Requests {
    private(set) var log: [String] = []
    func add(_ entry: String) { log.append(entry) }
}

/// The picker's search (#13): 400 ms after the last key, the request under way cancelled by the next one.
@MainActor
final class GifSearchModelTests: XCTestCase {
    private nonisolated func item(_ id: String) -> GifItem { GifItem(id: id, title: id, width: 100, height: 100) }

    func testTrendsAtOnceThenOneSearchAfterThePause() async {
        let requests = Requests()
        let model = GifSearchModel(debounce: .milliseconds(50)) { [self] query, page in
            await requests.add("\(query):\(page)")
            return GifPage(items: [item(query.isEmpty ? "trend" : query)], hasNext: false)
        }
        model.start()
        await model.settle()
        XCTAssertEqual(model.items.map(\.id), ["trend"])
        XCTAssertEqual(model.phase, .results)
        model.search("c")
        model.search("ch")
        model.search("  chat ")
        XCTAssertEqual(model.phase, .loading)
        await model.settle()
        let log = await requests.log
        XCTAssertEqual(log, [":1", "chat:1"], "one request for the three keys, trimmed")
        XCTAssertEqual(model.items.map(\.id), ["chat"])
        model.search("chat  ")
        await model.settle()
        let unchanged = await requests.log
        XCTAssertEqual(unchanged.count, 2, "the same text once trimmed asks nothing")
        model.search("")
        await model.settle()
        XCTAssertEqual(model.items.map(\.id), ["trend"], "an emptied field shows the trends again")
    }

    func testAnOutdatedAnswerNeverWins() async {
        let model = GifSearchModel(debounce: .milliseconds(10)) { [self] query, _ in
            if query == "lent" { try await Task.sleep(for: .milliseconds(300)) }
            return GifPage(items: [item(query)], hasNext: false)
        }
        model.search("lent")
        try? await Task.sleep(for: .milliseconds(60))
        model.search("vite")
        await model.settle()
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.items.map(\.id), ["vite"])
    }

    func testEmptyAndUnavailable() async {
        let model = GifSearchModel(debounce: .milliseconds(10)) { query, _ in
            if query == "panne" { throw APIError.http(status: 503, code: "gifs_unavailable", message: "") }
            if query == "trop" { throw APIError.http(status: 429, code: "rate_limited", message: "") }
            return GifPage(items: [], hasNext: false)
        }
        model.search("rien")
        await model.settle()
        XCTAssertEqual(model.phase, .empty)
        model.search("panne")
        await model.settle()
        XCTAssertEqual(model.phase, .unavailable)
        XCTAssertTrue(model.items.isEmpty)
        model.search("trop")
        await model.settle()
        XCTAssertEqual(model.phase, .unavailable)
    }

    func testPagesFollowNearTheEndOnlyWhileThereAreMore() async {
        let requests = Requests()
        let model = GifSearchModel(debounce: .milliseconds(10)) { [self] _, page in
            await requests.add("\(page)")
            if page == 3 { throw APIError.transport(.notConnectedToInternet) }
            return GifPage(items: (0..<24).map { item("p\(page)-\($0)") }, hasNext: true)
        }
        model.start()
        await model.settle()
        model.loadMore(after: model.items[10])
        await model.settle()
        var log = await requests.log
        XCTAssertEqual(log, ["1"], "far from the end: nothing")
        model.loadMore(after: model.items[20])
        model.loadMore(after: model.items[21])
        await model.settle()
        log = await requests.log
        XCTAssertEqual(log, ["1", "2"], "one page at a time")
        XCTAssertEqual(model.items.count, 48)
        model.loadMore(after: model.items[47])
        await model.settle()
        XCTAssertEqual(model.items.count, 48, "a failed next page keeps the list")
        XCTAssertFalse(model.hasNext)
        XCTAssertEqual(model.phase, .results)
    }
}
```

Run: `cd ios/BijeKit && swift test --filter GifSearchModelTests`
Expected: FAIL (compilation : `GifSearchModel` inconnu).

- [ ] **Step 2: Le modèle**

Dans `GifSearchModel.swift`, ajouter `import Observation` sous `import Foundation`, puis, sous `GifQuery` :

```swift
public typealias GifLoader = @Sendable (_ query: String, _ page: Int) async throws -> GifPage

public enum GifSearchPhase: Equatable, Sendable {
    case loading, results, empty, unavailable
}

/// State of the GIF picker (#13). Trends without text; a search 400 ms after the last key; any newer request
/// cancels the one under way, and an outdated answer is dropped. Pages follow near the end of the grid.
@MainActor
@Observable
public final class GifSearchModel {
    public static let lastPage = 20
    /// The next page is asked for when one of the last `prefetch` items shows.
    public static let prefetch = 6

    public private(set) var items: [GifItem] = []
    public private(set) var phase: GifSearchPhase = .loading
    public private(set) var hasNext = false
    public private(set) var query = ""

    private let debounce: Duration
    private let load: GifLoader
    private var page = 0
    private var generation = 0
    private var task: Task<Void, Never>?
    private var loadingMore = false

    public init(debounce: Duration = .milliseconds(400), load: @escaping GifLoader) {
        self.debounce = debounce
        self.load = load
    }

    /// The trends, at once (the sheet just opened).
    public func start() {
        restart(query: "", wait: false)
    }

    /// A key typed in the field.
    public func search(_ text: String) {
        let normalized = GifQuery.normalized(text)
        guard normalized != query else { return }
        restart(query: normalized, wait: true)
    }

    public func loadMore(after item: GifItem) {
        guard hasNext, !loadingMore, page < Self.lastPage,
              let index = items.firstIndex(of: item), index >= items.count - Self.prefetch else { return }
        loadingMore = true
        let mine = generation
        let next = page + 1
        let query = query
        let load = load
        task = Task { [weak self] in
            let result: Result<GifPage, Error>
            do { result = .success(try await load(query, next)) } catch { result = .failure(error) }
            guard let self, mine == self.generation else { return }
            self.loadingMore = false
            switch result {
            case .success(let more):
                self.items += more.items.filter { new in !self.items.contains { $0.id == new.id } }
                self.page = next
                self.hasNext = more.hasNext
            case .failure:
                self.hasNext = false
            }
        }
    }

    /// Waits for the request under way, and for any that replaced it meanwhile (tests).
    public func settle() async {
        var seen = -1
        while seen != generation || loadingMore {
            seen = generation
            await task?.value
        }
    }

    private func restart(query: String, wait: Bool) {
        task?.cancel()
        generation += 1
        loadingMore = false
        self.query = query
        phase = .loading
        let mine = generation
        let debounce = debounce
        let load = load
        task = Task { [weak self] in
            if wait {
                do { try await Task.sleep(for: debounce) } catch { return }
            }
            let result: Result<GifPage, Error>
            do { result = .success(try await load(query, 1)) } catch { result = .failure(error) }
            guard !Task.isCancelled, let self, mine == self.generation else { return }
            switch result {
            case .success(let first):
                self.items = first.items
                self.page = 1
                self.hasNext = first.hasNext
                self.phase = first.items.isEmpty ? .empty : .results
            case .failure:
                self.items = []
                self.hasNext = false
                self.phase = .unavailable
            }
        }
    }
}
```

- [ ] **Step 3: Lancer les tests**

Run: `cd ios/BijeKit && swift test --filter GifSearchModelTests`
Expected: PASS. Puis `swift test` en entier : PASS.

- [ ] **Step 4: Commit**

```bash
git add ios/BijeKit
git commit -m "feat(ios): GIF picker search, debounced and cancelled (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 5: BijeKit : trames animées (ImageIO), places de lecture, taille de la bulle

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Media/AnimatedFrames.swift`
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/AnimatedSlots.swift`
- Create: `ios/BijeKit/Tests/BijeKitTests/AnimatedFramesTests.swift`
- Create: `ios/BijeKit/Tests/BijeKitTests/AnimatedSlotsTests.swift`

**Interfaces:**
- Consumes: rien des tâches précédentes (types de base).
- Produces: `final class AnimatedFrames: @unchecked Sendable` avec `init?(data: Data, maxPixelSize: Int? = nil)`, `count: Int`, `delays: [TimeInterval]`, `duration: TimeInterval`, `pixelWidth: Int`, `pixelHeight: Int`, `index(at elapsed: TimeInterval) -> Int`, `image(at index: Int) -> CGImage?`, `static normalizedDelay(_ seconds: Double?) -> TimeInterval` ; `struct AnimatedSlots: Equatable, Sendable` avec `static let limit = 3`, `static func order(seq: Int64?, localOrder: Int64) -> Int64`, `mutating show(_ id: String, order: Int64)`, `mutating hide(_ id: String)`, `playing: Set<String>` ; `enum BubbleImageSize` avec `static func fitted(width: Int, height: Int, maxWidth: Double = 240, maxHeight: Double = 320, minWidth: Double = 120) -> CGSize?`.

- [ ] **Step 1: Écrire les tests qui échouent**

`ios/BijeKit/Tests/BijeKitTests/AnimatedFramesTests.swift` :

```swift
import XCTest
@testable import BijeKit

/// Frames of an animated GIF or WebP read by ImageIO (#13): delays, the frame of a moment, one decoded image.
final class AnimatedFramesTests: XCTestCase {
    private let gif = Data(base64Encoded: "R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7")!
    private let webp = Data(base64Encoded: "UklGRsQAAABXRUJQVlA4WAoAAAACAAAAAwAAAwAAQU5JTQYAAAAAAAAAAABBTk1GSgAAAAAAAAAAAAMAAAMAAGQAAAJWUDggMgAAADABAJ0BKgQABAABQCYloAADcAD+8ut///mwP/bz/wR6Af//0uD//pcH//S4P/SkAAAAQU5NRkYAAAAAAAAAAAADAAADAABkAAAAVlA4IC4AAAA0AQCdASoEAAQAAAAmJaAAA3AA/vtV4///S4P/+lwf/9Lg/9Lg//rV5Vesq6AA")!

    func testAGifHasItsFramesAndDelays() throws {
        let frames = try XCTUnwrap(AnimatedFrames(data: gif))
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames.delays, [0.1, 0.1])
        XCTAssertEqual(frames.duration, 0.2, accuracy: 0.0001)
        XCTAssertEqual(frames.pixelWidth, 4)
        XCTAssertEqual(frames.index(at: 0.05), 0)
        XCTAssertEqual(frames.index(at: 0.15), 1)
        XCTAssertEqual(frames.index(at: 0.25), 0, "it loops")
        XCTAssertEqual(frames.image(at: 1)?.width, 4)
    }

    func testAWebPToo() throws {
        let frames = try XCTUnwrap(AnimatedFrames(data: webp, maxPixelSize: 2))
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames.image(at: 0)?.width, 2, "decoded at the size it is drawn")
    }

    func testDelaysLikeTheBrowsers() {
        XCTAssertEqual(AnimatedFrames.normalizedDelay(nil), 0.1)
        XCTAssertEqual(AnimatedFrames.normalizedDelay(0), 0.1)
        XCTAssertEqual(AnimatedFrames.normalizedDelay(0.01), 0.1)
        XCTAssertEqual(AnimatedFrames.normalizedDelay(0.02), 0.02)
        XCTAssertNil(AnimatedFrames(data: Data("pas une image".utf8)))
    }
}
```

`ios/BijeKit/Tests/BijeKitTests/AnimatedSlotsTests.swift` :

```swift
import XCTest
@testable import BijeKit

/// At most 3 animated bubbles play (#13): those on screen, the newest first.
final class AnimatedSlotsTests: XCTestCase {
    func testTheThreeNewestOnScreenPlay() {
        var slots = AnimatedSlots()
        for seq in 1...5 { slots.show("m\(seq)", order: AnimatedSlots.order(seq: Int64(seq), localOrder: 0)) }
        XCTAssertEqual(slots.playing, ["m5", "m4", "m3"])
        slots.hide("m5")
        XCTAssertEqual(slots.playing, ["m4", "m3", "m2"], "a freed place goes to the next newest")
        slots.show("pending", order: AnimatedSlots.order(seq: nil, localOrder: 1))
        XCTAssertEqual(slots.playing, ["pending", "m4", "m3"], "a send under way is the newest")
        slots.show("m4", order: AnimatedSlots.order(seq: 4, localOrder: 0))
        XCTAssertEqual(slots.playing.count, 3, "shown twice counts once")
    }

    func testTheBubbleSizeComesFromTheImage() {
        XCTAssertEqual(BubbleImageSize.fitted(width: 220, height: 124), CGSize(width: 220, height: 124))
        let wide = BubbleImageSize.fitted(width: 498, height: 280)!
        XCTAssertEqual(wide.width, 240, accuracy: 0.001)
        XCTAssertEqual(wide.height, 134.94, accuracy: 0.01)
        XCTAssertEqual(BubbleImageSize.fitted(width: 1000, height: 4000), CGSize(width: 120, height: 320))
        XCTAssertEqual(BubbleImageSize.fitted(width: 50, height: 50), CGSize(width: 120, height: 120))
        XCTAssertNil(BubbleImageSize.fitted(width: 0, height: 10))
    }
}
```

Run: `cd ios/BijeKit && swift test --filter "AnimatedFramesTests|AnimatedSlotsTests"`
Expected: FAIL (compilation).

- [ ] **Step 2: Les trames**

`ios/BijeKit/Sources/BijeKit/Media/AnimatedFrames.swift` :

```swift
import CoreGraphics
import Foundation
import ImageIO

/// An animated GIF or WebP played by the app (#13), read by ImageIO. One frame is decoded at a time, when the
/// frame to show changes, at the size it is drawn (`maxPixelSize`): a 500-frame GIF never sits in memory.
public final class AnimatedFrames: @unchecked Sendable {
    public let count: Int
    public let delays: [TimeInterval]
    public let duration: TimeInterval
    public let pixelWidth: Int
    public let pixelHeight: Int

    private let source: CGImageSource
    private let maxPixelSize: Int?
    private let lock = NSLock()
    private var cached: (index: Int, image: CGImage)?

    public init?(data: Data, maxPixelSize: Int? = nil) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0, let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = first[kCGImagePropertyPixelWidth] as? Int, let height = first[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        self.source = source
        self.count = count
        self.maxPixelSize = maxPixelSize
        pixelWidth = width
        pixelHeight = height
        delays = (0..<count).map { Self.delay(source, at: $0) }
        duration = delays.reduce(0, +)
    }

    /// Like the browsers: no delay, or one under 11 ms, plays at 100 ms.
    public static func normalizedDelay(_ seconds: Double?) -> TimeInterval {
        guard let seconds, seconds >= 0.011 else { return 0.1 }
        return seconds
    }

    /// The frame shown `elapsed` seconds after the start, looping.
    public func index(at elapsed: TimeInterval) -> Int {
        guard count > 1, duration > 0 else { return 0 }
        var time = elapsed.truncatingRemainder(dividingBy: duration)
        if time < 0 { time += duration }
        for (index, delay) in delays.enumerated() {
            if time < delay { return index }
            time -= delay
        }
        return count - 1
    }

    /// The composed frame `index`, decoded once while it shows.
    public func image(at index: Int) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        if let cached, cached.index == index { return cached.image }
        let image: CGImage?
        if let maxPixelSize {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        if let image { cached = (index, image) }
        return image
    }

    private static func delay(_ source: CGImageSource, at index: Int) -> TimeInterval {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let webp = properties?[kCGImagePropertyWebPDictionary] as? [CFString: Any]
        let raw = (gif?[kCGImagePropertyGIFUnclampedDelayTime] ?? gif?[kCGImagePropertyGIFDelayTime]
            ?? webp?[kCGImagePropertyWebPUnclampedDelayTime] ?? webp?[kCGImagePropertyWebPDelayTime]) as? Double
        return normalizedDelay(raw)
    }
}
```

- [ ] **Step 3: Places et taille**

`ios/BijeKit/Sources/BijeKit/Presentation/AnimatedSlots.swift` :

```swift
import CoreGraphics
import Foundation

/// Which animated bubbles play (#13): at most `limit`, among those on screen, the newest first. The others
/// show their first frame (the JPEG thumbnail) until a place frees up.
public struct AnimatedSlots: Equatable, Sendable {
    public static let limit = 3
    private var visible: [String: Int64] = [:]

    public init() {}

    /// Newer is larger: the server's `seq`, and above every `seq` a send under way, in its local order.
    public static func order(seq: Int64?, localOrder: Int64) -> Int64 {
        seq ?? (Int64.max / 2 + localOrder)
    }

    public mutating func show(_ id: String, order: Int64) { visible[id] = order }

    public mutating func hide(_ id: String) { visible[id] = nil }

    public var playing: Set<String> {
        Set(visible.sorted { $0.value > $1.value }.prefix(Self.limit).map(\.key))
    }
}

/// The bubble of an image whose size the server gave (#13): fitted in 240 × 320, never narrower than 120.
public enum BubbleImageSize {
    public static func fitted(width: Int, height: Int, maxWidth: Double = 240, maxHeight: Double = 320,
                              minWidth: Double = 120) -> CGSize? {
        guard width > 0, height > 0 else { return nil }
        let w = Double(width), h = Double(height)
        let scale = min(1, maxWidth / w, maxHeight / h)
        var size = CGSize(width: w * scale, height: h * scale)
        if size.width < minWidth {
            size = CGSize(width: minWidth, height: min(maxHeight, size.height * minWidth / size.width))
        }
        return size
    }
}
```

- [ ] **Step 4: Lancer les tests**

Run: `cd ios/BijeKit && swift test`
Expected: PASS. (Si le décodage WebP animé par ImageIO échoue sur la machine de build, macOS 14 l'a pourtant depuis macOS 11 : vérifier la donnée base64 avant de toucher au code.)

- [ ] **Step 5: Commit**

```bash
git add ios/BijeKit
git commit -m "feat(ios): animated frames, playback slots and bubble size for GIFs (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 6: iPhone et Mac : bulle animée, badge, 3 à la fois, « Réduire les animations », visionneuse, enregistrer

**Files:**
- Create: `ios/Bije/Design/AnimatedImageView.swift`
- Modify: `ios/Bije/Design/MessageBubble.swift:12-16, 201-203, 264-283` (`playsAnimation`, bulle animée, badge)
- Modify: `ios/Bije/Screens/ConversationView.swift:241, 656-672, 751-780, 1555-1558` (places de lecture, visionneuse, enregistrer)
- Modify: `ios/Bije/Screens/PhotoViewer.swift:7-75` (lecture, nom du fichier)
- Modify: `ios/Bije/Platform/PhotoSaver.swift:11-93` (type du fichier, glisser hors de l'app sur Mac)

**Interfaces:**
- Consumes: `ImageDTO`, `GifText`, `SavedPhoto.fileName(for:timeZone:mime:)` (tâche 1) ; `MessageRow.pendingGifId`, `MediaAuth.gifPreviewURL` (tâche 3) ; `AnimatedFrames`, `AnimatedSlots`, `BubbleImageSize` (tâche 5).
- Produces: `enum AnimatedSource: Hashable { case url(URL), data(Data) }` ; `struct AnimatedImageView<Placeholder: View>: View` (`source`, `playing`, `contentMode`, `maxPixelSize`, `onImageSize`, `placeholder`) ; `struct GifBadge: View` ; `MessageBubble.playsAnimation: Bool` (défaut `false`) ; `PhotoViewer(mediaId:date:image:)` (`image: ImageDTO? = nil`) ; `PhotoSaver.save(mediaId:fileName:mime:baseURL:)` ; `View.photoDrag(mediaId:date:mime:baseURL:)` (`mime: String? = nil`).

- [ ] **Step 1: La vue animée**

`ios/Bije/Design/AnimatedImageView.swift` :

```swift
import BijeKit
import Nuke
import SwiftUI

/// Where an animated image comes from: a URL of the server (through Nuke: the token, the disk cache) or
/// bytes not sent yet.
enum AnimatedSource: Hashable {
    case url(URL)
    case data(Data)
}

/// An animated GIF or WebP (#13) drawn with ImageIO: one frame decoded when it changes, at the drawn size.
/// `playing == false` shows the first frame. Until the bytes are read, `placeholder` (the JPEG thumbnail).
struct AnimatedImageView<Placeholder: View>: View {
    let source: AnimatedSource
    var playing: Bool
    var contentMode: ContentMode = .fit
    /// Longest side decoded, in pixels; nil for the full image (the viewer).
    var maxPixelSize: Int?
    var onImageSize: ((CGSize) -> Void)?
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var frames: AnimatedFrames?
    @State private var start = Date()

    var body: some View {
        Group {
            if let frames {
                TimelineView(.animation(minimumInterval: 0.02, paused: !playing || frames.count < 2)) { context in
                    let index = playing ? frames.index(at: context.date.timeIntervalSince(start)) : 0
                    if let image = frames.image(at: index) {
                        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: contentMode)
                    } else {
                        placeholder()
                    }
                }
            } else {
                placeholder()
            }
        }
        .task(id: source) { await load() }
    }

    private func load() async {
        let data: Data
        switch source {
        case .data(let bytes):
            data = bytes
        case .url(let url):
            guard let loaded = try? await ImagePipeline.shared.data(for: ImageRequest(url: url)).0 else { return }
            data = loaded
        }
        let maxPixelSize = maxPixelSize
        let decoded = await Task.detached(priority: .userInitiated) {
            AnimatedFrames(data: data, maxPixelSize: maxPixelSize)
        }.value
        guard !Task.isCancelled else { return }
        frames = decoded
        start = Date()
        if let decoded { onImageSize?(CGSize(width: decoded.pixelWidth, height: decoded.pixelHeight)) }
    }
}

/// « GIF » in a corner of an animated bubble.
struct GifBadge: View {
    var body: some View {
        Text(GifText.badge)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityHidden(true)
    }
}
```

- [ ] **Step 2: La bulle**

`MessageBubble.swift` : propriété, après `var uploadFraction: Double?` (ligne 12),

```swift
    /// An animated image plays only when the conversation gives it one of its 3 places (#13).
    var playsAnimation = false
```

Action VoiceOver (lignes 201-203) : `Button(message.image?.animated == true ? "Agrandir le GIF" : "Agrandir la photo")`.

`photo` (lignes 264-283) devient :

```swift
    @ViewBuilder private var photo: some View {
        if let image = message.image, image.animated {
            animatedPhoto(image)
        } else {
            stillPhoto
        }
    }

    /// An animated GIF or WebP (#13): its own size, the file playing or the JPEG thumbnail, « GIF » in a corner.
    private func animatedPhoto(_ image: ImageDTO) -> some View {
        let size = BubbleImageSize.fitted(width: image.width, height: image.height) ?? CGSize(width: 200, height: 150)
        let pixels = Int(max(size.width, size.height) * 3)
        return ZStack(alignment: .bottomLeading) {
            if let mediaId = message.mediaId {
                Button { onOpenImage(mediaId) } label: {
                    if playsAnimation, let mediaBaseURL {
                        AnimatedImageView(source: .url(MediaAuth.url(baseURL: mediaBaseURL, mediaId: mediaId, thumbnail: false)),
                                          playing: true, contentMode: .fill, maxPixelSize: pixels) {
                            MediaImage(mediaId: mediaId, contentMode: .fill)
                        }
                    } else {
                        MediaImage(mediaId: mediaId, contentMode: .fill)
                    }
                }
                .buttonStyle(.plain)
                .photoDrag(mediaId: mediaId, date: message.createdAt, mime: image.mime, baseURL: mediaBaseURL)
                .accessibilityLabel(GifText.bubbleLabel)
            } else if let gifId = row.pendingGifId, let mediaBaseURL {
                AnimatedImageView(source: .url(MediaAuth.gifPreviewURL(baseURL: mediaBaseURL, id: gifId)),
                                  playing: playsAnimation, contentMode: .fill, maxPixelSize: pixels) {
                    Theme.Palette.placeholder
                }
            } else if let pendingImage = row.pendingImage {
                AnimatedImageView(source: .data(pendingImage), playing: playsAnimation, contentMode: .fill,
                                  maxPixelSize: pixels) {
                    Theme.Palette.placeholder
                }
                .overlay { if let uploadFraction { ProgressRing(fraction: uploadFraction) } }
            } else {
                Theme.Palette.placeholder
            }
            GifBadge().padding(6)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.thumbnail, style: .continuous))
    }
```

et l'ancien corps de `photo` (le `Group { … }` avec ses `.frame` et `.clipShape`) devient `@ViewBuilder private var stillPhoto: some View`, sans autre changement. Vérifier que `mediaBaseURL` est déjà lu dans `MessageBubble` (`.photoDrag(…, baseURL: mediaBaseURL)` l'utilise) ; sinon ajouter `@Environment(\.mediaBaseURL) private var mediaBaseURL`.

- [ ] **Step 3: La conversation : places, « Réduire les animations », visionneuse**

`ConversationView.swift` : avec les autres `@State` (lignes 87-116),

```swift
    /// The animated bubbles on screen; the 3 newest play (#13).
    @State private var animatedSlots = AnimatedSlots()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
```

Dans `bubble(_:_:)` (lignes 656-672), passer `playsAnimation: !reduceMotion && animatedSlots.playing.contains(row.id),` après `uploadFraction:`, remplacer `onOpenImage:` par

```swift
            onOpenImage: { viewerPhoto = ViewedPhoto(id: $0, date: row.message.createdAt, image: row.message.image) },
```

et ajouter, avant `.bubbleSwipe(…)` :

```swift
        .onAppear { showAnimated(row) }
        .onChange(of: row.message.seq) { showAnimated(row) }
        .onDisappear { animatedSlots.hide(row.id) }
```

avec, près de `bubble(_:_:)` :

```swift
    /// An animated, not deleted image enters the race for the 3 places when it shows (#13).
    private func showAnimated(_ row: MessageRow) {
        guard row.message.image?.animated == true, !row.message.isDeleted else { return }
        animatedSlots.show(row.id, order: AnimatedSlots.order(seq: row.message.seq, localOrder: row.message.localOrder))
    }
```

`ViewedPhoto` (lignes 1555-1558) :

```swift
private struct ViewedPhoto: Identifiable {
    let id: String
    let date: Date?
    /// A GIF plays in the viewer and is saved as is (#13); nil for a photo or an avatar.
    var image: ImageDTO? = nil
}
```

Présentation (ligne 241) : `.coverOrSheet(item: $viewerPhoto) { PhotoViewer(mediaId: $0.id, date: $0.date, image: $0.image) }`.

Menu « Enregistrer » (lignes 751-755 et 772-780) : `save(photo: mediaId, date: message.createdAt, mime: message.image?.mime)` et

```swift
    private func save(photo mediaId: String, date: Date, mime: String?) {
        guard let baseURL = mediaBaseURL else { return }
        let fileName = SavedPhoto.fileName(for: date, mime: mime)
        run(reportingTo: $error) {
            if try await PhotoSaver.save(mediaId: mediaId, fileName: fileName, mime: mime, baseURL: baseURL) == .savedToPhotos {
                photoSaved = true
            }
        }
    }
```

- [ ] **Step 4: Visionneuse, enregistrement, glisser (Mac)**

`PhotoViewer.swift` : propriété `var image: ImageDTO? = nil` après `var date: Date?` ; dans `ZoomableView { … }`, le contenu devient

```swift
            Group {
                if image?.animated == true, let baseURL {
                    // A GIF always plays here, even with « Réduire les animations » (#13).
                    AnimatedImageView(source: .url(MediaAuth.url(baseURL: baseURL, mediaId: mediaId, thumbnail: false)),
                                      playing: true, contentMode: .fit, onImageSize: { imageSize = $0 }) {
                        MediaImage(mediaId: mediaId, thumbnail: true, contentMode: .fit)
                    }
                } else {
                    MediaImage(mediaId: mediaId, thumbnail: false, contentMode: .fit, onImageSize: { imageSize = $0 })
                }
            }
                .photoDrag(mediaId: mediaId, date: date, mime: image?.mime, baseURL: baseURL)
                .environment(\.mediaBaseURL, baseURL)
                .accessibilityLabel(image?.animated == true ? GifText.badge : "Photo")
                .accessibilityIdentifier("photoViewer.photo")
```

et `save()` :

```swift
    private func save() {
        guard let baseURL else { return }
        let fileName = SavedPhoto.fileName(for: date ?? .now, mime: image?.mime)
        run(reportingTo: $error) {
            if try await PhotoSaver.save(mediaId: mediaId, fileName: fileName, mime: image?.mime, baseURL: baseURL) == .savedToPhotos {
                saved = true
            }
        }
    }
```

`PhotoSaver.swift` : `save(mediaId:fileName:baseURL:)` devient `save(mediaId: String, fileName: String, mime: String? = nil, baseURL: URL)`, et sur le Mac `panel.allowedContentTypes = [UTType(mimeType: mime ?? "image/jpeg") ?? .jpeg]` (iPhone : `PHAssetCreationRequest` prend les octets d'origine, GIF ou WebP, tels quels ; rien d'autre ne change). Le glisser hors de l'app (lignes 57-93) devient :

```swift
#if os(macOS)
/// The type a dragged image is exported as: JPEG for a photo, GIF or WebP for an animated image (#13).
protocol DraggedImageKind { static var contentType: UTType { get } }
enum DraggedJPEG: DraggedImageKind { static var contentType: UTType { .jpeg } }
enum DraggedGIF: DraggedImageKind { static var contentType: UTType { .gif } }
enum DraggedWebP: DraggedImageKind { static var contentType: UTType { .webP } }

/// A photo dragged out of the app (Finder, desktop, another app) lands as `Bije-….jpg` (`.gif`, `.webp`).
struct DraggedPhoto<Kind: DraggedImageKind>: Transferable {
    let mediaId: String
    let fileName: String
    let baseURL: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: Kind.contentType) { photo in
            let data = try await PhotoSaver.data(mediaId: photo.mediaId, baseURL: photo.baseURL)
            // One folder per drag: the file keeps its name even when the same photo is dragged twice.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(photo.fileName)
            try data.write(to: file)
            return SentTransferredFile(file)
        }
        .suggestedFileName { $0.fileName }
    }
}
#endif

extension View {
    /// The Mac: the photo can be dragged out of the app, as the file it is. Nothing on the iPhone.
    @ViewBuilder func photoDrag(mediaId: String, date: Date?, mime: String? = nil, baseURL: URL?) -> some View {
        #if os(macOS)
        if let baseURL {
            let name = SavedPhoto.fileName(for: date ?? .now, mime: mime)
            let preview = MediaImage(mediaId: mediaId, contentMode: .fit).frame(maxWidth: 160, maxHeight: 160)
            switch mime {
            case "image/gif": draggable(DraggedPhoto<DraggedGIF>(mediaId: mediaId, fileName: name, baseURL: baseURL)) { preview }
            case "image/webp": draggable(DraggedPhoto<DraggedWebP>(mediaId: mediaId, fileName: name, baseURL: baseURL)) { preview }
            default: draggable(DraggedPhoto<DraggedJPEG>(mediaId: mediaId, fileName: name, baseURL: baseURL)) { preview }
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
```

(le reste de l'extension, `photoSavedBanner`, ne change pas ; `import UniformTypeIdentifiers` en tête du fichier s'il n'y est pas.)

- [ ] **Step 5: Construire les deux apps**

Run:
```bash
cd ios && xcodegen generate
xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGNING_ALLOWED=NO build -quiet
xcodebuild -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build -quiet
cd BijeKit && swift test
```
Expected: les deux builds réussissent, `swift test` PASS. Puis les tests UI existants qui touchent aux photos (ils ne doivent pas bouger) :
`xcodebuild test -project ios/Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/PhotoSourceTests -only-testing:BijeUITests/ImagePasteTests` → PASS.

- [ ] **Step 6: Commit**

```bash
git add ios/Bije
git commit -m "feat(ios): animated GIF bubbles, three at a time, reduce motion, viewer and save (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 7: iPhone et Mac : sélecteur de GIF, logo KLIPY, entrée « GIF », tests UI

**Files:**
- Create: `ios/Bije/Assets.xcassets/PoweredByKlipy.imageset/Contents.json`, `powered-by-klipy-black.svg`, `powered-by-klipy-white.svg` (copies de `docs/brand/klipy/`)
- Create: `ios/Bije/Screens/GifPickerView.swift`
- Modify: `ios/Bije/Screens/ComposerView.swift:5-55, 228-267` (`onChooseGif`, entrée « GIF »)
- Modify: `ios/Bije/Screens/ConversationView.swift:87-116, 1100-1129` (feuille, envoi)
- Modify: `ios/Bije/App/UITestHooks.swift:7-44` (`-BijeUITestGifs`, chargeur de test)
- Create: `ios/BijeUITests/GifPickerTests.swift` (données de test, sans serveur)
- Create: `ios/BijeUITests/GifSendTests.swift` (manuel, serveur local + faux Klipy)
- Modify: `ios/README.md` (section « Test de fumée »)

**Interfaces:**
- Consumes: `GifSearchModel`, `GifLoader` (tâche 4) ; `LiveSession.gifs(query:page:)`, `LiveSession.sendGif(_:in:replyTo:)`, `MediaAuth.gifPreviewURL` (tâche 3) ; `GifText` (tâche 1) ; `AnimatedImageView` (tâche 6).
- Produces: `struct GifPickerView: View` (`init(load: @escaping GifLoader, onPick: @escaping (GifItem) -> Void)`) ; `ComposerView.onChooseGif: (() -> Void)?` ; identifiants d'accessibilité `composer.gif`, `gif.search`, `gif.attribution`, `gif.cell.<id>`, `gif.message`, `gif.close` ; `UITestHooks.gifLoader: GifLoader`.

- [ ] **Step 1: Le logo dans le catalogue d'assets**

```bash
mkdir -p ios/Bije/Assets.xcassets/PoweredByKlipy.imageset
cp docs/brand/klipy/powered-by-klipy-black.svg docs/brand/klipy/powered-by-klipy-white.svg ios/Bije/Assets.xcassets/PoweredByKlipy.imageset/
```

`ios/Bije/Assets.xcassets/PoweredByKlipy.imageset/Contents.json` (même forme que `Logo.imageset`, vectoriel gardé) :

```json
{
  "images" : [
    {
      "filename" : "powered-by-klipy-black.svg",
      "idiom" : "universal"
    },
    {
      "appearances" : [
        {
          "appearance" : "luminosity",
          "value" : "dark"
        }
      ],
      "filename" : "powered-by-klipy-white.svg",
      "idiom" : "universal"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  },
  "properties" : {
    "preserves-vector-representation" : true
  }
}
```

- [ ] **Step 2: Écrire le test UI qui échoue (données de test)**

`ios/BijeUITests/GifPickerTests.swift` :

```swift
import XCTest

/// The GIF picker (#13) on the test data (no server): « GIF » in the « + » menu, the KLIPY field and logo,
/// the errors, and a GIF touched leaves at once with the reply under way, the draft kept.
final class GifPickerTests: XCTestCase {
    private var app: XCUIApplication!

    func testSearchErrorsAndSendKeepingTheDraft() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestGifs"]
        app.launch()
        for label in ["Autoriser", "Allow", "Ne pas autoriser", "Don't Allow"] where app.buttons[label].waitForExistence(timeout: 2) {
            app.buttons[label].tap()
            break
        }
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        require(famille, "conversation list").tap()

        // Reply to the newest message from Tom, then type a draft.
        let bubble = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'bubble-sent'")).firstMatch
        require(bubble, "a bubble").press(forDuration: 0.8)
        app.buttons.matching(identifier: "messageMenu.action").matching(NSPredicate(format: "label == 'Répondre'")).firstMatch.tap()
        require(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Réponse à'")).firstMatch, "reply bar")
        let field = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        field.tap()
        field.typeText("Bonjour")

        app.buttons["composer.photo"].tap()
        require(app.buttons["GIF"], "« GIF » in the « + » menu").tap()
        let search = require(app.textFields["gif.search"], "the picker's field")
        XCTAssertEqual(search.placeholderValue, "Rechercher sur KLIPY")
        XCTAssertEqual(require(app.images["gif.attribution"], "the KLIPY logo").label, "Propulsé par KLIPY")
        require(app.buttons["gif.cell.trend-1"], "the trends")

        search.tap()
        search.typeText("panne")
        XCTAssertEqual(require(app.staticTexts["gif.message"], "error").label, "Recherche de GIF indisponible pour le moment")
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "zzz")
        let empty = app.staticTexts.matching(NSPredicate(format: "identifier == 'gif.message' AND label == 'Aucun GIF trouvé'")).firstMatch
        require(empty, "no result")
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "chat")
        require(app.buttons["gif.cell.chat-1"], "the search's result").tap()

        XCTAssertTrue(app.textFields["gif.search"].waitForNonExistence(timeout: 5), "the sheet closed")
        XCTAssertEqual(field.value as? String, "Bonjour", "the draft stays")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Réponse à'")).firstMatch.exists,
                       "the reply went with the GIF")
        let gif = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'bubble-' AND label CONTAINS ': GIF'")).firstMatch
        require(gif, "the GIF's bubble, waiting (no server)")
    }

    @discardableResult
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            XCTFail("\(what): not found\n\(app.debugDescription)", file: file, line: line)
        }
        return element
    }
}
```

Run: `cd ios && xcodegen generate && xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/GifPickerTests`
Expected: FAIL (« GIF » in the « + » menu: not found).

- [ ] **Step 3: Le chargeur des données de test**

`UITestHooks.swift` : dans l'en-tête (lignes 7-44), ajouter

```swift
///   -BijeUITestGifs (with fixtures): the GIF picker answers from `gifLoader`: two trends, « chat » one GIF,
///     « panne » a network error, anything else nothing.
```

et dans `enum UITestHooks` :

```swift
    static var gifFixtures: Bool { ProcessInfo.processInfo.arguments.contains("-BijeUITestGifs") }
    static let gifLoader: GifLoader = { query, _ in
        switch query {
        case "":
            return GifPage(items: [GifItem(id: "trend-1", title: "Bravo", width: 200, height: 200),
                                   GifItem(id: "trend-2", title: "", width: 220, height: 124)], hasNext: false)
        case "chat":
            return GifPage(items: [GifItem(id: "chat-1", title: "Chat qui danse", width: 220, height: 124)], hasNext: false)
        case "panne":
            throw URLError(.notConnectedToInternet)
        default:
            return GifPage(items: [], hasNext: false)
        }
    }
```

- [ ] **Step 4: La feuille**

`ios/Bije/Screens/GifPickerView.swift` :

```swift
import BijeKit
import SwiftUI

/// The GIF picker (#13): « Rechercher sur KLIPY » with the « Powered by KLIPY » logo beside it, the trends
/// without text, a grid of 2 columns (3 on the Mac) that loads the next page near its end. A GIF touched is
/// handed to `onPick` and the sheet closes.
struct GifPickerView: View {
    let onPick: (GifItem) -> Void
    @State private var model: GifSearchModel
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.mediaBaseURL) private var baseURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    #if os(macOS)
    private static let columnCount = 3
    #else
    private static let columnCount = 2
    #endif

    init(load: @escaping GifLoader, onPick: @escaping (GifItem) -> Void) {
        self.onPick = onPick
        _model = State(initialValue: GifSearchModel(load: load))
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.s) {
                TextField(GifText.searchPlaceholder, text: $text)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .accessibilityIdentifier("gif.search")
                Image("PoweredByKlipy")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 16)
                    .accessibilityLabel(GifText.attribution)
                    .accessibilityIdentifier("gif.attribution")
                    .accessibilityAddTraits(.isImage)
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fermer")
                    .accessibilityIdentifier("gif.close")
            }
            .padding([.horizontal, .top], Theme.Spacing.m)
            content
        }
        .onChange(of: text) { _, value in model.search(value) }
        .task { model.start() }
        .onAppear { focused = true }
        .macSheet(width: 560, height: 620)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading where model.items.isEmpty:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unavailable:
            message(GifText.unavailable)
        case .empty:
            message(GifText.noResults)
        default:
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: Self.columnCount), spacing: 4) {
                    ForEach(model.items) { item in
                        cell(item).onAppear { model.loadMore(after: item) }
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
            }
        }
    }

    private func cell(_ item: GifItem) -> some View {
        Button {
            onPick(item)
            dismiss()
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let baseURL {
                        AnimatedImageView(source: .url(MediaAuth.gifPreviewURL(baseURL: baseURL, id: item.id)),
                                          playing: !reduceMotion, contentMode: .fill, maxPixelSize: 360) {
                            Theme.Palette.placeholder
                        }
                    } else {
                        Theme.Palette.placeholder
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(GifText.cellLabel(item))
        .accessibilityIdentifier("gif.cell.\(item.id)")
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("gif.message")
    }
}
```

- [ ] **Step 5: L'entrée « GIF » et l'envoi**

`ComposerView.swift` : propriété avec les autres actions (lignes 5-55),

```swift
    /// « GIF » in the « + » menu (#13); nil hides it.
    var onChooseGif: (() -> Void)?
```

dans le `Menu` (lignes 230-242), après « Choisir dans la photothèque » :

```swift
            if let onChooseGif {
                Button(GifText.menuItem, systemImage: "sparkles", action: onChooseGif)
                    .accessibilityIdentifier("composer.gif")
            }
```

et le commentaire de `attachButton` cite « GIF » après la photothèque.

`ConversationView.swift` : `@State private var showingGifs = false` avec les autres `@State` ; dans l'appel de `ComposerView(…)` (lignes 1100-1129), `onChooseGif: { showingGifs = true },` après `onAttachFile:` ; avec les autres feuilles (près de la ligne 241) :

```swift
        .sheet(isPresented: $showingGifs) {
            GifPickerView(load: gifLoader, onPick: sendGif)
                .environment(\.mediaBaseURL, mediaBaseURL)
                #if os(iOS)
                .presentationDetents([.medium, .large])
                #endif
        }
```

et près de `sendPhoto(loading:)` :

```swift
    /// The picker's search: the server, or the test data's answers (#13).
    private var gifLoader: GifLoader {
        #if DEBUG
        if UITestHooks.usesFixtures, UITestHooks.gifFixtures { return UITestHooks.gifLoader }
        #endif
        let live = live
        return { query, page in try await live.gifs(query: query, page: page) }
    }

    /// A GIF touched in the picker leaves at once with the reply under way; the draft stays (#13).
    private func sendGif(_ item: GifItem) {
        guard editing == nil, let target = displayedConversationId() else { return }
        let reply = replyTo?.message.id
        do {
            try live.sendGif(item, in: target, replyTo: reply)
        } catch {
            self.error = UserFacingError.message(for: error)
            return
        }
        replyTo = nil
        Haptics.send()
        release(.messageSent)
    }
```

(Si `mediaBaseURL` n'est pas une propriété d'environnement de `ConversationView`, la lire comme dans `save(photo:…)`, qui l'utilise déjà.)

- [ ] **Step 6: Lancer le test UI**

Run: `cd ios && xcodegen generate && xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/GifPickerTests`
Expected: PASS.

- [ ] **Step 7: Le parcours contre le faux Klipy (manuel, local)**

`ios/BijeUITests/GifSendTests.swift` :

```swift
import XCTest

/// MANUAL, LOCAL ONLY (#13). Register → new group with ia → « + » → « GIF » → the first trend → the GIF is
/// acknowledged by the server. Needs the server on this Mac with the fake Klipy (ios/README.md), then
///   TEST_RUNNER_BIJE_UITEST_INVITE=<link or code> xcodebuild test … -only-testing:BijeUITests/GifSendTests
/// Without the variable the test is skipped.
final class GifSendTests: XCTestCase {
    private var app: XCUIApplication!

    func testPickAndSendAgainstTheFakeKlipy() throws {
        guard let invite = ProcessInfo.processInfo.environment["BIJE_UITEST_INVITE"], !invite.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_BIJE_UITEST_INVITE to a fresh invite (see ios/README.md).")
        }
        continueAfterFailure = false
        let suffix = String(Int(Date().timeIntervalSince1970) % 1_000_000)
        app = XCUIApplication()
        app.launchArguments = ["-BijeResetState"]
        app.launch()

        type(invite, into: require(app.textFields["onboarding.invite"], "onboarding shown"))
        type("Gif\(suffix)", into: app.textFields["onboarding.name"])
        type("correct horse", into: app.secureTextFields["onboarding.password"])
        app.buttons["onboarding.submit"].tap()
        let newConversation = require(app.buttons["list.new"], "registered", timeout: 15)
        for label in ["Plus tard", "Not Now"] where app.buttons[label].waitForExistence(timeout: 3) {
            app.buttons[label].tap()
            break
        }
        newConversation.tap()
        let groupKind = app.buttons["Groupe"]
        if !groupKind.waitForExistence(timeout: 3) { newConversation.tap() }
        require(groupKind, "new conversation sheet").tap()
        type("Gif \(suffix)", into: require(app.textFields["new.title"], "group title field"))
        require(app.buttons["new.user.ia"], "directory loaded").tap()
        app.buttons["new.create"].tap()

        require(app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch, "conversation", timeout: 15)
        app.buttons["composer.photo"].tap()
        require(app.buttons["GIF"], "« GIF » in the menu").tap()
        require(app.buttons["gif.cell.chat-qui-danse-7Hx2"], "the fake Klipy's trends", timeout: 15).tap()
        let sent = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'bubble-sent' AND label CONTAINS ': GIF'")).firstMatch
        require(sent, "the GIF acknowledged by the server", timeout: 20)
    }

    @discardableResult
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            XCTFail("\(what): not found\n\(app.debugDescription)", file: file, line: line)
        }
        return element
    }

    private func type(_ text: String, into element: XCUIElement) {
        element.tap()
        element.typeText(text)
    }
}
```

`ios/README.md`, à la fin de la section « Test de fumée » :

```markdown
`GifSendTests` (#13) envoie un GIF depuis le sélecteur, contre le faux Klipy du web (`web/e2e/fake-klipy.mjs`) :

    # terminal 1 : le faux Klipy
    node web/e2e/fake-klipy.mjs 8397

    # terminal 2 : le serveur sur la base de test, branché sur le faux Klipy
    cd server && DATABASE_URL=postgres://localhost/bijsender_smoke AI_PROVIDER=none KLIPY_API_KEY=test \
      KLIPY_API_URL=http://127.0.0.1:8397/api/v1 KLIPY_FILE_HOST=127.0.0.1 KLIPY_ALLOW_PRIVATE=true cargo run

puis une invitation (terminal 3 du test de fumée) et
`TEST_RUNNER_BIJE_UITEST_INVITE=<lien> … -only-testing:BijeUITests/GifSendTests`. Sans la variable, le test est ignoré.
```

Run (après la tâche 10, qui crée `fake-klipy.mjs`) : les trois terminaux ci-dessus, puis
`TEST_RUNNER_BIJE_UITEST_INVITE=<lien> xcodebuild test -project ios/Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/GifSendTests`
Expected: PASS. Sans la variable : test ignoré (« skipped »).

- [ ] **Step 8: Tout l'iOS et le Mac**

Run:
```bash
cd ios/BijeKit && swift test
cd .. && xcodegen generate
xcodebuild -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build -quiet
xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests
```
Expected: PASS (les tests manuels sans variable sont ignorés). Essai à la main sur Mac (`open` de l'app construite, contre un serveur local avec le faux Klipy) : la feuille fait 3 colonnes, le logo est noir en clair et blanc en sombre, Échap ferme la feuille, une GIF glissée hors de l'app arrive en `.webp`.

- [ ] **Step 9: Commit**

```bash
git add ios
git commit -m "feat(ios): GIF picker with Klipy attribution, « GIF » in the « + » menu (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 8: Web : types, textes, octets animés, recherche, file d'envoi

**Files:**
- Modify: `web/src/lib/api/types.ts:82-174` (`MessageImage`, `Message.image`, `GifItem`, `GifPage`)
- Modify: `web/src/lib/api/client.ts:25-79` (`signal`, `gifsTrending`, `gifsSearch`, `uploadGif`)
- Modify: `web/src/lib/api/fixtures.test.ts`
- Modify: `web/src/lib/logic/text.ts:30-42`, `text.test.ts:19-26`, `alert.ts:27-70`, `alert.test.ts:35`, `menu.ts:42-48`, `menu.test.ts`
- Create: `web/src/lib/logic/animated.ts`, `web/src/lib/logic/animated.test.ts`
- Create: `web/src/lib/logic/gifSearch.ts`, `web/src/lib/logic/gifSearch.test.ts`
- Modify: `web/src/lib/outbox/outbox.ts:11-138`, `web/src/lib/outbox/outbox.test.ts`
- Modify: `web/src/lib/session.svelte.ts:130-140`
- Modify: `web/src/ui/rows.ts:55-60`, `web/src/ui/Bubble.svelte:144`, `web/src/ui/ConversationView.svelte:428-436` (appels de `previewText`)

**Interfaces:**
- Consumes: les exemples du contrat (tâche 1), `contract/cases/animated_images.json` (tâche 2).
- Produces: `MessageImage { mime: string; width: number; height: number; animated: boolean }` ; `Message.image?: MessageImage | null` ; `GifItem { id: string; title: string; width: number; height: number }` ; `GifPage { items: GifItem[]; has_next: boolean }` ; `Api.gifsTrending(page: number, signal?: AbortSignal): Promise<GifPage>` ; `Api.gifsSearch(query: string, page: number, signal?: AbortSignal): Promise<GifPage>` ; `Api.uploadGif(gifId: string): Promise<Upload>` ; `previewText(kind, body, deleted, voiceMs?, fileName?, animated?: boolean)` ; `savedPhotoName(date: Date, mime?: string | null)` ; `animated.ts` : `AnimatedInfo`, `sniffAnimated(bytes: Uint8Array): AnimatedInfo | null`, `MAX_ANIMATED_BYTES`, `MAX_ANIMATED_SIDE`, `animatedProblem(size: number, info: AnimatedInfo): string | null`, `ANIMATED_LIMIT`, `animatedOrder(seq: number | null, createdAt: string): number`, `playingAnimated(visible: { id: string; order: number }[], limit?: number): Set<string>`, `bubbleImageSize(width: number, height: number): { width: number; height: number } | null`, `GIF_TEXT` ; `gifSearch.ts` : `GifLoader`, `GifPhase`, `GifSearchState`, `normalizeGifQuery`, `gifCellLabel`, `class GifSearch` (`start()`, `search(text)`, `loadMore(item)`, `stop()`) ; `OutboxItem.gif_id?: string | null`, `OutboxItem.image?: MessageImage | null`, `Outbox.sendAnimated(conversationId, blob, info, caption, replyTo)`, `Outbox.sendGif(conversationId, gif, replyTo)` ; `OutboxApi.uploadGif(gifId: string): Promise<Upload>` ; `Session.sendAnimated(…)`, `Session.sendGif(…)`, `Session.gifs(query: string, page: number, signal: AbortSignal): Promise<GifPage>`.

- [ ] **Step 1: Écrire les tests qui échouent**

`web/src/lib/logic/animated.test.ts` :

```ts
import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { animatedOrder, animatedProblem, bubbleImageSize, GIF_TEXT, playingAnimated, sniffAnimated } from './animated'

// Shared with the other clients: contract/cases/animated_images.json.
const cases: { name: string; base64: string; animated: { mime: string; width: number; height: number } | null }[] =
  JSON.parse(readFileSync(new URL('../../../../contract/cases/animated_images.json', import.meta.url), 'utf8')).cases

describe('sniffAnimated', () => {
  it('follows the shared cases', () => {
    expect(cases).toHaveLength(9)
    for (const c of cases) expect(sniffAnimated(new Uint8Array(Buffer.from(c.base64, 'base64'))), c.name).toEqual(c.animated)
  })
})

describe('animatedProblem', () => {
  it('says what the server would refuse, before sending', () => {
    const info = { mime: 'image/gif' as const, width: 1024, height: 300 }
    expect(animatedProblem(15_000_000, info)).toBeNull()
    expect(animatedProblem(15_000_001, info)).toBe('Ce GIF est trop lourd (15 Mo au plus)')
    expect(animatedProblem(10, { ...info, height: 1025 })).toBe('Ce GIF est trop grand (1 024 px de côté au plus)')
  })
})

describe('playingAnimated', () => {
  it('plays the three newest on screen, a send under way first', () => {
    const visible = [1, 2, 3, 4, 5].map((seq) => ({ id: `m${seq}`, order: animatedOrder(seq, '') }))
    expect(playingAnimated(visible)).toEqual(new Set(['m5', 'm4', 'm3']))
    const pending = { id: 'p', order: animatedOrder(null, '2026-10-15T10:00:00Z') }
    expect(playingAnimated([...visible.slice(0, 4), pending])).toEqual(new Set(['p', 'm4', 'm3']))
  })
})

describe('bubbleImageSize', () => {
  it('fits in 240 × 320, never narrower than 120', () => {
    expect(bubbleImageSize(220, 124)).toEqual({ width: 220, height: 124 })
    expect(bubbleImageSize(498, 280)).toEqual({ width: 240, height: 135 })
    expect(bubbleImageSize(1000, 4000)).toEqual({ width: 120, height: 320 })
    expect(bubbleImageSize(50, 50)).toEqual({ width: 120, height: 120 })
    expect(bubbleImageSize(0, 10)).toBeNull()
  })
})

describe('GIF_TEXT', () => {
  it('names KLIPY in capitals', () => {
    expect(GIF_TEXT.placeholder).toBe('Rechercher sur KLIPY')
    expect(GIF_TEXT.attribution).toBe('Propulsé par KLIPY')
    expect(GIF_TEXT.unavailable).toBe('Recherche de GIF indisponible pour le moment')
    expect(GIF_TEXT.noResults).toBe('Aucun GIF trouvé')
    expect(GIF_TEXT.bubble).toBe('GIF, toucher pour agrandir')
  })
})
```

`web/src/lib/logic/gifSearch.test.ts` :

```ts
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { GifPage } from '../api/types'
import { gifCellLabel, GifSearch, type GifSearchState, normalizeGifQuery } from './gifSearch'

const page = (ids: string[], has_next = false): GifPage => ({ items: ids.map((id) => ({ id, title: id, width: 1, height: 1 })), has_next })

describe('GifSearch', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => vi.useRealTimers())

  it('shows the trends at once, then searches 400 ms after the last key', async () => {
    const calls: string[] = []
    let state!: GifSearchState
    const search = new GifSearch(async (q, p) => { calls.push(`${q}:${p}`); return page([q || 'trend']) }, (s) => (state = s))
    search.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(state.items.map((g) => g.id)).toEqual(['trend'])
    search.search('c')
    search.search('ch')
    search.search('  chat ')
    expect(state.phase).toBe('loading')
    await vi.advanceTimersByTimeAsync(399)
    expect(calls).toEqual([':1'])
    await vi.advanceTimersByTimeAsync(1)
    expect(calls).toEqual([':1', 'chat:1'])
    expect(state.items.map((g) => g.id)).toEqual(['chat'])
    search.search('chat ')
    await vi.advanceTimersByTimeAsync(500)
    expect(calls).toHaveLength(2)
    search.search('')
    await vi.advanceTimersByTimeAsync(400)
    expect(state.items.map((g) => g.id)).toEqual(['trend'])
  })

  it('cancels the request under way, and an outdated answer never wins', async () => {
    const signals: AbortSignal[] = []
    const answers: ((p: GifPage) => void)[] = []
    let state!: GifSearchState
    const search = new GifSearch((_q, _p, signal) => { signals.push(signal); return new Promise((resolve) => answers.push(resolve)) }, (s) => (state = s))
    search.search('lent')
    await vi.advanceTimersByTimeAsync(400)
    search.search('vite')
    expect(signals[0].aborted).toBe(true)
    await vi.advanceTimersByTimeAsync(400)
    answers[1](page(['vite']))
    await vi.advanceTimersByTimeAsync(0)
    answers[0](page(['lent']))
    await vi.advanceTimersByTimeAsync(0)
    expect(state.items.map((g) => g.id)).toEqual(['vite'])
  })

  it('says empty or unavailable', async () => {
    let state!: GifSearchState
    const search = new GifSearch(async (q) => { if (q === 'panne') throw new Error('503'); return page([]) }, (s) => (state = s))
    search.search('rien')
    await vi.advanceTimersByTimeAsync(400)
    expect(state.phase).toBe('empty')
    search.search('panne')
    await vi.advanceTimersByTimeAsync(400)
    expect(state.phase).toBe('unavailable')
    expect(state.items).toEqual([])
  })

  it('loads the next page near the end, one at a time, and keeps the list when it fails', async () => {
    const calls: number[] = []
    let state!: GifSearchState
    const search = new GifSearch(async (_q, p) => {
      calls.push(p)
      if (p === 3) throw new Error('offline')
      return page(Array.from({ length: 24 }, (_, i) => `p${p}-${i}`), true)
    }, (s) => (state = s))
    search.start()
    await vi.advanceTimersByTimeAsync(0)
    search.loadMore(state.items[10])
    search.loadMore(state.items[20])
    search.loadMore(state.items[21])
    await vi.advanceTimersByTimeAsync(0)
    expect(calls).toEqual([1, 2])
    expect(state.items).toHaveLength(48)
    search.loadMore(state.items[47])
    await vi.advanceTimersByTimeAsync(0)
    expect(state.items).toHaveLength(48)
    expect(state.hasNext).toBe(false)
    expect(state.phase).toBe('results')
  })
})

describe('normalizeGifQuery and gifCellLabel', () => {
  it('trims to 100 characters, and labels a cell with its title or « GIF »', () => {
    expect(normalizeGifQuery('  chat  ')).toBe('chat')
    expect(normalizeGifQuery('é'.repeat(120))).toBe('é'.repeat(100))
    expect(gifCellLabel({ id: 'a', title: ' ', width: 1, height: 1 })).toBe('GIF')
    expect(gifCellLabel({ id: 'a', title: 'Bravo', width: 1, height: 1 })).toBe('Bravo')
  })
})
```

Dans `fixtures.test.ts`, après les exemples de fichiers (ligne 60) :

```ts
    // GIF fixtures (#13).
    const gif = read<Message>('gif_message')
    expect(gif.kind).toBe('image')
    expect(gif.image).toEqual({ mime: 'image/webp', width: 498, height: 280, animated: true })
    const gifUpload = read<Upload>('upload_gif')
    expect(gifUpload.id).toBe(gif.media_id)
    expect(gifUpload.mime).toBe('image/webp')
    const gifs = read<GifPage>('gif_search')
    expect(gifs.has_next).toBe(true)
    expect(gifs.items[0]).toEqual({ id: 'chat-qui-danse-7Hx2', title: 'Chat qui danse', width: 220, height: 124 })
    expect(read<Message>('message').image ?? null).toBeNull()
```

(ajouter `GifPage` à l'import des types en tête du fichier.)

Dans `text.test.ts`, dans `previewText` :

```ts
    expect(previewText('image', 'Trop drôle', false, null, null, true)).toBe('GIF')
    expect(previewText('image', '', true, null, null, true)).toBe('Message supprimé')
```

Dans `alert.test.ts`, après la ligne 35 :

```ts
    expect(content(message({ kind: 'image', image: { mime: 'image/gif', width: 1, height: 1, animated: true } }), direct)?.body).toBe('GIF')
```

(si l'aide `message(…)` du fichier n'accepte pas `image`, l'ajouter à son type de paramètres.)

Dans `menu.test.ts` :

```ts
  it('names a saved GIF after its type', () => {
    const date = new Date(2026, 9, 12, 16, 30, 5)
    expect(savedPhotoName(date, 'image/gif')).toBe('Bije-2026-10-12-163005.gif')
    expect(savedPhotoName(date, 'image/webp')).toBe('Bije-2026-10-12-163005.webp')
    expect(savedPhotoName(date, null)).toBe('Bije-2026-10-12-163005.jpg')
  })
```

Dans `outbox.test.ts` : `fakeApi` gagne `gifUploads: string[]` et la méthode

```ts
    async uploadGif(gifId: string) {
      gifUploads.push(gifId)
      if (gifId === 'inconnu') throw new ApiError(404, 'not_found', 'unknown gif')
      return { id: 'media-gif', width: 498, height: 280, size: 1, mime: 'image/webp' }
    },
```

(retournée avec les autres : `return { api, calls, uploads: () => uploads, purposes, names, gifUploads }`), puis :

```ts
  it('a GIF of the panel is uploaded by its id, once, with the reply', async () => {
    const { api, calls, uploads, gifUploads } = fakeApi([offline()])
    const outbox = new Outbox(api, () => {})
    await outbox.sendGif('g', { id: 'chat-qui-danse-7Hx2', title: 'Chat', width: 220, height: 124 }, 'm0')
    expect(outbox.items[0].image).toEqual({ mime: 'image/webp', width: 220, height: 124, animated: true })
    expect(outbox.items[0].gif_id).toBe('chat-qui-danse-7Hx2')
    await outbox.flush()
    expect(gifUploads).toEqual(['chat-qui-danse-7Hx2'])
    expect(uploads()).toBe(0)
    expect(calls.map((c) => [c.kind, c.media_id, c.body, c.reply_to_id])).toEqual([
      ['image', 'media-gif', '', 'm0'],
      ['image', 'media-gif', '', 'm0'],
    ])
  })

  it('an unknown GIF fails for good', async () => {
    const { api } = fakeApi()
    const outbox = new Outbox(api, () => {})
    await outbox.sendGif('g', { id: 'inconnu', title: '', width: 1, height: 1 }, null)
    expect(outbox.items[0].status).toBe('failed')
  })

  it('an own animated GIF is uploaded as is, with its image', async () => {
    const { api, purposes, calls } = fakeApi()
    const outbox = new Outbox(api, () => {})
    const blob = new Blob([new Uint8Array([0x47, 0x49, 0x46])], { type: 'image/gif' })
    await outbox.sendAnimated('g', blob, { mime: 'image/gif', width: 4, height: 4 }, ' Danse ', null)
    expect(purposes).toEqual(['message'])
    expect(calls.map((c) => [c.kind, c.media_id, c.body])).toEqual([['image', 'media-1', 'Danse']])
    expect(outbox.items).toHaveLength(0)
  })
```

Run: `cd web && npm test`
Expected: FAIL (modules `animated`, `gifSearch` introuvables, `sendGif` inconnu).

- [ ] **Step 2: Types et client**

`types.ts`, après `MessageFile` :

```ts
/** The picture of an image message (#13): stored type, size, and whether it moves (GIF or WebP kept as is). */
export interface MessageImage {
  mime: string
  width: number
  height: number
  animated: boolean
}

/** One result of `GET /gifs/trending` or `/gifs/search` (#13). */
export interface GifItem {
  id: string
  title: string
  width: number
  height: number
}

export interface GifPage {
  items: GifItem[]
  has_next: boolean
}
```

et dans `Message`, après `file?` :

```ts
  /** Image messages only (#13), null once deleted; absent from older servers (a still photo then). */
  image?: MessageImage | null
```

`client.ts` : `request` gagne un dernier paramètre `signal?: AbortSignal`, passé à `this.fetcher(path, { method, headers, body: payload, credentials: 'same-origin', signal })`. Après `upload` :

```ts
  /** The GIF panel (#13): the trends, or a search (text already trimmed, at most 100 characters). */
  gifsTrending(page: number, signal?: AbortSignal) {
    return this.request<GifPage>('GET', `/gifs/trending?page=${page}`, undefined, false, signal)
  }
  gifsSearch(query: string, page: number, signal?: AbortSignal) {
    return this.request<GifPage>('GET', `/gifs/search?q=${encodeURIComponent(query)}&page=${page}`, undefined, false, signal)
  }
  /** A GIF of the panel: the server fetches it from Klipy by id (`purpose=gif`, no file part). */
  uploadGif(gifId: string) {
    const form = new FormData()
    form.append('purpose', 'gif')
    form.append('gif_id', gifId)
    return this.request<Upload>('POST', '/media', form)
  }
```

(`GifPage` à l'import de `./types`.)

- [ ] **Step 3: Logique**

`web/src/lib/logic/animated.ts` :

```ts
// Own GIFs and WebPs (#13): an animated one (2 complete frames at least) leaves as is, a still one becomes a
// JPEG. The same walk as BijeKit and Android, pinned by contract/cases/animated_images.json. Also: which
// animated bubbles play (3 at most, the newest on screen) and their size.

export interface AnimatedInfo {
  mime: 'image/gif' | 'image/webp'
  width: number
  height: number
}

export const MAX_ANIMATED_BYTES = 15_000_000
export const MAX_ANIMATED_SIDE = 1024
export const ANIMATED_LIMIT = 3

export const GIF_TEXT = {
  menu: 'GIF',
  badge: 'GIF',
  preview: 'GIF',
  placeholder: 'Rechercher sur KLIPY',
  attribution: 'Propulsé par KLIPY',
  unavailable: 'Recherche de GIF indisponible pour le moment',
  noResults: 'Aucun GIF trouvé',
  tooLarge: 'Ce GIF est trop lourd (15 Mo au plus)',
  tooWide: 'Ce GIF est trop grand (1 024 px de côté au plus)',
  bubble: 'GIF, toucher pour agrandir',
} as const

export function sniffAnimated(bytes: Uint8Array): AnimatedInfo | null {
  return gif(bytes) ?? webp(bytes)
}

export function animatedProblem(size: number, info: AnimatedInfo): string | null {
  if (size > MAX_ANIMATED_BYTES) return GIF_TEXT.tooLarge
  if (Math.max(info.width, info.height) > MAX_ANIMATED_SIDE) return GIF_TEXT.tooWide
  return null
}

/** Newer is larger: the server's seq, and above any seq a send under way, by its date. */
export function animatedOrder(seq: number | null, createdAt: string): number {
  return seq ?? 1e15 + (Date.parse(createdAt) || 0)
}

export function playingAnimated(visible: { id: string; order: number }[], limit = ANIMATED_LIMIT): Set<string> {
  return new Set([...visible].sort((a, b) => b.order - a.order).slice(0, limit).map((v) => v.id))
}

/** The bubble of an image whose size the server gave: fitted in 240 × 320 px, never narrower than 120. */
export function bubbleImageSize(width: number, height: number, maxWidth = 240, maxHeight = 320, minWidth = 120): { width: number; height: number } | null {
  if (width <= 0 || height <= 0) return null
  const scale = Math.min(1, maxWidth / width, maxHeight / height)
  let w = width * scale
  let h = height * scale
  if (w < minWidth) {
    h = Math.min(maxHeight, (h * minWidth) / w)
    w = minWidth
  }
  return { width: Math.round(w), height: Math.round(h) }
}

const ascii = (b: Uint8Array, from: number, text: string) => [...text].every((c, i) => b[from + i] === c.charCodeAt(0))

function gif(b: Uint8Array): AnimatedInfo | null {
  if (b.length < 13 || !(ascii(b, 0, 'GIF87a') || ascii(b, 0, 'GIF89a'))) return null
  const width = b[6] | (b[7] << 8)
  const height = b[8] | (b[9] << 8)
  let p = 13
  if (b[10] & 0x80) p += 3 << ((b[10] & 7) + 1)
  let frames = 0
  const skipSubBlocks = (): boolean => {
    while (p < b.length) {
      const n = b[p]
      p += 1
      if (n === 0) return true
      p += n
    }
    return false
  }
  while (p < b.length) {
    const code = b[p]
    if (code === 0x3b) return null
    if (code === 0x21) {
      p += 2
      if (!skipSubBlocks()) return null
    } else if (code === 0x2c) {
      if (p + 10 > b.length) return null
      const packed = b[p + 9]
      p += 10
      if (packed & 0x80) p += 3 << ((packed & 7) + 1)
      p += 1
      if (!skipSubBlocks()) return null
      frames += 1
      if (frames >= 2) return { mime: 'image/gif', width, height }
    } else {
      return null
    }
  }
  return null
}

function webp(b: Uint8Array): AnimatedInfo | null {
  if (b.length < 12 || !ascii(b, 0, 'RIFF') || !ascii(b, 8, 'WEBP')) return null
  const u32 = (i: number) => (b[i] | (b[i + 1] << 8) | (b[i + 2] << 16)) + b[i + 3] * 0x1000000
  const u24 = (i: number) => b[i] | (b[i + 1] << 8) | (b[i + 2] << 16)
  let p = 12
  let size: { width: number; height: number } | null = null
  let frames = 0
  while (p + 8 <= b.length) {
    const fourcc = String.fromCharCode(b[p], b[p + 1], b[p + 2], b[p + 3])
    const length = u32(p + 4)
    const start = p + 8
    if (start + length > b.length) break
    if (fourcc === 'VP8X' && length >= 10) size = { width: 1 + u24(start + 4), height: 1 + u24(start + 7) }
    if (fourcc === 'ANMF') frames += 1
    p = start + length + (length & 1)
  }
  return size && frames >= 2 ? { mime: 'image/webp', ...size } : null
}
```

`web/src/lib/logic/gifSearch.ts` :

```ts
// The GIF panel's search (#13): the trends without text; a search 400 ms after the last key; any newer
// request aborts the one under way and an outdated answer is dropped; pages follow near the grid's end.
import type { GifItem, GifPage } from '../api/types'
import { GIF_TEXT } from './animated'

export const GIF_DEBOUNCE_MS = 400
export const GIF_LAST_PAGE = 20
export const GIF_PREFETCH = 6
export const GIF_QUERY_MAX = 100

export type GifLoader = (query: string, page: number, signal: AbortSignal) => Promise<GifPage>
export type GifPhase = 'loading' | 'results' | 'empty' | 'unavailable'
export interface GifSearchState {
  query: string
  items: GifItem[]
  phase: GifPhase
  hasNext: boolean
}

/** Trimmed, at most 100 characters (the server's limit). */
export function normalizeGifQuery(text: string): string {
  return [...text.trim()].slice(0, GIF_QUERY_MAX).join('')
}

export function gifCellLabel(gif: GifItem): string {
  return gif.title.trim() || GIF_TEXT.badge
}

export class GifSearch {
  state: GifSearchState = { query: '', items: [], phase: 'loading', hasNext: false }
  private page = 0
  private generation = 0
  private timer: ReturnType<typeof setTimeout> | null = null
  private controller: AbortController | null = null
  private loadingMore = false

  constructor(private load: GifLoader, private onChange: (state: GifSearchState) => void, private debounceMs = GIF_DEBOUNCE_MS) {}

  /** The trends, at once (the panel just opened). */
  start(): void {
    this.restart('', false)
  }

  search(text: string): void {
    const query = normalizeGifQuery(text)
    if (query === this.state.query) return
    this.restart(query, true)
  }

  loadMore(item: GifItem): void {
    const index = this.state.items.findIndex((g) => g.id === item.id)
    if (!this.state.hasNext || this.loadingMore || this.page >= GIF_LAST_PAGE || index < this.state.items.length - GIF_PREFETCH) return
    this.loadingMore = true
    const mine = this.generation
    const next = this.page + 1
    const controller = new AbortController()
    this.controller = controller
    this.load(this.state.query, next, controller.signal).then(
      (more) => {
        if (mine !== this.generation) return
        this.loadingMore = false
        this.page = next
        const known = new Set(this.state.items.map((g) => g.id))
        this.set({ items: [...this.state.items, ...more.items.filter((g) => !known.has(g.id))], hasNext: more.has_next })
      },
      () => {
        if (mine !== this.generation) return
        this.loadingMore = false
        this.set({ hasNext: false })
      },
    )
  }

  /** The panel closed: nothing more arrives. */
  stop(): void {
    this.generation += 1
    if (this.timer) clearTimeout(this.timer)
    this.controller?.abort()
  }

  private set(patch: Partial<GifSearchState>): void {
    this.state = { ...this.state, ...patch }
    this.onChange(this.state)
  }

  private restart(query: string, wait: boolean): void {
    this.stop()
    this.loadingMore = false
    this.set({ query, phase: 'loading' })
    const mine = this.generation
    const go = () => {
      this.timer = null
      const controller = new AbortController()
      this.controller = controller
      this.load(query, 1, controller.signal).then(
        (first) => {
          if (mine !== this.generation) return
          this.page = 1
          this.set({ items: first.items, hasNext: first.has_next, phase: first.items.length ? 'results' : 'empty' })
        },
        () => {
          if (mine !== this.generation) return
          this.set({ items: [], hasNext: false, phase: 'unavailable' })
        },
      )
    }
    if (wait) this.timer = setTimeout(go, this.debounceMs)
    else go()
  }
}
```

`text.ts:34-41` :

```ts
export function previewText(kind: string, body: string, deleted: boolean, voiceMs?: number | null, fileName?: string | null, animated?: boolean): string {
  if (deleted) return 'Message supprimé'
  if (kind === 'system') return body
  if (kind === 'voice') return voicePreview(voiceMs)
  if (kind === 'file') return filePreview(fileName)
  // An animated image is « GIF », its caption ignored, like the push (#13).
  if (kind === 'image' && animated) return 'GIF'
  const plain = parseMarkdown(body).plainText
  if (kind === 'image') return plain === '' ? '📷 Photo' : `📷 ${plain}`
  return plain
}
```

Appels : `rows.ts:55` ajoute `, pending.image?.animated` ; `rows.ts:60` `, last.image?.animated` ; `Bubble.svelte:144` `, original.image?.animated` ; `ConversationView.svelte:435` `, reply.image?.animated` ; `ConversationView.svelte:430` `, editing.image?.animated`.

`alert.ts` : le type du paramètre `message` gagne `image?: { animated: boolean } | null`, et ligne 62-63 :

```ts
  if (message.kind === 'image') {
    body = message.image?.animated ? 'GIF' : '📷 Photo'
```

`menu.ts:42-48` :

```ts
/** `Bije-2026-10-12-163005.jpg` (`.gif`, `.webp` for an animated image, #13): the name of a saved photo,
 * after the message's date in local time (the moment of saving for a profile photo). The bytes are those
 * of `GET /media/{id}`, as stored. */
export function savedPhotoName(date: Date, mime?: string | null): string {
  const two = (n: number) => String(n).padStart(2, '0')
  const day = `${date.getFullYear()}-${two(date.getMonth() + 1)}-${two(date.getDate())}`
  const ext = mime === 'image/gif' ? 'gif' : mime === 'image/webp' ? 'webp' : 'jpg'
  return `Bije-${day}-${two(date.getHours())}${two(date.getMinutes())}${two(date.getSeconds())}.${ext}`
}
```

- [ ] **Step 4: File d'envoi et session**

`outbox.ts` : `OutboxApi` gagne `uploadGif(gifId: string): Promise<Upload>` ; `OutboxItem` gagne

```ts
  /** A GIF of the panel (#13), uploaded by its Klipy id; its preview shows meanwhile. */
  gif_id?: string | null
  /** The pending bubble's size and `animated` (#13): an own GIF or one of the panel. */
  image?: MessageImage | null
```

(`MessageImage`, `GifItem` à l'import des types), et après `sendPhoto` :

```ts
  /** An own animated GIF or WebP (#13), uploaded as is like a photo. */
  sendAnimated(conversationId: Uuid, bytes: Blob, info: { mime: string; width: number; height: number }, caption: string, replyTo: Uuid | null): Promise<void> {
    this.enqueue({ conversation_id: conversationId, kind: 'image', body: caption.trim(), reply_to_id: replyTo, jpeg: bytes, audio: null, duration_ms: null, attachment: null, file: null,
      image: { mime: info.mime, width: info.width, height: info.height, animated: true } })
    return this.flush()
  }

  /** A GIF touched in the panel (#13): no bytes, no caption. */
  sendGif(conversationId: Uuid, gif: GifItem, replyTo: Uuid | null): Promise<void> {
    this.enqueue({ conversation_id: conversationId, kind: 'image', body: '', reply_to_id: replyTo, jpeg: null, audio: null, duration_ms: null, attachment: null, file: null,
      gif_id: gif.id, image: { mime: 'image/webp', width: gif.width, height: gif.height, animated: true } })
    return this.flush()
  }
```

et dans `drain()` (lignes 112-115) :

```ts
        if (item.kind === 'image' && !mediaId) {
          mediaId = (item.gif_id ? await this.api.uploadGif(item.gif_id) : await this.api.upload(item.jpeg!)).id
          this.replace(item.client_id, { media_id: mediaId, jpeg: null })
        }
```

`session.svelte.ts`, après `sendPhoto` (ligne 132) :

```ts
  sendAnimated(conversationId: Uuid, bytes: Blob, info: { mime: string; width: number; height: number }, caption: string, replyTo: Uuid | null): void {
    void this.outboxQueue.sendAnimated(conversationId, bytes, info, caption, replyTo)
  }

  sendGif(conversationId: Uuid, gif: GifItem, replyTo: Uuid | null): void {
    void this.outboxQueue.sendGif(conversationId, gif, replyTo)
  }

  /** The GIF panel's pages: the trends without text (#13). */
  gifs(query: string, page: number, signal: AbortSignal): Promise<GifPage> {
    return query === '' ? this.api.gifsTrending(page, signal) : this.api.gifsSearch(query, page, signal)
  }
```

(`api` est le nom du client dans la session ; s'il diffère, prendre celui que `new Outbox(api, …)` reçoit à la ligne 65.)

- [ ] **Step 5: Lancer les tests**

Run: `cd web && npm test && npm run check`
Expected: PASS (et aucune erreur de types).

- [ ] **Step 6: Commit**

```bash
git add web/src
git commit -m "feat(web): GIF model, previews, animated sniffing, search and outbox (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 9: Web : bulle animée, panneau GIF, logo KLIPY, envoi de ses GIF

**Files:**
- Create: `web/src/assets/powered-by-klipy-black.svg`, `web/src/assets/powered-by-klipy-white.svg` (copies de `docs/brand/klipy/`)
- Create: `web/src/ui/animatedPlayback.svelte.ts`
- Create: `web/src/ui/StillImage.svelte`
- Create: `web/src/ui/GifPanel.svelte`, `web/src/ui/GifPanel.test.ts`
- Modify: `web/src/ui/Bubble.svelte:109-158, 238-239` (bulle animée, badge)
- Modify: `web/src/ui/Composer.svelte:19-43, 472-482` (entrée « GIF »)
- Modify: `web/src/ui/ConversationView.svelte:24, 82-87, 366-380, 472-496` (panneau, envoi, ses GIF, visionneuse)
- Modify: `web/src/ui/PhotoViewer.svelte`, `web/src/ui/download.ts`
- Modify: `web/vite.config.ts:6` (`/gifs` dans le proxy de dev)

**Interfaces:**
- Consumes: tout `animated.ts`, `gifSearch.ts`, `Session.sendAnimated/sendGif/gifs` (tâche 8).
- Produces: `playback` (`show(id, order)`, `hide(id)`, `playing: Set<string>`), `motion.reduced: boolean`, action `watchAnimated(node, { id, order })` ; `StillImage.svelte` (`src`) ; `GifPanel.svelte` (`load: GifLoader`, `onPick: (gif: GifItem) => void`, `onClose: () => void`) ; prop `onGif: () => void` de `Composer` ; `downloadPhoto(mediaId, date, mime?)` ; `PhotoViewer` props `mime?: string | null`, `animated?: boolean`.

- [ ] **Step 1: Écrire le test du panneau qui échoue**

`web/src/ui/GifPanel.test.ts` :

```ts
// @vitest-environment jsdom
import { fireEvent, render, screen } from '@testing-library/svelte'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import GifPanel from './GifPanel.svelte'
import type { GifPage } from '../lib/api/types'

const page = (titles: string[]): GifPage => ({ items: titles.map((t, i) => ({ id: `g${i}`, title: t, width: 1, height: 1 })), has_next: false })

describe('GifPanel', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => vi.useRealTimers())

  it('names KLIPY, shows the trends, the errors, and hands the GIF touched', async () => {
    const picked: string[] = []
    const load = async (q: string) => {
      if (q === 'panne') throw new Error('503')
      if (q === 'rien') return page([])
      return page(q ? ['Chat qui danse'] : ['Bravo', ''])
    }
    render(GifPanel, { load, onPick: (g) => picked.push(g.id), onClose: () => {} })
    const field = screen.getByTestId('gif-search')
    expect(field.getAttribute('placeholder')).toBe('Rechercher sur KLIPY')
    expect(screen.getByAltText('Propulsé par KLIPY')).toBeTruthy()
    await vi.advanceTimersByTimeAsync(0)
    expect(screen.getByRole('button', { name: 'Bravo' })).toBeTruthy()
    expect(screen.getByRole('button', { name: 'GIF' })).toBeTruthy()

    await fireEvent.input(field, { target: { value: 'panne' } })
    await vi.advanceTimersByTimeAsync(400)
    expect(screen.getByTestId('gif-message').textContent).toBe('Recherche de GIF indisponible pour le moment')
    await fireEvent.input(field, { target: { value: 'rien' } })
    await vi.advanceTimersByTimeAsync(400)
    expect(screen.getByTestId('gif-message').textContent).toBe('Aucun GIF trouvé')
    await fireEvent.input(field, { target: { value: 'chat' } })
    await vi.advanceTimersByTimeAsync(400)
    await fireEvent.click(screen.getByRole('button', { name: 'Chat qui danse' }))
    expect(picked).toEqual(['g0'])
  })
})
```

Run: `cd web && npx vitest run src/ui/GifPanel.test.ts`
Expected: FAIL (`./GifPanel.svelte` introuvable).

- [ ] **Step 2: Logo, lecture, image fixe**

```bash
mkdir -p web/src/assets
cp docs/brand/klipy/powered-by-klipy-black.svg docs/brand/klipy/powered-by-klipy-white.svg web/src/assets/
```

`web/src/ui/animatedPlayback.svelte.ts` :

```ts
// Which animated bubbles play (#13): those on screen, the 3 newest; none with « réduire les animations ».
import { playingAnimated } from '../lib/logic/animated'

class AnimatedPlayback {
  private visible = $state<Record<string, number>>({})
  playing = $derived(playingAnimated(Object.entries(this.visible).map(([id, order]) => ({ id, order }))))

  show(id: string, order: number): void {
    this.visible[id] = order
  }

  hide(id: string): void {
    delete this.visible[id]
  }
}

export const playback = new AnimatedPlayback()

/** `prefers-reduced-motion: reduce`, followed live. */
export const motion = $state({ reduced: false })
if (typeof window !== 'undefined' && window.matchMedia) {
  const query = window.matchMedia('(prefers-reduced-motion: reduce)')
  motion.reduced = query.matches
  query.addEventListener('change', (event) => (motion.reduced = event.matches))
}

/** Svelte action on an animated bubble: it competes for a place while on screen. */
export function watchAnimated(node: HTMLElement, params: { id: string; order: number }) {
  let current = params
  if (typeof IntersectionObserver === 'undefined') {
    playback.show(current.id, current.order)
    return { update(next: { id: string; order: number }) { playback.hide(current.id); current = next; playback.show(next.id, next.order) }, destroy() { playback.hide(current.id) } }
  }
  let visible = false
  const observer = new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting
    if (visible) playback.show(current.id, current.order)
    else playback.hide(current.id)
  })
  observer.observe(node)
  return {
    // A send acknowledged gets its seq: same place in the race, new order.
    update(next: { id: string; order: number }) {
      playback.hide(current.id)
      current = next
      if (visible) playback.show(next.id, next.order)
    },
    destroy() {
      observer.disconnect()
      playback.hide(current.id)
    },
  }
}
```

`web/src/ui/StillImage.svelte` (la première image d'un GIF, pour « réduire les animations ») :

```svelte
<script lang="ts">
  /** The first frame of an animated image, drawn on a canvas: an `<img>` cannot be paused (#13). */
  let { src }: { src: string } = $props()
  let canvas = $state<HTMLCanvasElement>()

  $effect(() => {
    const target = canvas
    if (!target) return
    let cancelled = false
    fetch(src, { credentials: 'same-origin' })
      .then((r) => (r.ok ? r.blob() : Promise.reject(new Error(String(r.status)))))
      .then((blob) => createImageBitmap(blob))
      .then((bitmap) => {
        if (cancelled) return bitmap.close()
        target.width = bitmap.width
        target.height = bitmap.height
        target.getContext('2d')?.drawImage(bitmap, 0, 0)
        bitmap.close()
      })
      .catch(() => {})
    return () => (cancelled = true)
  })
</script>

<canvas bind:this={canvas} aria-hidden="true"></canvas>

<style>
  canvas { display: block; width: 100%; height: 100%; object-fit: cover; background: var(--hover); }
</style>
```

- [ ] **Step 3: Le panneau**

`web/src/ui/GifPanel.svelte` :

```svelte
<script lang="ts">
  import { onDestroy, onMount } from 'svelte'
  import type { GifItem } from '../lib/api/types'
  import { GIF_TEXT } from '../lib/logic/animated'
  import { gifCellLabel, GifSearch, type GifLoader, type GifSearchState } from '../lib/logic/gifSearch'
  import { motion } from './animatedPlayback.svelte'
  import StillImage from './StillImage.svelte'
  import klipyBlack from '../assets/powered-by-klipy-black.svg'
  import klipyWhite from '../assets/powered-by-klipy-white.svg'

  /** The GIF panel (#13): « Rechercher sur KLIPY » with the « Powered by KLIPY » logo beside it, 3 columns. */
  let { load, onPick, onClose }: { load: GifLoader; onPick: (gif: GifItem) => void; onClose: () => void } = $props()

  let view = $state<GifSearchState>({ query: '', items: [], phase: 'loading', hasNext: false })
  // svelte-ignore state_referenced_locally
  const search = new GifSearch(load, (next) => (view = next))
  let text = $state('')
  let field = $state<HTMLInputElement>()
  let sentinel = $state<HTMLElement>()

  onMount(() => {
    search.start()
    field?.focus()
  })
  onDestroy(() => search.stop())

  // The next page when the grid's end shows.
  $effect(() => {
    if (!sentinel || typeof IntersectionObserver === 'undefined') return
    const observer = new IntersectionObserver(([entry]) => {
      const last = view.items.at(-1)
      if (entry.isIntersecting && last) search.loadMore(last)
    })
    observer.observe(sentinel)
    return () => observer.disconnect()
  })

  function key(event: KeyboardEvent) {
    if (event.key !== 'Escape') return
    event.preventDefault()
    onClose()
  }
</script>

<div class="gif-panel" role="dialog" aria-label="GIF" tabindex="-1" onkeydown={key}>
  <div class="head">
    <input bind:this={field} class="field" type="search" maxlength="100" placeholder={GIF_TEXT.placeholder}
      bind:value={text} oninput={() => search.search(text)} data-testid="gif-search" />
    <picture class="klipy">
      <source srcset={klipyWhite} media="(prefers-color-scheme: dark)" />
      <img src={klipyBlack} alt={GIF_TEXT.attribution} />
    </picture>
    <button class="close" onclick={onClose} aria-label="Fermer" title="Fermer">✕</button>
  </div>
  {#if view.phase === 'unavailable'}
    <p class="message" data-testid="gif-message">{GIF_TEXT.unavailable}</p>
  {:else if view.phase === 'empty'}
    <p class="message" data-testid="gif-message">{GIF_TEXT.noResults}</p>
  {:else}
    <div class="grid">
      {#each view.items as gif (gif.id)}
        <button class="cell" onclick={() => onPick(gif)} aria-label={gifCellLabel(gif)} title={gifCellLabel(gif)}>
          {#if motion.reduced}
            <StillImage src="/gifs/preview/{gif.id}" />
          {:else}
            <img src="/gifs/preview/{gif.id}" alt="" loading="lazy" />
          {/if}
        </button>
      {/each}
      <div class="sentinel" bind:this={sentinel}></div>
    </div>
  {/if}
</div>

<style>
  .gif-panel { position: absolute; bottom: calc(100% + 6px); left: 0; z-index: 6; width: min(420px, calc(100vw - 32px)); height: 460px;
    display: flex; flex-direction: column; background: var(--bg); border: 1px solid var(--border); border-radius: 12px; box-shadow: var(--shadow); }
  .head { display: flex; align-items: center; gap: 8px; padding: 10px; }
  .head .field { flex: 1; min-width: 0; }
  .klipy img { display: block; height: 14px; width: auto; }
  .close { border: 0; background: none; padding: 4px 6px; border-radius: 6px; cursor: pointer; }
  .close:hover { background: var(--hover); }
  .grid { flex: 1; overflow-y: auto; display: grid; grid-template-columns: repeat(3, 1fr); gap: 4px; padding: 0 10px 10px; align-content: start; }
  .cell { border: 0; padding: 0; aspect-ratio: 1; border-radius: 6px; overflow: hidden; background: var(--hover); cursor: pointer; }
  .cell img { display: block; width: 100%; height: 100%; object-fit: cover; }
  .sentinel { grid-column: 1 / -1; height: 1px; }
  .message { margin: auto; padding: 16px; color: var(--muted, inherit); text-align: center; }
</style>
```

(Si `svelte-check` signale la ligne `const search = new GifSearch(load, …)` — `load` est une prop lue une fois —, garder le commentaire `svelte-ignore` : le chargeur ne change pas pendant que le panneau est ouvert.)

Run: `cd web && npx vitest run src/ui/GifPanel.test.ts`
Expected: PASS.

- [ ] **Step 4: L'entrée « GIF », l'envoi, ses propres GIF**

`Composer.svelte` : prop `onGif: () => void` (lignes 19-43, avec sa ligne de doc « The « GIF » item of the « + » menu (#13). ») ; dans le menu (lignes 474-481), entre « Photo… » et « Fichier… » :

```svelte
            <button role="menuitem" onclick={() => { closeAttach(); onGif() }}>
              <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d="M4 5h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zm3.5 4A1.5 1.5 0 0 0 6 10.5v3A1.5 1.5 0 0 0 7.5 15h1A1.5 1.5 0 0 0 10 13.5V12H8.5v1.5h-1v-3H10V9H7.5zm3.5 0v6h1.5V9H11zm3 0v6h1.5v-2H17v-1.5h-1.5V10.5H18V9h-4z"/></svg>
              GIF
            </button>
```

`ConversationView.svelte` : imports `import GifPanel from './GifPanel.svelte'`, `import { animatedProblem, sniffAnimated } from '../lib/logic/animated'`, `import type { GifItem } from '../lib/api/types'` ; état `let gifOpen = $state(false)` près de `reply` (ligne 82). `sendPhoto` (lignes 366-380) devient :

```ts
  /** The quoted message is the one shown when the photo was chosen, whatever happens during the conversion.
   * An animated GIF or WebP leaves as is after the size checks (#13); anything else becomes a JPEG. */
  async function sendPhoto(file: File, caption: string): Promise<boolean> {
    error = null
    const replyTo = reply?.id ?? null
    try {
      const animated = sniffAnimated(new Uint8Array(await file.arrayBuffer()))
      if (animated) {
        const problem = animatedProblem(file.size, animated)
        if (problem) {
          error = problem
          return false
        }
        session.sendAnimated(conversationId, file, animated, caption, replyTo)
      } else {
        const jpeg = await toJpeg(file)
        session.sendPhoto(conversationId, jpeg, caption, replyTo)
      }
      if (reply?.id === replyTo) reply = null
      tick().then(toBottom)
      return true
    } catch (e) {
      error = e instanceof UnreadableImage ? 'Ce format d’image n’est pas pris en charge par ton navigateur.' : 'Photo impossible à préparer.'
      return false
    }
  }

  /** A GIF touched in the panel leaves at once with the reply under way; the draft stays (#13). */
  function sendGif(gif: GifItem) {
    session.sendGif(conversationId, gif, reply?.id ?? null)
    reply = null
    gifOpen = false
    composer.focus()
    tick().then(toBottom)
  }
```

Le `Composer` (ligne 472) reçoit `onGif={() => (gifOpen = true)}`, et le panneau s'affiche dans le même conteneur que la barre de saisie, au-dessus d'elle :

```svelte
  {#if gifOpen && !editing}
    <GifPanel load={(q, p, signal) => session.gifs(q, p, signal)} onPick={sendGif} onClose={() => { gifOpen = false; composer.focus() }} />
  {/if}
```

(le parent direct du `Composer` doit être en `position: relative` ; sinon envelopper `GifPanel` et `Composer` dans `<div class="composer-area" style="position: relative">`.)

- [ ] **Step 5: La bulle**

`Bubble.svelte` : imports `import { animatedOrder, bubbleImageSize, GIF_TEXT } from '../lib/logic/animated'` et `import { motion, playback, watchAnimated } from './animatedPlayback.svelte'` ; dérivés, après `kind` (ligne 43) :

```ts
  // An animated image (#13): its own size, playing in one of the 3 places, else its JPEG thumbnail.
  const picture = $derived(message ? message.image ?? null : item?.image ?? null)
  const animated = $derived(kind === 'image' && !!picture?.animated)
  const gifSize = $derived(picture ? bubbleImageSize(picture.width, picture.height) ?? { width: 200, height: 150 } : null)
  const order = $derived(animatedOrder(message ? message.seq : null, message ? message.created_at : item!.created_at))
  const playing = $derived(animated && !motion.reduced && playback.playing.has(row.key))
```

et le bloc photo (lignes 150-158) devient :

```svelte
          {#if kind === 'image' && !deleted && animated && gifSize}
            <div class="gif" style:width="{gifSize.width}px" style:height="{gifSize.height}px" use:watchAnimated={{ id: row.key, order }}>
              {#if message?.media_id}
                <button class="photo" onclick={() => message?.media_id && onShowPhoto(message)} aria-label={GIF_TEXT.bubble}>
                  <img src={playing ? `/media/${message.media_id}` : `/media/${message.media_id}/thumb`} alt="" />
                </button>
              {:else if item?.gif_id}
                {#if playing}<img src="/gifs/preview/{item.gif_id}" alt="" />{:else}<StillImage src="/gifs/preview/{item.gif_id}" />{/if}
              {:else if localUrl}
                <img src={localUrl} alt="" />
              {/if}
              <span class="gif-badge" aria-hidden="true">{GIF_TEXT.badge}</span>
            </div>
          {:else if kind === 'image' && !deleted}
            {#if message?.media_id}
              <button class="photo" onclick={() => message?.media_id && onShowPhoto(message)} aria-label="Ouvrir la photo">
                <img src="/media/{message.media_id}/thumb" alt="" loading="lazy" />
              </button>
            {:else if localUrl}
              <img class="photo-local" src={localUrl} alt="" />
            {/if}
          {/if}
```

(import `StillImage` ; un GIF à soi encore en attente joue depuis la mémoire du navigateur : c'est le plus récent, une seule bulle, quelques secondes ; avec « réduire les animations », il est montré sans changement, faute de mieux pour une image locale — tranché ici.) Styles, après la ligne 239 :

```css
  .gif { position: relative; border-radius: 12px; overflow: hidden; background: var(--hover); }
  .gif .photo, .gif .photo img, .gif > img, .gif :global(canvas) { display: block; width: 100%; height: 100%; border-radius: 0; object-fit: cover; max-width: none; max-height: none; }
  .gif-badge { position: absolute; left: 6px; bottom: 6px; padding: 1px 5px; border-radius: 4px; background: rgb(0 0 0 / 0.55); color: #fff; font-size: 11px; font-weight: 700; pointer-events: none; }
```

- [ ] **Step 6: Visionneuse et enregistrement**

`download.ts` : `downloadPhoto(mediaId: string, date: Date, mime?: string | null)` appelle `download(mediaId, savedPhotoName(date, mime))`. `PhotoViewer.svelte` : props `mime = null, animated = false` (`mime?: string | null; animated?: boolean`) ; l'attribut `aria-label` du dialogue devient `{animated ? 'GIF' : 'Photo'}` et le lien `download={savedPhotoName(date, mime)}` (l'`<img src="/media/{mediaId}">` joue déjà le GIF, même avec « réduire les animations » : c'est voulu). `ConversationView.svelte` : ligne 483 `downloadPhoto(m.media_id, new Date(m.created_at), m.image?.mime)` ; ligne 496 `<PhotoViewer mediaId={viewing.media_id} date={new Date(viewing.created_at)} mime={viewing.image?.mime ?? null} animated={!!viewing.image?.animated} onClose={() => (viewing = null)} />`.

`vite.config.ts:6` : ajouter `'/gifs'` à la liste `API`.

- [ ] **Step 7: Vérifier**

Run: `cd web && npm test && npm run check && npm run build`
Expected: PASS, build sans erreur. Essai à la main : `cd server && KLIPY_API_KEY=test KLIPY_API_URL=http://127.0.0.1:8397/api/v1 KLIPY_FILE_HOST=127.0.0.1 KLIPY_ALLOW_PRIVATE=true cargo run` avec `node web/e2e/fake-klipy.mjs 8397` (tâche 10) et `cd web && npm run dev` : le panneau s'ouvre au-dessus du champ, le logo est noir en clair et blanc en sombre, Échap ferme, un GIF part avec la réponse.

- [ ] **Step 8: Commit**

```bash
git add web/src web/vite.config.ts
git commit -m "feat(web): GIF panel with Klipy attribution, animated bubbles, own GIFs kept animated (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 10: Web : parcours Playwright contre un faux Klipy

**Files:**
- Create: `web/e2e/fake-klipy.mjs`
- Modify: `web/e2e/env.ts` (`KLIPY_PORT`, variables du serveur)
- Modify: `web/e2e/server.sh` (lance le faux Klipy)
- Modify: `web/e2e/web.spec.ts` (un parcours)

**Interfaces:**
- Consumes: le serveur du plan 1 (`KLIPY_API_KEY`, `KLIPY_API_URL`, `KLIPY_FILE_HOST`, `KLIPY_ALLOW_PRIVATE`) ; le web des tâches 8 et 9.
- Produces: `web/e2e/fake-klipy.mjs <port>` (aussi utilisé par le test UI iPhone manuel, tâche 7) ; `KLIPY_PORT = 8397`.

- [ ] **Step 1: Aligner la forme des réponses Klipy sur le plan 1**

Run: `grep -rn "has_next\|\"slug\"\|file\b" server/src/gifs* server/tests/*gif* 2>/dev/null | head -40`
Expected: les noms de champs que le serveur lit dans les réponses de Klipy (`data.data[]`, `slug`, `title`, `file.{md,sm,xs}.webp.{url,width,height,size}`, `data.has_next`). Le faux ci-dessous suit ces noms ; si le plan 1 en lit d'autres, reprendre les siens dans `item()` et `list()` (et seulement là).

- [ ] **Step 2: Le faux Klipy**

`web/e2e/fake-klipy.mjs` :

```js
// A stand-in for Klipy's API in the end-to-end tests (#13), on 127.0.0.1:<port>:
//   GET  /api/v1/<key>/gifs/trending       → two GIFs
//   GET  /api/v1/<key>/gifs/search?q=chat  → one GIF ; q=rien → none ; q=panne → 429 (quota)
//   GET  /api/v1/<key>/gifs/items?slugs=…  → those GIFs
//   POST /api/v1/<key>/gifs/share/<slug>   → ok
//   GET  /static/<anything>.webp           → a 4 × 4 animated WebP of 2 frames
import { createServer } from 'node:http'

const port = Number(process.argv[2] ?? 8397)
const base = `http://127.0.0.1:${port}`
const webp = Buffer.from('UklGRsQAAABXRUJQVlA4WAoAAAACAAAAAwAAAwAAQU5JTQYAAAAAAAAAAABBTk1GSgAAAAAAAAAAAAMAAAMAAGQAAAJWUDggMgAAADABAJ0BKgQABAABQCYloAADcAD+8ut///mwP/bz/wR6Af//0uD//pcH//S4P/SkAAAAQU5NRkYAAAAAAAAAAAADAAADAABkAAAAVlA4IC4AAAA0AQCdASoEAAQAAAAmJaAAA3AA/vtV4///S4P/+lwf/9Lg/9Lg//rV5Vesq6AA', 'base64')
const gifs = {
  'chat-qui-danse-7Hx2': 'Chat qui danse',
  'bravo-applaudissements-k3Lm': 'Bravo',
}

function variant(slug, size, width, height) {
  const file = (ext) => ({ url: `${base}/static/${slug}-${size}.${ext}`, width, height, size: webp.length })
  return { gif: file('gif'), webp: file('webp'), jpg: file('jpg'), mp4: file('mp4') }
}

function item(slug, index) {
  return {
    id: 1000 + index, slug, title: gifs[slug], type: 'gif',
    file: { hd: variant(slug, 'hd', 498, 280), md: variant(slug, 'md', 498, 280), sm: variant(slug, 'sm', 220, 124), xs: variant(slug, 'xs', 220, 124) },
  }
}

function list(slugs, page) {
  return { result: true, data: { data: slugs.map(item), current_page: page, per_page: 24, has_next: false } }
}

createServer((request, response) => {
  const url = new URL(request.url, base)
  const json = (status, body) => {
    response.writeHead(status, { 'Content-Type': 'application/json' })
    response.end(JSON.stringify(body))
  }
  request.resume()
  request.on('end', () => {
    const page = Number(url.searchParams.get('page') ?? 1)
    if (url.pathname.startsWith('/static/')) {
      response.writeHead(200, { 'Content-Type': 'image/webp', 'Content-Length': webp.length })
      return response.end(webp)
    }
    if (url.pathname.endsWith('/gifs/trending')) return json(200, list(Object.keys(gifs), page))
    if (url.pathname.endsWith('/gifs/search')) {
      const q = url.searchParams.get('q') ?? ''
      if (q === 'panne') return json(429, { result: false, message: 'Too many requests' })
      return json(200, list(q === 'rien' ? [] : ['chat-qui-danse-7Hx2'], page))
    }
    if (url.pathname.endsWith('/gifs/items')) {
      const slugs = (url.searchParams.get('slugs') ?? url.searchParams.get('ids') ?? '').split(',').filter((s) => s in gifs)
      return json(200, list(slugs, 1))
    }
    if (url.pathname.includes('/gifs/share/')) return json(200, { result: true })
    json(404, { result: false })
  })
}).listen(port, '127.0.0.1')
```

`env.ts` : après `WHISPER_PORT`,

```ts
export const KLIPY_PORT = 8397
```

et dans `serverEnv`, après `WHISPER_TIMEOUT_SECS` :

```ts
  // The fake Klipy (#13); its files are on 127.0.0.1, which the anti-SSRF client allows only here.
  KLIPY_API_KEY: 'test',
  KLIPY_API_URL: `http://127.0.0.1:${KLIPY_PORT}/api/v1`,
  KLIPY_FILE_HOST: '127.0.0.1',
  KLIPY_ALLOW_PRIVATE: 'true',
```

`server.sh`, le bloc `node -e` devient :

```bash
exec node --experimental-strip-types -e "
import('./env.ts').then(({ SERVER, serverEnv, WHISPER_PORT, KLIPY_PORT }) => {
  const { spawn } = require('node:child_process')
  const whisper = spawn('node', ['fake-whisper.mjs', String(WHISPER_PORT)], { stdio: 'inherit' })
  const klipy = spawn('node', ['fake-klipy.mjs', String(KLIPY_PORT)], { stdio: 'inherit' })
  const child = spawn(SERVER, [], { env: serverEnv, stdio: 'inherit' })
  for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => { whisper.kill(signal); klipy.kill(signal); child.kill(signal) })
  child.on('exit', (code) => { whisper.kill(); klipy.kill(); process.exit(code ?? 0) })
})"
```

- [ ] **Step 3: Le parcours (il échoue tant que le serveur ou le web manquent)**

`web.spec.ts`, après le test des fichiers :

```ts
test('a GIF: picked in the panel with the reply, the draft kept; an own GIF stays animated', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Une réaction ?', media_id: null, reply_to_id: null })
  await page.goto(`/c/${conversation}`)

  // Reply to Tom, type a draft, then « + » → « GIF ».
  await page.locator('[data-row]').filter({ hasText: 'Une réaction ?' }).locator('.bubble').click({ button: 'right' })
  await page.getByRole('menu', { name: 'Actions sur le message' }).getByRole('menuitem', { name: 'Répondre' }).click()
  await page.getByTestId('composer').fill('Mon brouillon')
  await page.getByRole('button', { name: 'Joindre une photo ou un fichier' }).click()
  await page.getByRole('menuitem', { name: 'GIF' }).click()

  const panel = page.getByRole('dialog', { name: 'GIF' })
  await expect(panel.getByTestId('gif-search')).toHaveAttribute('placeholder', 'Rechercher sur KLIPY')
  await expect(panel.getByRole('img', { name: 'Propulsé par KLIPY' })).toBeVisible()
  await expect(panel.getByRole('button', { name: 'Bravo' })).toBeVisible()
  await panel.getByTestId('gif-search').fill('rien')
  await expect(panel.getByTestId('gif-message')).toHaveText('Aucun GIF trouvé')
  await panel.getByTestId('gif-search').fill('chat')
  await panel.getByRole('button', { name: 'Chat qui danse' }).click()
  await expect(panel).toHaveCount(0)
  await expect(page.getByTestId('composer')).toHaveValue('Mon brouillon')

  // Acknowledged: it plays the stored file, with the badge and the quote.
  const sent = page.locator('[data-row]').filter({ has: page.locator('.gif-badge') }).last()
  await expect(sent.locator('img[src^="/media/"]:not([src$="/thumb"])')).toBeVisible({ timeout: 15_000 })
  await expect(sent).toContainText('Une réaction ?')
  const stored = await page.request.get((await sent.locator('img[src^="/media/"]').getAttribute('src'))!)
  expect(stored.headers()['content-type']).toBe('image/webp')

  // An own animated GIF, chosen as a photo: sent as is, the draft as its caption.
  const own = Buffer.from('R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7', 'base64')
  await page.getByTestId('photo-picker').setInputFiles({ name: 'danse.gif', mimeType: 'image/gif', buffer: own })
  await page.getByRole('button', { name: 'Envoyer', exact: true }).click()
  const mine = page.locator('[data-row]').filter({ hasText: 'Mon brouillon' }).filter({ has: page.locator('.gif-badge') })
  const image = mine.locator('img[src^="/media/"]:not([src$="/thumb"])')
  await expect(image).toBeVisible({ timeout: 15_000 })
  const bytes = await (await page.request.get((await image.getAttribute('src'))!)).body()
  expect(bytes.subarray(0, 6).toString()).toBe('GIF89a')

  // Klipy over quota: the panel says so (last, the server may keep Klipy aside for a while).
  await page.getByRole('button', { name: 'Joindre une photo ou un fichier' }).click()
  await page.getByRole('menuitem', { name: 'GIF' }).click()
  await panel.getByTestId('gif-search').fill('panne')
  await expect(panel.getByTestId('gif-message')).toHaveText('Recherche de GIF indisponible pour le moment')
})
```

Run: `cd server && cargo build && cd ../web && npm run build && npx playwright test -g "a GIF"`
Expected: PASS une fois le plan 1 et les tâches 8-9 en place (avant : FAIL sur « GIF » introuvable ou 503).

- [ ] **Step 4: Toute la suite web**

Run: `cd web && npm test && npm run check && npm run e2e`
Expected: PASS (les autres parcours ne bougent pas : le faux Klipy ne sert qu'à celui-ci).

- [ ] **Step 5: Commit**

```bash
git add web/e2e
git commit -m "test(web): GIF panel and own GIF end to end against a fake Klipy (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 11: Android kit : modèle, base (version 12), aperçu « GIF », exemples du contrat

**Files:**
- Modify: `android/kit/src/main/java/com/riento/bije/kit/model/Dtos.kt:105-177` (`ImageDto`, `MessageDto.image`, `GifItem`, `GifPage`)
- Create: `android/kit/src/main/java/com/riento/bije/kit/presentation/GifText.kt`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Records.kt:143-256` (`MessageRecord.image`, `OutboxRecord.gifId`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Db.kt:56-139` (`VERSION = 12`, colonnes)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Store.kt:35` (`OUTBOX_COLUMNS`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Queries.kt:201-210, 227, 275` (`previewText(…, animated)`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/presentation/MessageText.kt:22-41`, `LocalAlert.kt:54-56`, `SavedPhoto.kt`
- Modify: `android/app/src/main/java/com/riento/bije/ui/conversation/ConversationScreen.kt:789-792`, `MessageBubble.kt:234` (appels)
- Modify: `android/kit/src/test/java/com/riento/bije/kit/model/ContractFixturesTest.kt:30-59`, `store/DbMigrationTest.kt`, `presentation/LocalAlertTest.kt`, `presentation/SavedPhotoTest.kt`
- Create: `android/kit/src/test/java/com/riento/bije/kit/presentation/GifTextTest.kt`

**Interfaces:**
- Consumes: les trois exemples du contrat (tâche 1).
- Produces: `ImageDto(mime: String = "image/jpeg", width: Int = 0, height: Int = 0, animated: Boolean = false)` ; `MessageDto.image: ImageDto? = null` ; `GifItem(id: String, title: String = "", width: Int = 0, height: Int = 0)` ; `GifPage(items: List<GifItem> = emptyList(), hasNext: Boolean = false)` ; `MessageRecord.image: ImageDto?` (`pending(…, image: ImageDto? = null)`) ; `OutboxRecord.gifId: String? = null` (dernier paramètre) ; `Queries.previewText(kind, body, deleted, voiceDurationMs, fileName, animated: Boolean = false)` ; `MessageText.accessibilityLabel(…, animated: Boolean = false)` ; `SavedPhoto.fileName(at, zone, mime: String? = null)` ; `object GifText` (constantes et `cellLabel(item)`).

- [ ] **Step 1: Numéro de version**

Run: `git show origin/develop:android/kit/src/main/java/com/riento/bije/kit/store/Db.kt | grep "const val VERSION"`
Expected: `const val VERSION = 11`. Sinon prendre le suivant et remplacer `12` dans cette tâche (`oldVersion < 12`, `Db.migrate(db, 11)`).

- [ ] **Step 2: Écrire les tests qui échouent**

`ContractFixturesTest.kt`, dans `decoders` :

```kotlin
        "gif_message" to { BijeJson.decodeFromString<MessageDto>(it) },
        "gif_search" to { BijeJson.decodeFromString<GifPage>(it) },
        "upload_gif" to { BijeJson.decodeFromString<UploadResponse>(it) },
```

et après `fileMessageAndUpload` :

```kotlin
    /** GIF messages (#13): `image` on the message, the search page, the upload of a GIF. */
    @Test
    fun gifMessageSearchAndUpload() {
        val message = decode<MessageDto>("gif_message")
        assertEquals("image", message.kind)
        assertEquals("", message.body)
        assertEquals("a0000000-0000-4000-8000-000000000005", message.replyToId)
        assertEquals(ImageDto("image/webp", 498, 280, animated = true), message.image)
        val upload = decode<UploadResponse>("upload_gif")
        assertEquals(message.mediaId, upload.id)
        assertEquals("image/webp", upload.mime)
        val page = decode<GifPage>("gif_search")
        assertTrue(page.hasNext)
        assertEquals(
            listOf(GifItem("chat-qui-danse-7Hx2", "Chat qui danse", 220, 124), GifItem("bravo-applaudissements-k3Lm", "Bravo", 200, 200)),
            page.items,
        )
        assertNull(decode<MessageDto>("message").image)
        val partial = BijeJson.decodeFromString<MessageDto>(
            """{"id":"m","conversation_id":"c","seq":1,"author_id":"a","kind":"image","created_at":"2026-09-30T15:00:00Z","image":{"mime":"image/jpeg","width":2048,"height":1536}}""",
        )
        assertEquals(ImageDto("image/jpeg", 2048, 1536, animated = false), partial.image)
    }
```

`DbMigrationTest.kt` : constantes, dans `companion object` :

```kotlin
        /** Added by version 12. */
        const val IMAGE_COLUMN = ", image TEXT"
        const val GIF_COLUMN = ", gifId TEXT"
```

Dans chaque test qui reconstruit un schéma plus ancien depuis `Db.SCHEMA` (`writeVersion1` l. 32-34, `version3…` l. 63-64, `v4Messages` l. 108, `v5Outbox` l. 111, `version8…` l. 142, `version10…` l. 224, `version9…` l. 247, `version11…` l. 270), ajouter `.replace(IMAGE_COLUMN, "").replace(GIF_COLUMN, "")` à la chaîne de `replace` existante (sans quoi ces schémas « anciens » auraient déjà les colonnes de la version 12). Puis :

```kotlin
    /** Version 12 (GIF): messages gain `image`, the outbox `gifId`; GIFs already received come back with the snapshot. */
    @Test
    fun version12AddsTheGifColumnsAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        Db.SCHEMA.map { it.replace(IMAGE_COLUMN, "").replace(GIF_COLUMN, "") }.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL(
            """INSERT INTO messages (id, conversationId, authorId, kind, body, createdAt, status, localOrder)
               VALUES ('m1', 'g', 'tom', 'image', '', 0, 'sent', 1)""",
        )

        Db.migrate(db, 11)

        assertNull(db.stringOrNull("SELECT image FROM messages WHERE id = 'm1'"))
        assertNull(db.stringOrNull("SELECT gifId FROM outbox LIMIT 1"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }
```

`android/kit/src/test/java/com/riento/bije/kit/presentation/GifTextTest.kt` :

```kotlin
package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.all
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.ZoneId

/** GIF texts (#13): previews, the picker, the bubble; the image is stored. */
@RunWith(RobolectricTestRunner::class)
class GifTextTest {
    @Test
    fun previewsSayGifAndIgnoreTheCaption() {
        assertEquals("GIF", Queries.previewText("image", "Trop drôle", false, animated = true))
        assertEquals("📷 Photo", Queries.previewText("image", "", false))
        assertEquals("📷 La plage", Queries.previewText("image", "La plage", false))
        assertEquals("Message supprimé", Queries.previewText("image", "", true, animated = true))
        val label = MessageText.accessibilityLabel(
            "Tom", false, Make.t0, "image", "", false, DeliveryStatus.SENT, zone = ZoneId.of("Europe/Paris"), animated = true,
        )
        assertTrue(label, label.endsWith(" : GIF"))
    }

    @Test
    fun textsOfThePicker() {
        assertEquals("Rechercher sur KLIPY", GifText.SEARCH_PLACEHOLDER)
        assertEquals("Propulsé par KLIPY", GifText.ATTRIBUTION)
        assertEquals("Recherche de GIF indisponible pour le moment", GifText.UNAVAILABLE)
        assertEquals("Aucun GIF trouvé", GifText.NO_RESULTS)
        assertEquals("Ce GIF est trop lourd (15 Mo au plus)", GifText.TOO_LARGE)
        assertEquals("Ce GIF est trop grand (1 024 px de côté au plus)", GifText.TOO_WIDE)
        assertEquals("GIF, toucher pour agrandir", GifText.BUBBLE_LABEL)
        assertEquals("GIF", GifText.cellLabel(GifItem("a", " ")))
        assertEquals("Bravo", GifText.cellLabel(GifItem("a", "Bravo")))
    }

    @Test
    fun theImageIsStored() {
        val store = Store.inMemory()
        val image = ImageDto("image/webp", 498, 280, animated = true)
        val gif = Make.message("m1", "g", seq = 1, body = "", kind = "image").copy(mediaId = "media1", image = image)
        store.applySnapshot(Make.snapshot(listOf(gif)), cursor = 1)
        val stored = store.db.read { it.all("SELECT * FROM messages WHERE id = 'm1'", map = MessageRecord::from) }.single()
        assertEquals(image, stored.image)
    }
}
```

`LocalAlertTest.kt`, dans le test des textes (celui qui vérifie `"📷 Photo"`) :

```kotlin
        val animated = message(body = "Légende ignorée", kind = "image").copy(image = ImageDto("image/gif", 10, 10, animated = true))
        assertEquals("GIF", content(animated, direct)?.body)
```

`SavedPhotoTest.kt` :

```kotlin
    @Test
    fun aGifKeepsItsExtension() {
        val at = Instant.parse("2026-10-12T14:30:05Z")
        val paris = ZoneId.of("Europe/Paris")
        assertEquals("Bije-2026-10-12-163005.gif", SavedPhoto.fileName(at, paris, "image/gif"))
        assertEquals("Bije-2026-10-12-163005.webp", SavedPhoto.fileName(at, paris, "image/webp"))
        assertEquals("Bije-2026-10-12-163005.jpg", SavedPhoto.fileName(at, paris, null))
    }
```

(imports `ImageDto`, `Instant`, `ZoneId` selon ce que chaque fichier a déjà.)

Pas de Java sur ce Mac : ces tests ne se lancent pas ici. Ils échoueraient à la compilation (`ImageDto`, `GifPage`, `GifText` inconnus) ; la CI les fait tourner à l'étape 6, une fois le code écrit.

- [ ] **Step 3: Modèle**

`Dtos.kt`, après `FileDto` (ligne 107) :

```kotlin
/** The picture of an `image` message (#13): stored type, size in pixels, and whether it moves (a GIF or a WebP
 * kept as is). Null on other kinds, once deleted, and from older servers (a still photo then). */
@Serializable
data class ImageDto(val mime: String = "image/jpeg", val width: Int = 0, val height: Int = 0, val animated: Boolean = false)

/** One result of `GET /gifs/trending` or `/gifs/search` (#13): Klipy's id, its title, the preview's size. */
@Serializable
data class GifItem(val id: String, val title: String = "", val width: Int = 0, val height: Int = 0)

/** A page of GIF results; `hasNext` asks for `page + 1`. */
@Serializable
data class GifPage(val items: List<GifItem> = emptyList(), val hasNext: Boolean = false)
```

`MessageDto`, après `val file: FileDto? = null,` :

```kotlin
    /** Image messages (#13): type, size and `animated`; null from older servers. */
    val image: ImageDto? = null,
```

`android/kit/src/main/java/com/riento/bije/kit/presentation/GifText.kt` :

```kotlin
package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.GifItem

/** The French texts of GIFs (#13), the same on every client. */
object GifText {
    const val MENU_ITEM = "GIF"
    const val BADGE = "GIF"
    const val PREVIEW = "GIF"
    /** Klipy's attribution rules: the field names KLIPY, in capitals. */
    const val SEARCH_PLACEHOLDER = "Rechercher sur KLIPY"
    /** Accessibility label of the « Powered by KLIPY » logo. */
    const val ATTRIBUTION = "Propulsé par KLIPY"
    const val UNAVAILABLE = "Recherche de GIF indisponible pour le moment"
    const val NO_RESULTS = "Aucun GIF trouvé"
    const val TOO_LARGE = "Ce GIF est trop lourd (15 Mo au plus)"
    const val TOO_WIDE = "Ce GIF est trop grand (1 024 px de côté au plus)"
    const val BUBBLE_LABEL = "GIF, toucher pour agrandir"

    /** TalkBack label of a grid cell: the GIF's title, « GIF » when it has none. */
    fun cellLabel(item: GifItem): String = item.title.trim().ifEmpty { BADGE }
}
```

- [ ] **Step 4: Base locale**

`Records.kt`, `MessageRecord` : après `val file: FileDto? = null,`

```kotlin
    /** Image messages (#13), stored as JSON. */
    val image: ImageDto? = null,
```

`values()` : `put("image", image?.let { BijeJson.encodeToString(ImageDto.serializer(), it) })` ; `of(dto, …)` : `dto.file, dto.image,` en fin d'arguments ; `pending(…)` : paramètre `image: ImageDto? = null` après `file: FileDto? = null`, et `DeliveryStatus.PENDING, localOrder, voice, file = file, image = image,` ; `from(c)` : dernier argument

```kotlin
            c.strOrNull("image")?.let { runCatching { BijeJson.decodeFromString(ImageDto.serializer(), it) }.getOrNull() },
```

`OutboxRecord` : dernier paramètre

```kotlin
    /** A GIF chosen in the picker (#13): uploaded by its Klipy id (`purpose=gif`), never from bytes. */
    val gifId: String? = null,
```

`values()` : `put("gifId", gifId)` ; `from(c)` : dernier argument `c.strOrNull("gifId")`. `Store.kt:35` : `OUTBOX_COLUMNS = "clientId, conversationId, kind, body, replyToId, mediaId, localOrder, file, gifId"`.

`Db.kt` : `const val VERSION = 12` ; dans `migrate`, après `oldVersion < 11` :

```kotlin
            if (oldVersion < 12) {
                // GIF (#13): GIFs received by an older app have no `image` and would stay still: resync from a snapshot.
                db.execSQL("ALTER TABLE messages ADD COLUMN image TEXT")
                db.execSQL("ALTER TABLE outbox ADD COLUMN gifId TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
```

`SCHEMA` : la table `messages` finit par `voice TEXT, linkPreview TEXT, file TEXT, image TEXT)`, la table `outbox` par `localOrder INTEGER NOT NULL, file TEXT, gifId TEXT)`.

- [ ] **Step 5: Textes**

`Queries.kt:201-210` :

```kotlin
    /** Text of a message as a one-line preview. A file shows its name, never its caption; an animated image is
     * « GIF », caption ignored, like the push (#13). */
    fun previewText(
        kind: String, body: String, deleted: Boolean, voiceDurationMs: Long? = null, fileName: String? = null, animated: Boolean = false,
    ): String {
        if (deleted) return "Message supprimé"
        if (kind == "system") return body
        if (kind == "voice") return Voice.preview(voiceDurationMs)
        if (kind == "file") return FileAttachment.preview(fileName)
        if (kind == "image" && animated) return GifText.PREVIEW
        val plain = MarkdownDocument.cached(body).plainText
        if (kind == "image") return if (plain.isEmpty()) "📷 Photo" else "📷 $plain"
        return plain
    }
```

Appels : `Queries.kt:227` `…, last.file?.name, animated = last.image?.animated == true)` ; `Queries.kt:275` `…, target.file?.name, animated = target.image?.animated == true)` ; `ConversationScreen.kt:789-792` `…, context.message.file?.name, animated = context.message.image?.animated == true,`.

`MessageText.kt:22-41` : paramètre `animated: Boolean = false` après `file: FileDto? = null`, et `else -> Queries.previewText(kind, body, false, animated = animated)` ; l'appel `MessageBubble.kt:234` passe `animated = message.image?.animated == true`.

`LocalAlert.kt:55` : `"image" -> if (message.image?.animated == true) GifText.PREVIEW else "📷 Photo"`.

`SavedPhoto.kt` :

```kotlin
    /** `Bije-2026-10-12-163005.jpg` (`.gif`, `.webp` for an animated image, #13): the message's date in local time
     * (the moment of saving for a profile photo); the file is saved as served. */
    fun fileName(at: Instant, zone: ZoneId = ZoneId.systemDefault(), mime: String? = null): String {
        val ext = when (mime) {
            "image/gif" -> "gif"
            "image/webp" -> "webp"
            else -> "jpg"
        }
        return "Bije-${format.format(at.atZone(zone))}.$ext"
    }
```

- [ ] **Step 6: CI**

**Première tâche Android** : si la branche n'a pas encore de PR, l'ouvrir en brouillon vers `develop` après le premier `git push` (`gh pr create --draft --base develop --title "GIF: iPhone, Mac, web, Android (plan 2/2)" --body "Plan: docs/superpowers/plans/archive/2026-10-15-gif-2-clients.md"`), sans quoi la CI Android ne tourne pas ; puis relancer la commande `gh run watch` ci-dessous.

Run: `git add -A android && git commit -m "feat(android): image metadata on messages, GIF previews, database version 12 (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd" && git push && gh run watch $(gh run list --branch feat/gif-clients --workflow android.yml --limit 1 --json databaseId -q '.[0].databaseId') --exit-status`
Expected: la CI Android passe (`:kit:testDebugUnitTest :app:testDebugUnitTest :app:assembleDebug :app:lintDebug`). En cas d'échec : corriger, nouveau commit, relancer la même commande.

---

### Task 12: Android kit : octets animés, routes `/gifs`, file d'envoi, recherche, places de lecture

**Files:**
- Create: `android/kit/src/main/java/com/riento/bije/kit/media/AnimatedImageSniffer.kt`
- Create: `android/kit/src/main/java/com/riento/bije/kit/session/GifSearch.kt`
- Create: `android/kit/src/main/java/com/riento/bije/kit/presentation/AnimatedSlots.kt`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/net/ApiClient.kt:29-133` (`gifsTrending`, `gifsSearch`, `uploadGif`, `MediaAuth`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/net/HttpApiClient.kt:147-152, 250-289` (routes, `Multipart.gif`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Store.kt:288-318` (`enqueueImage(…, image)`, `enqueueGif`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Queries.kt:61-80, 248-253` (`MessageRow.pendingGifId`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/sync/Outbox.kt:56-101`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/session/LiveSession.kt:311-317` (`sendAnimated`, `sendGif`, `gifs`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/session/Validation.kt:53-89` (`AnimatedImageException` → texte)
- Modify: `android/kit/src/test/java/com/riento/bije/kit/FakeApiClient.kt`
- Create: `android/kit/src/test/java/com/riento/bije/kit/media/AnimatedImageSnifferTest.kt`, `session/GifSearchTest.kt`, `presentation/AnimatedSlotsTest.kt`
- Modify: `android/kit/src/test/java/com/riento/bije/kit/sync/OutboxTest.kt`, `net/HttpApiClientTest.kt`

**Interfaces:**
- Consumes: `ImageDto`, `GifItem`, `GifPage`, `GifText`, `OutboxRecord.gifId`, `MessageRecord.pending(…, image)` (tâche 11) ; `contract/cases/animated_images.json` (tâche 2).
- Produces: `data class AnimatedImageInfo(val mime: String, val width: Int, val height: Int)` ; `object AnimatedImageSniffer { MAX_BYTES = 15_000_000; MAX_SIDE = 1024; fun sniff(data: ByteArray): AnimatedImageInfo?; fun check(data: ByteArray, info: AnimatedImageInfo) }` ; `class AnimatedImageException(val tooLarge: Boolean) : Exception()` ; `ApiClient.gifsTrending(page: Int): GifPage`, `gifsSearch(query: String, page: Int): GifPage`, `uploadGif(gifId: String): UploadResponse` (toutes `suspend`) ; `Multipart.gif(gifId: String, boundary: String = …): Multipart.Body` ; `MediaAuth.gifPreviewUrl(baseUrl: String, id: String): String` ; `Store.enqueueImage(…, image: ImageDto? = null, now)` ; `Store.enqueueGif(conversationId, gifId, width, height, replyToId, authorId, now = Instant.now()): String` ; `MessageRow.pendingGifId: String? = null` ; `LiveSession.sendAnimated(data: ByteArray, info: AnimatedImageInfo, caption: String, conversationId: String, replyToId: String?)`, `LiveSession.sendGif(item: GifItem, conversationId: String, replyToId: String?)`, `suspend LiveSession.gifs(query: String, page: Int): GifPage` ; `class GifSearch(scope: CoroutineScope, debounceMs: Long = DEBOUNCE_MS, load: suspend (String, Int) -> GifPage)` avec `state: StateFlow<GifSearch.State>`, `start()`, `search(text)`, `loadMore(item)` ; `object AnimatedSlots { LIMIT = 3; fun order(seq: Long?, localOrder: Long): Long; fun playing(visible: Map<String, Long>, limit: Int = LIMIT): Set<String> }` ; `object BubbleImageSize { fun fitted(width: Int, height: Int, maxWidth: Float = 240f, maxHeight: Float = 320f, minWidth: Float = 120f): Pair<Float, Float>? }`.

- [ ] **Step 1: Écrire les tests qui échouent**

`android/kit/src/test/java/com/riento/bije/kit/media/AnimatedImageSnifferTest.kt` :

```kotlin
package com.riento.bije.kit.media

import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.presentation.GifText
import com.riento.bije.kit.session.UserFacingError
import kotlinx.serialization.Serializable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.File
import java.util.Base64

/** Own GIFs and WebPs (#13): an animated one leaves as is, a still one becomes a JPEG. */
class AnimatedImageSnifferTest {
    @Serializable
    private data class Info(val mime: String, val width: Int, val height: Int)

    @Serializable
    private data class Case(val name: String, val base64: String, val animated: Info? = null)

    @Serializable
    private data class Cases(val cases: List<Case>)

    /** Shared cases (`contract/cases/animated_images.json`, read by every client). */
    @Test
    fun sharedCases() {
        val text = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/animated_images.json").readText()
        val cases = BijeJson.decodeFromString(Cases.serializer(), text).cases
        assertEquals(9, cases.size)
        for (case in cases) {
            val expected = case.animated?.let { AnimatedImageInfo(it.mime, it.width, it.height) }
            assertEquals(case.name, expected, AnimatedImageSniffer.sniff(Base64.getDecoder().decode(case.base64)))
        }
    }

    @Test
    fun limitsAreCheckedBeforeSending() {
        val info = AnimatedImageInfo("image/gif", 1024, 300)
        AnimatedImageSniffer.check(ByteArray(15_000_000), info)
        val heavy = assertThrows(AnimatedImageException::class.java) { AnimatedImageSniffer.check(ByteArray(15_000_001), info) }
        assertEquals(GifText.TOO_LARGE, UserFacingError.message(heavy))
        val wide = assertThrows(AnimatedImageException::class.java) {
            AnimatedImageSniffer.check(ByteArray(10), AnimatedImageInfo("image/webp", 300, 1025))
        }
        assertEquals(GifText.TOO_WIDE, UserFacingError.message(wide))
    }
}
```

`android/kit/src/test/java/com/riento/bije/kit/session/GifSearchTest.kt` :

```kotlin
package com.riento.bije.kit.session

import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.GifPage
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The picker's search (#13): 400 ms after the last key, the request under way cancelled by the next one. */
@OptIn(ExperimentalCoroutinesApi::class)
class GifSearchTest {
    private fun page(ids: List<String>, hasNext: Boolean = false) = GifPage(ids.map { GifItem(it, it) }, hasNext)

    @Test
    fun trendsAtOnceThenOneSearchAfterThePause() = runTest {
        val calls = mutableListOf<String>()
        val search = GifSearch(backgroundScope) { q, p -> calls += "$q:$p"; page(listOf(q.ifEmpty { "trend" })) }
        search.start()
        runCurrent()
        assertEquals(listOf("trend"), search.state.value.items.map { it.id })
        search.search("c")
        search.search("ch")
        search.search("  chat ")
        assertEquals(GifSearch.Phase.LOADING, search.state.value.phase)
        advanceTimeBy(399)
        runCurrent()
        assertEquals(listOf(":1"), calls)
        advanceTimeBy(1)
        runCurrent()
        assertEquals(listOf(":1", "chat:1"), calls)
        assertEquals(listOf("chat"), search.state.value.items.map { it.id })
        search.search("chat ")
        advanceTimeBy(500)
        runCurrent()
        assertEquals(2, calls.size)
        search.search("")
        advanceTimeBy(400)
        runCurrent()
        assertEquals(listOf("trend"), search.state.value.items.map { it.id })
    }

    @Test
    fun anOutdatedAnswerNeverWins() = runTest {
        val slow = CompletableDeferred<GifPage>()
        val search = GifSearch(backgroundScope) { q, _ -> if (q == "lent") slow.await() else page(listOf(q)) }
        search.search("lent")
        advanceTimeBy(400)
        runCurrent()
        search.search("vite")
        advanceTimeBy(400)
        runCurrent()
        slow.complete(page(listOf("lent")))
        runCurrent()
        assertEquals(listOf("vite"), search.state.value.items.map { it.id })
    }

    @Test
    fun emptyAndUnavailable() = runTest {
        val search = GifSearch(backgroundScope) { q, _ -> if (q == "panne") error("503") else page(emptyList()) }
        search.search("rien")
        advanceTimeBy(400)
        runCurrent()
        assertEquals(GifSearch.Phase.EMPTY, search.state.value.phase)
        search.search("panne")
        advanceTimeBy(400)
        runCurrent()
        assertEquals(GifSearch.Phase.UNAVAILABLE, search.state.value.phase)
        assertTrue(search.state.value.items.isEmpty())
    }

    @Test
    fun pagesFollowNearTheEndOneAtATime() = runTest {
        val calls = mutableListOf<Int>()
        val search = GifSearch(backgroundScope) { _, p ->
            calls += p
            if (p == 3) error("offline")
            page((0 until 24).map { "p$p-$it" }, hasNext = true)
        }
        search.start()
        runCurrent()
        val first = search.state.value.items
        search.loadMore(first[10])
        search.loadMore(first[20])
        search.loadMore(first[21])
        runCurrent()
        assertEquals(listOf(1, 2), calls)
        assertEquals(48, search.state.value.items.size)
        search.loadMore(search.state.value.items[47])
        runCurrent()
        assertEquals(48, search.state.value.items.size)
        assertFalse(search.state.value.hasNext)
        assertEquals(GifSearch.Phase.RESULTS, search.state.value.phase)
        assertEquals("é".repeat(100), GifSearch.normalize("é".repeat(120)))
    }
}
```

`android/kit/src/test/java/com/riento/bije/kit/presentation/AnimatedSlotsTest.kt` :

```kotlin
package com.riento.bije.kit.presentation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** At most 3 animated bubbles play (#13), the newest on screen; their size comes from the image. */
class AnimatedSlotsTest {
    @Test
    fun theThreeNewestOnScreenPlay() {
        val visible = (1L..5L).associate { "m$it" to AnimatedSlots.order(it, 0) }
        assertEquals(setOf("m5", "m4", "m3"), AnimatedSlots.playing(visible))
        val scrolled = visible - "m5" + ("pending" to AnimatedSlots.order(null, 1))
        assertEquals(setOf("pending", "m4", "m3"), AnimatedSlots.playing(scrolled))
    }

    @Test
    fun theBubbleSizeComesFromTheImage() {
        assertEquals(220f to 124f, BubbleImageSize.fitted(220, 124))
        val (w, h) = BubbleImageSize.fitted(498, 280)!!
        assertEquals(240f, w, 0.001f)
        assertEquals(134.94f, h, 0.01f)
        assertEquals(120f to 320f, BubbleImageSize.fitted(1000, 4000))
        assertEquals(120f to 120f, BubbleImageSize.fitted(50, 50))
        assertNull(BubbleImageSize.fitted(0, 10))
    }
}
```

`FakeApiClient.kt`, avec les autres scripts :

```kotlin
    /** GIF pages by request: "trending:<page>" or "search:<query>:<page>". */
    val gifPages: MutableMap<String, GifPage> = mutableMapOf()
    var gifUploadHandler: ((String) -> UploadResponse)? = null
```

et les méthodes :

```kotlin
    override suspend fun gifsTrending(page: Int): GifPage {
        record("gifs:trending:$page")
        return gifPages["trending:$page"] ?: throw unscripted
    }

    override suspend fun gifsSearch(query: String, page: Int): GifPage {
        record("gifs:search:$query:$page")
        return gifPages["search:$query:$page"] ?: throw unscripted
    }

    override suspend fun uploadGif(gifId: String): UploadResponse {
        record("upload:gif:$gifId")
        return (gifUploadHandler ?: throw unscripted)(gifId)
    }
```

`OutboxTest.kt`, à la fin de la classe :

```kotlin
    /** A GIF of the picker (#13): pending at once with its size, uploaded by id once, the reply kept. */
    @Test
    fun aPickerGifIsUploadedByIdOnce() = runBlocking {
        val clientId = store.enqueueGif("g", "chat-qui-danse-7Hx2", 220, 124, replyToId = "m0", authorId = Make.ME)
        val pending = rows().single { it.clientId == clientId }
        assertEquals(ImageDto("image/webp", 220, 124, animated = true), pending.image)
        val row = store.db.read { Queries.messagePage(it, "g", Make.ME, 10) }.single { it.message.clientId == clientId }
        assertEquals("chat-qui-danse-7Hx2", row.pendingGifId)
        api.gifUploadHandler = { UploadResponse("media9", 498, 280, 184_320, "image/webp") }
        api.sendHandler = { throw ApiError.Transport("offline") }
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.PENDING, rows().single { it.clientId == clientId }.status)
        api.sendHandler = working
        Outbox(api, store).flush()
        assertEquals(listOf("upload:gif:chat-qui-danse-7Hx2"), api.calls.filter { it.startsWith("upload") })
        assertEquals("media9", api.sent.last().mediaId)
        assertEquals("m0", api.sent.last().replyToId)
        assertEquals(DeliveryStatus.SENT, rows().single { it.clientId == clientId }.status)
    }

    @Test
    fun anUnknownGifFailsLikeARefusedPhoto() = runBlocking {
        val clientId = store.enqueueGif("g", "inconnu", 1, 1, replyToId = null, authorId = Make.ME)
        api.gifUploadHandler = { throw ApiError.Http(404, "not_found", "unknown gif") }
        Outbox(api, store).flush()
        assertEquals(DeliveryStatus.FAILED, rows().single { it.clientId == clientId }.status)
    }

    /** An own animated GIF (#13): queued as is with its image, uploaded as a photo. */
    @Test
    fun anOwnAnimatedGifIsQueuedAsIs() = runBlocking {
        val gif = java.util.Base64.getDecoder().decode("R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7")
        val image = ImageDto("image/gif", 4, 4, animated = true)
        val clientId = store.enqueueImage("g", gif, "", null, Make.ME, image = image)
        assertEquals(image, rows().single { it.clientId == clientId }.image)
        api.uploadHandler = { data, purpose ->
            assertEquals(MediaPurpose.MESSAGE, purpose)
            assertArrayEquals(gif, data)
            UploadResponse("media1", 4, 4, data.size, "image/gif")
        }
        Outbox(api, store).flush()
        assertEquals("media1", api.sent.last().mediaId)
    }
```

(imports `ImageDto`, `Queries` ; si `Outbox(api, store)` exige `onProgress`, passer `onProgress = { _, _ -> }` comme ailleurs dans le fichier.)

`HttpApiClientTest.kt` :

```kotlin
    @Test
    fun gifRoutesAndTheGifUpload() = runBlocking<Unit> {
        respond(200, fixture("gif_search"))
        assertEquals(2, client().gifsTrending(1).items.size)
        assertEquals("/gifs/trending?page=1", server.takeRequest().path())
        respond(200, fixture("gif_search"))
        client().gifsSearch("chat qui danse & co", 3)
        assertEquals("/gifs/search?q=chat%20qui%20danse%20%26%20co&page=3", server.takeRequest().path())
        respond(201, fixture("upload_gif"))
        assertEquals("image/webp", client().uploadGif("chat-qui-danse-7Hx2").mime)
        val upload = server.takeRequest()
        assertEquals("/media", upload.path())
        assertTrue(upload.text().contains("name=\"purpose\"\r\n\r\ngif\r\n"))
        assertTrue(upload.text().contains("name=\"gif_id\"\r\n\r\nchat-qui-danse-7Hx2\r\n"))
        assertFalse(upload.text().contains("name=\"file\""))
        assertTrue(MediaAuth.shouldAuthorize(MediaAuth.gifPreviewUrl(base(), "a"), base()))
        assertEquals("${base()}/gifs/preview/chat%20qui%2Fdanse", MediaAuth.gifPreviewUrl(base(), "chat qui/danse"))
    }
```

Pas de Java sur ce Mac : ils échoueraient à la compilation (types inconnus) ; la CI les fait tourner à l'étape 5.

- [ ] **Step 2: Le lecteur d'octets**

`android/kit/src/main/java/com/riento/bije/kit/media/AnimatedImageSniffer.kt` :

```kotlin
package com.riento.bije.kit.media

/** An animated GIF or WebP as read from its bytes: type and size in pixels. */
data class AnimatedImageInfo(val mime: String, val width: Int, val height: Int)

/** Over 15 Mo ([tooLarge]) or a side over 1 024 px: the server would refuse it. */
class AnimatedImageException(val tooLarge: Boolean) : Exception(if (tooLarge) "animated image too large" else "animated image too wide")

/**
 * Tells an animated GIF or WebP (at least 2 complete frames) from anything else, without decoding it (#13).
 * The same walk as BijeKit and the web, pinned by `contract/cases/animated_images.json`.
 */
object AnimatedImageSniffer {
    const val MAX_BYTES = 15_000_000
    const val MAX_SIDE = 1024

    fun sniff(data: ByteArray): AnimatedImageInfo? = gif(data) ?: webp(data)

    fun check(data: ByteArray, info: AnimatedImageInfo) {
        if (data.size > MAX_BYTES) throw AnimatedImageException(tooLarge = true)
        if (maxOf(info.width, info.height) > MAX_SIDE) throw AnimatedImageException(tooLarge = false)
    }

    private fun ByteArray.u(i: Int) = this[i].toInt() and 0xFF

    private fun ByteArray.ascii(from: Int, text: String) = text.indices.all { from + it < size && u(from + it) == text[it].code }

    private fun gif(b: ByteArray): AnimatedImageInfo? {
        if (b.size < 13 || !(b.ascii(0, "GIF87a") || b.ascii(0, "GIF89a"))) return null
        val width = b.u(6) or (b.u(7) shl 8)
        val height = b.u(8) or (b.u(9) shl 8)
        var p = 13
        if (b.u(10) and 0x80 != 0) p += 3 shl ((b.u(10) and 7) + 1)
        var frames = 0
        fun skipSubBlocks(): Boolean {
            while (p < b.size) {
                val n = b.u(p)
                p += 1
                if (n == 0) return true
                p += n
            }
            return false
        }
        while (p < b.size) {
            when (b.u(p)) {
                0x3B -> return null
                0x21 -> {
                    p += 2
                    if (!skipSubBlocks()) return null
                }
                0x2C -> {
                    if (p + 10 > b.size) return null
                    val packed = b.u(p + 9)
                    p += 10
                    if (packed and 0x80 != 0) p += 3 shl ((packed and 7) + 1)
                    p += 1
                    if (!skipSubBlocks()) return null
                    frames += 1
                    if (frames >= 2) return AnimatedImageInfo("image/gif", width, height)
                }
                else -> return null
            }
        }
        return null
    }

    private fun webp(b: ByteArray): AnimatedImageInfo? {
        if (b.size < 12 || !b.ascii(0, "RIFF") || !b.ascii(8, "WEBP")) return null
        fun u24(i: Int) = b.u(i) or (b.u(i + 1) shl 8) or (b.u(i + 2) shl 16)
        fun u32(i: Int) = u24(i).toLong() or (b.u(i + 3).toLong() shl 24)
        var p = 12
        var size: Pair<Int, Int>? = null
        var frames = 0
        while (p + 8 <= b.size) {
            val fourcc = String(b, p, 4, Charsets.US_ASCII)
            val length = u32(p + 4)
            val start = p + 8
            if (start + length > b.size) break
            val n = length.toInt()
            if (fourcc == "VP8X" && n >= 10) size = (1 + u24(start + 4)) to (1 + u24(start + 7))
            if (fourcc == "ANMF") frames += 1
            p = start + n + (n and 1)
        }
        val canvas = size ?: return null
        return if (frames >= 2) AnimatedImageInfo("image/webp", canvas.first, canvas.second) else null
    }
}
```

`Validation.kt`, dans `UserFacingError.message`, avant `is ApiError.Transport` :

```kotlin
        is AnimatedImageException -> if (error.tooLarge) GifText.TOO_LARGE else GifText.TOO_WIDE
```

- [ ] **Step 3: Places et taille**

`android/kit/src/main/java/com/riento/bije/kit/presentation/AnimatedSlots.kt` :

```kotlin
package com.riento.bije.kit.presentation

/** Which animated bubbles play (#13): at most [LIMIT], among those on screen, the newest first. */
object AnimatedSlots {
    const val LIMIT = 3

    /** Newer is larger: the server's `seq`, and above every `seq` a send under way, in its local order. */
    fun order(seq: Long?, localOrder: Long): Long = seq ?: (Long.MAX_VALUE / 2 + localOrder)

    /** [visible]: the animated bubbles on screen, id → [order]. */
    fun playing(visible: Map<String, Long>, limit: Int = LIMIT): Set<String> =
        visible.entries.sortedByDescending { it.value }.take(limit).map { it.key }.toSet()
}

/** The bubble of an image whose size the server gave (#13): fitted in 240 × 320 dp, never narrower than 120. */
object BubbleImageSize {
    fun fitted(width: Int, height: Int, maxWidth: Float = 240f, maxHeight: Float = 320f, minWidth: Float = 120f): Pair<Float, Float>? {
        if (width <= 0 || height <= 0) return null
        val scale = minOf(1f, maxWidth / width, maxHeight / height)
        val w = width * scale
        val h = height * scale
        return if (w < minWidth) minWidth to minOf(maxHeight, h * minWidth / w) else w to h
    }
}
```

- [ ] **Step 4: Routes, envoi, recherche**

`ApiClient.kt`, après `uploadMedia` :

```kotlin
    /** `GET /gifs/trending?page=N` (#13). */
    suspend fun gifsTrending(page: Int): GifPage

    /** `GET /gifs/search?q=…&page=N`; [query] is already trimmed and at most 100 characters. */
    suspend fun gifsSearch(query: String, page: Int): GifPage

    /** `POST /media` `purpose=gif` with the Klipy id: the server fetches and stores the GIF. */
    suspend fun uploadGif(gifId: String): UploadResponse
```

`MediaAuth` :

```kotlin
    /** `GET /gifs/preview/{id}` (#13), authorised like a media. */
    fun gifPreviewUrl(baseUrl: String, id: String) = "${baseUrl.trimEnd('/')}/gifs/preview/${HttpApiClient.pathEncode(id)}"

    /** Only `/media/…` and the GIF previews `/gifs/…` on the server's own host and port get the token. */
    fun shouldAuthorize(url: String, baseUrl: String): Boolean {
        val target = url.toHttpUrlOrNull() ?: return false
        val base = baseUrl.toHttpUrlOrNull() ?: return false
        val path = target.encodedPath
        return target.host == base.host && target.port == base.port && (path.startsWith("/media/") || path.startsWith("/gifs/"))
    }
```

`HttpApiClient.kt`, après `uploadMedia` :

```kotlin
    override suspend fun gifsTrending(page: Int): GifPage = send("GET", "/gifs/trending?page=$page", null, GifPage.serializer())

    override suspend fun gifsSearch(query: String, page: Int): GifPage =
        send("GET", "/gifs/search?q=${pathEncode(query)}&page=$page", null, GifPage.serializer())

    override suspend fun uploadGif(gifId: String): UploadResponse {
        val multipart = Multipart.gif(gifId)
        val request = request("POST", "/media", multipart.data.toRequestBody(multipart.contentType.toMediaType()), authenticated = true)
        return decode(UploadResponse.serializer(), perform(upload, request))
    }
```

et dans `object Multipart`, après `body(…)` :

```kotlin
    /** `purpose=gif` (#13): the Klipy id in a `gif_id` text part, and no `file` part. */
    fun gif(gifId: String, boundary: String = "bije-${UUID.randomUUID()}"): Body {
        val out = Buffer()
        fun line(text: String) = out.writeUtf8(text + "\r\n")
        line("--$boundary")
        line("Content-Disposition: form-data; name=\"purpose\"")
        line("")
        line("gif")
        line("--$boundary")
        line("Content-Disposition: form-data; name=\"gif_id\"")
        line("")
        line(gifId.replace(LINE_BREAKS, ""))
        line("--$boundary--")
        return Body(boundary, out.readByteArray())
    }
```

`Store.kt` : `enqueueImage` gagne `image: ImageDto? = null` avant `now`, passé à `enqueue(…, image = image)` ; `enqueue(…)` gagne `image: ImageDto? = null, gifId: String? = null` et écrit

```kotlin
            d.save("messages", MessageRecord.pending(clientId, conversationId, authorId, kind, body, replyToId, now, order, voice, file, image).values())
            d.save("outbox", OutboxRecord(clientId, conversationId, kind, body, replyToId, imageData, null, order, file, gifId).values())
```

et, après `enqueueImage` :

```kotlin
    /** A GIF chosen in the picker (#13): no bytes, no caption; the pending bubble shows the preview of [gifId]. */
    fun enqueueGif(
        conversationId: String, gifId: String, width: Int, height: Int, replyToId: String?, authorId: String, now: Instant = Instant.now(),
    ) = enqueue(
        conversationId, "image", "", null, replyToId, authorId, now,
        image = ImageDto("image/webp", width, height, animated = true), gifId = gifId,
    )
```

`Queries.kt` : `MessageRow` gagne en dernier `/** The Klipy id of a picker GIF still being sent (#13). */ val pendingGifId: String? = null,` ; dans `messagePage`, après `pendingImages` :

```kotlin
        val pendingGifs = inChunks(pendingClientIds) { ids ->
            db.all("SELECT clientId, gifId FROM outbox WHERE gifId IS NOT NULL AND clientId IN (${marks(ids.size)})", *ids.toTypedArray()) { c ->
                c.str("clientId") to c.str("gifId")
            }
        }.toMap()
```

et la construction de chaque `MessageRow` ajoute `pendingGifId = message.clientId?.let { pendingGifs[it] }`.

`Outbox.kt:66-80` :

```kotlin
                if (item.hasUpload && mediaId == null) {
                    val upload = if (item.gifId != null) {
                        // A GIF of the picker (#13): the server fetches it from Klipy by id.
                        api.uploadGif(item.gifId)
                    } else {
                        val bytes = item.imageData
                        if (bytes == null) {
                            store.failOutbox(item.clientId)
                            continue
                        }
                        val purpose = when (item.kind) {
                            "voice" -> MediaPurpose.VOICE
                            "file" -> MediaPurpose.FILE
                            else -> MediaPurpose.MESSAGE
                        }
                        api.uploadMedia(bytes, purpose, item.file) { onProgress(item.clientId, it) }
                    }
                    store.setOutboxMedia(item.clientId, upload.id)
                    mediaId = upload.id
                }
```

`LiveSession.kt`, après `sendPhoto` :

```kotlin
    /** An own animated GIF or WebP (#13), already checked ([AnimatedImageSniffer.check]): uploaded as is. */
    fun sendAnimated(data: ByteArray, info: AnimatedImageInfo, caption: String, conversationId: String, replyToId: String?) {
        io.launch {
            store.enqueueImage(conversationId, data, caption.trim(), replyToId, me, image = ImageDto(info.mime, info.width, info.height, animated = true))
            outbox.flush()
        }
    }

    /** A GIF touched in the picker (#13): shown at once, sent by its id, with the reply under way. */
    fun sendGif(item: GifItem, conversationId: String, replyToId: String?) {
        io.launch {
            store.enqueueGif(conversationId, item.id, item.width, item.height, replyToId, me)
            outbox.flush()
        }
    }

    /** The picker's pages (#13): the trends without text. */
    suspend fun gifs(query: String, page: Int): GifPage {
        val text = GifSearch.normalize(query)
        return if (text.isEmpty()) api.gifsTrending(page) else api.gifsSearch(text, page)
    }
```

`android/kit/src/main/java/com/riento/bije/kit/session/GifSearch.kt` :

```kotlin
package com.riento.bije.kit.session

import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.GifPage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/**
 * The GIF picker's search (#13): the trends without text; a search [debounceMs] after the last key; any newer
 * request cancels the one under way and an outdated answer is dropped; pages follow near the grid's end.
 * Call from one thread (the main one in the app).
 */
class GifSearch(
    private val scope: CoroutineScope,
    private val debounceMs: Long = DEBOUNCE_MS,
    private val load: suspend (query: String, page: Int) -> GifPage,
) {
    enum class Phase { LOADING, RESULTS, EMPTY, UNAVAILABLE }

    data class State(
        val query: String = "",
        val items: List<GifItem> = emptyList(),
        val phase: Phase = Phase.LOADING,
        val hasNext: Boolean = false,
    )

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state

    private var job: Job? = null
    private var generation = 0
    private var page = 0
    private var loadingMore = false

    /** The trends, at once (the sheet just opened). */
    fun start() = restart("", wait = false)

    fun search(text: String) {
        val query = normalize(text)
        if (query == _state.value.query) return
        restart(query, wait = true)
    }

    fun loadMore(item: GifItem) {
        val current = _state.value
        val index = current.items.indexOfFirst { it.id == item.id }
        if (!current.hasNext || loadingMore || page >= LAST_PAGE || index < current.items.size - PREFETCH) return
        loadingMore = true
        val mine = generation
        val next = page + 1
        job = scope.launch {
            val result = try {
                Result.success(load(current.query, next))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Result.failure(e)
            }
            if (mine != generation) return@launch
            loadingMore = false
            result.onSuccess { more ->
                page = next
                val known = _state.value.items.map { it.id }.toSet()
                _state.value = _state.value.copy(items = _state.value.items + more.items.filter { it.id !in known }, hasNext = more.hasNext)
            }.onFailure { _state.value = _state.value.copy(hasNext = false) }
        }
    }

    private fun restart(query: String, wait: Boolean) {
        job?.cancel()
        generation += 1
        loadingMore = false
        _state.value = _state.value.copy(query = query, phase = Phase.LOADING)
        val mine = generation
        job = scope.launch {
            if (wait) delay(debounceMs)
            val result = try {
                Result.success(load(query, 1))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Result.failure(e)
            }
            if (mine != generation) return@launch
            result.onSuccess { first ->
                page = 1
                _state.value = _state.value.copy(
                    items = first.items, hasNext = first.hasNext, phase = if (first.items.isEmpty()) Phase.EMPTY else Phase.RESULTS,
                )
            }.onFailure { _state.value = _state.value.copy(items = emptyList(), hasNext = false, phase = Phase.UNAVAILABLE) }
        }
    }

    companion object {
        const val DEBOUNCE_MS = 400L
        const val LAST_PAGE = 20
        const val PREFETCH = 6
        const val QUERY_MAX = 100

        /** Trimmed, at most 100 characters counted as code points (the server's limit). */
        fun normalize(text: String): String {
            val trimmed = text.trim()
            val points = trimmed.codePoints().limit(QUERY_MAX.toLong()).toArray()
            return String(points, 0, points.size)
        }
    }
}
```

(Dans `anOutdatedAnswerNeverWins`, « lent » attend un `CompletableDeferred` : l'annulation de sa coroutine par `restart` la libère, et `mine != generation` écarte toute réponse tardive.)

- [ ] **Step 5: CI**

Run: `git add -A android && git commit -m "feat(android): animated sniffing, GIF routes and outbox, picker search, playback slots (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd" && git push && gh run watch $(gh run list --branch feat/gif-clients --workflow android.yml --limit 1 --json databaseId -q '.[0].databaseId') --exit-status`
Expected: la CI Android passe.

---

### Task 13: Android app : décodeurs GIF, bulle animée, sélecteur, logo KLIPY, ses GIF, visionneuse

**Files:**
- Modify: `android/gradle/libs.versions.toml` (`coil-gif`), `android/app/build.gradle.kts:58-60`
- Modify: `android/app/src/main/java/com/riento/bije/AppServices.kt:124-126` (décodeurs)
- Create: `android/app/src/main/res/drawable/powered_by_klipy.xml`, `android/app/src/main/res/drawable-night/powered_by_klipy.xml` (VectorDrawable convertis des SVG, pas d'image matricielle)
- Create: `android/app/src/main/java/com/riento/bije/ui/conversation/GifPicker.kt`
- Modify: `android/app/src/main/java/com/riento/bije/ui/conversation/Composer.kt:183-243` (`onPickGif`, entrée « GIF »)
- Modify: `android/app/src/main/java/com/riento/bije/ui/conversation/MessageBubble.kt:270-294` (`playsAnimation`, bulle animée)
- Modify: `android/app/src/main/java/com/riento/bije/ui/conversation/ConversationScreen.kt:207-210, 472-485, 695-700, 807-874, 924` (envoi, places, feuille, visionneuse)
- Modify: `android/app/src/main/java/com/riento/bije/ui/conversation/Sheets.kt:239-277` (`PhotoViewer(…, image)`)
- Modify: `android/app/src/main/java/com/riento/bije/ui/conversation/PhotoSaver.kt:40-117` (type du fichier)
- Modify: `android/app/src/main/java/com/riento/bije/ui/details/ConversationDetailsScreen.kt:586` (appel de `PhotoViewer` inchangé, vérifier qu'il compile)
- Create: `android/app/src/test/java/com/riento/bije/ui/conversation/GifPickerTest.kt`

**Interfaces:**
- Consumes: tout le kit des tâches 11 et 12 (`GifSearch`, `AnimatedSlots`, `BubbleImageSize`, `AnimatedImageSniffer`, `MediaAuth.gifPreviewUrl`, `LiveSession.sendAnimated/sendGif/gifs`, `MessageRow.pendingGifId`, `GifText`).
- Produces: `@Composable GifPickerContent(load: suspend (String, Int) -> GifPage, animate: Boolean, onPick: (GifItem) -> Unit, onClose: () -> Unit)` et `GifPickerSheet(…)` (la même dans une `ModalBottomSheet`) ; `@Composable GifImage(model: Any, playing: Boolean, modifier: Modifier)` ; `Composer(…, onPickGif: () -> Unit = {})` ; `MessageBubble(…, playsAnimation: Boolean = false)` ; `PhotoViewer(mediaId, date, image: ImageDto? = null, onDismiss)` ; `rememberPhotoSaver(): (mediaId: String, date: Instant?, mime: String?) -> Unit` ; `PhotoSaver.insert(context, bytes, fileName, mime: String = "image/jpeg")` ; tags `composer.attach.gif`, `gif.search`, `gif.attribution`, `gif.cell.<id>`, `gif.message`, `bubble.gif`.

- [ ] **Step 1: Le logo en VectorDrawable**

Conversion des SVG (chemins repris tels quels, le rectangle arrondi traduit en chemin ; noir pour le thème clair, blanc pour le sombre, comme les deux fichiers de Klipy) :

```bash
mkdir -p android/app/src/main/res/drawable-night
for variant in "drawable #FF000000" "drawable-night #FFFFFFFF"; do
  set -- $variant
  python3 -I - docs/brand/klipy/powered-by-klipy-black.svg "android/app/src/main/res/$1/powered_by_klipy.xml" "$2" <<'EOF'
import sys, xml.etree.ElementTree as ET
src, out, color = sys.argv[1], sys.argv[2], sys.argv[3]
ns = '{http://www.w3.org/2000/svg}'
root = ET.parse(src).getroot()
vw, vh = root.get('viewBox').split()[2:]
paths = []
for el in root.iter():
    if el.tag == ns + 'path':
        paths.append(el.get('d'))
    elif el.tag == ns + 'rect':
        x, y, w, h = (float(el.get(k)) for k in ('x', 'y', 'width', 'height'))
        r = float(el.get('rx') or 0)
        paths.append(f'M{x+r},{y}H{x+w-r}A{r},{r} 0 0 1 {x+w},{y+r}V{y+h-r}A{r},{r} 0 0 1 {x+w-r},{y+h}'
                     f'H{x+r}A{r},{r} 0 0 1 {x},{y+h-r}V{y+r}A{r},{r} 0 0 1 {x+r},{y}Z')
height = 20
width = round(height * float(vw) / float(vh), 1)
lines = ['<?xml version="1.0" encoding="utf-8"?>',
         '<!-- « Powered by KLIPY » (docs/brand/klipy/, Klipy\'s attribution logo), converted from its SVG (#13). -->',
         f'<vector xmlns:android="http://schemas.android.com/apk/res/android" xmlns:tools="http://schemas.android.com/tools"',
         f'    android:width="{width}dp" android:height="{height}dp" android:viewportWidth="{vw}" android:viewportHeight="{vh}"',
         '    tools:ignore="VectorPath">']
lines += [f'    <path android:fillColor="{color}" android:pathData="{d}"/>' for d in paths]
lines.append('</vector>')
open(out, 'w').write('\n'.join(lines) + '\n')
print(out, len(paths), 'paths')
EOF
done
```

Expected: deux fichiers, `16 paths` chacun (15 chemins + le rectangle).

- [ ] **Step 2: Écrire le test qui échoue**

`android/app/src/test/java/com/riento/bije/ui/conversation/GifPickerTest.kt` :

```kotlin
package com.riento.bije.ui.conversation

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.GifPage
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** The GIF picker (#13): the KLIPY field and logo, the trends, the errors, the GIF touched. */
@RunWith(RobolectricTestRunner::class)
class GifPickerTest {
    @get:Rule val compose = createComposeRule()

    @Test
    fun namesKlipyShowsTheErrorsAndHandsTheGifTouched() {
        val picked = mutableListOf<String>()
        compose.setContent {
            BijeTheme {
                GifPickerContent(
                    load = { q, _ ->
                        when (q) {
                            "panne" -> error("503")
                            "rien" -> GifPage(emptyList(), false)
                            else -> GifPage(listOf(GifItem("g1", "Bravo", 1, 1), GifItem("g2", "", 1, 1)), false)
                        }
                    },
                    animate = false, onPick = { picked += it.id }, onClose = {},
                )
            }
        }
        compose.onNodeWithText("Rechercher sur KLIPY").assertExists()
        compose.onNodeWithContentDescription("Propulsé par KLIPY").assertExists()
        compose.waitUntil(5_000) { compose.onAllNodes(androidx.compose.ui.test.hasContentDescription("Bravo")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithContentDescription("GIF").assertExists()
        compose.onNodeWithContentDescription("Bravo").performClick()
        assertEquals(listOf("g1"), picked)

        compose.onNodeWithTag("gif.search").performTextInput("rien")
        compose.waitUntil(5_000) { compose.onAllNodes(androidx.compose.ui.test.hasText("Aucun GIF trouvé")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("gif.search").performTextClearance()
        compose.onNodeWithTag("gif.search").performTextInput("panne")
        compose.waitUntil(5_000) {
            compose.onAllNodes(androidx.compose.ui.test.hasText("Recherche de GIF indisponible pour le moment")).fetchSemanticsNodes().isNotEmpty()
        }
    }
}
```


Pas de Java sur ce Mac : il échouerait à la compilation (`GifPickerContent` inconnu) ; la CI le fait tourner à l'étape 6.

- [ ] **Step 3: Décodeurs Coil**

`libs.versions.toml`, `[libraries]` : `coil-gif = { module = "io.coil-kt.coil3:coil-gif", version.ref = "coil" }` ; `app/build.gradle.kts` : `implementation(libs.coil.gif)` après `libs.coil.network.okhttp`.

`AppServices.kt:124-126` :

```kotlin
    /** Animated GIF and WebP (#13): `AnimatedImageDecoder` from Android 9, `GifDecoder` before (an animated WebP
     * then stays still on Android 8: accepted by the spec). */
    val imageLoader: ImageLoader = ImageLoader.Builder(context)
        .components {
            add(OkHttpNetworkFetcherFactory(callFactory = { mediaHttp }))
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) add(AnimatedImageDecoder.Factory()) else add(GifDecoder.Factory())
        }
        .build()
```

(imports `android.os.Build`, `coil3.gif.AnimatedImageDecoder`, `coil3.gif.GifDecoder`.)

- [ ] **Step 4: Le sélecteur**

`android/app/src/main/java/com/riento/bije/ui/conversation/GifPicker.kt` :

```kotlin
package com.riento.bije.ui.conversation

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import coil3.compose.LocalPlatformContext
import coil3.decode.BitmapFactoryDecoder
import coil3.request.ImageRequest
import com.riento.bije.R
import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.GifPage
import com.riento.bije.kit.net.MediaAuth
import com.riento.bije.kit.presentation.GifText
import com.riento.bije.kit.session.GifSearch
import com.riento.bije.ui.components.LocalMediaBaseUrl
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing

/** An animated image, playing or on its first frame (BitmapFactory decodes the first frame only) (#13). */
@Composable
fun GifImage(model: Any, playing: Boolean, modifier: Modifier, contentDescription: String? = null) {
    val context = LocalPlatformContext.current
    val request = remember(model, playing) {
        ImageRequest.Builder(context).data(model).apply { if (!playing) decoderFactory(BitmapFactoryDecoder.Factory()) }.build()
    }
    AsyncImage(request, contentDescription, modifier, contentScale = ContentScale.Crop)
}

/** The GIF picker in a bottom sheet (#13). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GifPickerSheet(load: suspend (String, Int) -> GifPage, animate: Boolean, onPick: (GifItem) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss) {
        GifPickerContent(load, animate, onPick, onDismiss)
    }
}

/**
 * « Rechercher sur KLIPY » with the « Powered by KLIPY » logo beside it, the trends without text, 2 columns that
 * load the next page near the end. [animate] false (« Supprimer les animations »): first frames only.
 */
@Composable
fun GifPickerContent(load: suspend (String, Int) -> GifPage, animate: Boolean, onPick: (GifItem) -> Unit, onClose: () -> Unit) {
    val scope = rememberCoroutineScope()
    val search = remember { GifSearch(scope, load = load) }
    val state by search.state.collectAsState()
    var text by rememberSaveable { mutableStateOf("") }
    val base = LocalMediaBaseUrl.current
    LaunchedEffect(Unit) { search.start() }
    Column(Modifier.fillMaxWidth().padding(bottom = Spacing.s)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = Spacing.s), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                text, { text = it; search.search(it) }, Modifier.weight(1f).testTag("gif.search"),
                placeholder = { Text(GifText.SEARCH_PLACEHOLDER) }, singleLine = true,
            )
            Spacer(Modifier.width(Spacing.s))
            Image(painterResource(R.drawable.powered_by_klipy), GifText.ATTRIBUTION, Modifier.height(14.dp).testTag("gif.attribution"))
        }
        when {
            state.phase == GifSearch.Phase.UNAVAILABLE -> GifMessage(GifText.UNAVAILABLE)
            state.phase == GifSearch.Phase.EMPTY -> GifMessage(GifText.NO_RESULTS)
            state.phase == GifSearch.Phase.LOADING && state.items.isEmpty() ->
                Box(Modifier.fillMaxWidth().height(200.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            else -> LazyVerticalGrid(
                GridCells.Fixed(2), Modifier.fillMaxWidth().heightIn(max = 560.dp).testTag("gif.grid"),
                contentPadding = PaddingValues(Spacing.s),
                horizontalArrangement = Arrangement.spacedBy(4.dp), verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                items(state.items, key = { it.id }) { item ->
                    LaunchedEffect(item.id) { search.loadMore(item) }
                    Box(
                        Modifier.aspectRatio(1f).clip(RoundedCornerShape(6.dp)).background(Bije.palette.placeholder)
                            .clickable { onPick(item); onClose() }
                            .semantics { contentDescription = GifText.cellLabel(item) }
                            .testTag("gif.cell.${item.id}"),
                    ) {
                        if (base != null) GifImage(MediaAuth.gifPreviewUrl(base, item.id), animate, Modifier.fillMaxSize())
                    }
                }
            }
        }
    }
}

@Composable
private fun GifMessage(text: String) {
    Box(Modifier.fillMaxWidth().height(200.dp).testTag("gif.message"), contentAlignment = Alignment.Center) {
        Text(text, color = Bije.palette.meta)
    }
}
```

(`Bije.palette.meta` : prendre le nom réel de la couleur de texte secondaire de `BijePalette` — `Theme.kt`, ligne « Footer and deleted-message text … secondary text everywhere » ; `Spacing` est dans `ui/theme`.)

- [ ] **Step 5: Entrée « GIF », envoi, ses propres GIF, places, visionneuse**

`Composer.kt` : paramètre `/** « GIF » in the « + » menu (#13). */ onPickGif: () -> Unit = {},` après `onPickFile` ; dans le `DropdownMenu`, après « Choisir dans la photothèque » :

```kotlin
                            DropdownMenuItem({ Text(GifText.MENU_ITEM) }, { attachMenu = false; onPickGif() }, Modifier.testTag("composer.attach.gif"))
```

`ConversationScreen.kt` :
- état, près de `replyTo` (ligne 208) : `var gifPicker by rememberSaveable { mutableStateOf(false) }` et `val animationsOn = remember { android.animation.ValueAnimator.areAnimatorsEnabled() }` ;
- `sendPhoto` (lignes 472-485) devient :

```kotlin
    fun sendPhoto(uri: Uri) {
        val caption = draft.text.toString()
        val replyRow = replyTo
        draft.setTextAndPlaceCursorAtEnd("")
        replyTo = null
        scope.launch {
            try {
                withContext(Dispatchers.Default) {
                    val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: error("unreadable")
                    val animated = AnimatedImageSniffer.sniff(bytes)
                    if (animated != null) {
                        // An own animated GIF or WebP leaves as is (#13), after the size checks.
                        AnimatedImageSniffer.check(bytes, animated)
                        live.sendAnimated(bytes, animated, caption, conversationId, replyRow?.message?.id)
                    } else {
                        live.sendPhoto(ImagePreparer.prepare(bytes).jpeg, caption, conversationId, replyRow?.message?.id)
                    }
                }
                release(SummaryGate.Event.MESSAGE_SENT)
            } catch (e: AnimatedImageException) {
                // Nothing left: the GIF waits again above the field, with its caption and its reply.
                pendingPhoto = uri
                draft.setTextAndPlaceCursorAtEnd(caption)
                replyTo = replyRow
                report(e)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                report(e)
            }
        }
    }

    /** A GIF touched in the picker leaves at once with the reply under way; the draft stays (#13). */
    fun sendGif(item: GifItem) {
        live.sendGif(item, conversationId, replyTo?.message?.id)
        replyTo = null
        gifPicker = false
        release(SummaryGate.Event.MESSAGE_SENT)
        scope.launch { listState.animateScrollToItem(0) }
    }
```

- l'appel `Composer(…)` (807-832) reçoit `onPickGif = { gifPicker = true },` ; après la `Scaffold` (près de la visionneuse, ligne 924) :

```kotlin
    if (gifPicker && editing == null) {
        GifPickerSheet(load = { q, p -> live.gifs(q, p) }, animate = animationsOn, onPick = ::sendGif, onDismiss = { gifPicker = false })
    }
```

- places de lecture, avant la `LazyColumn` (ligne 838) :

```kotlin
            // The animated bubbles on screen; the 3 newest play (#13).
            val playing by remember(rows) {
                derivedStateOf {
                    val byId = rows.associateBy { it.id }
                    AnimatedSlots.playing(
                        listState.layoutInfo.visibleItemsInfo.mapNotNull { info ->
                            byId[info.key]?.takeIf { it.message.image?.animated == true && !it.message.isDeleted }
                                ?.let { it.id to AnimatedSlots.order(it.message.seq, it.message.localOrder) }
                        }.toMap(),
                    )
                }
            }
```

et l'appel `MessageBubble(…)` (849-874) reçoit `playsAnimation = animationsOn && row.id in playing,` ; `onOpenImage = { viewer = Triple(it, row.message.createdAt, row.message.image) }` ;
- `viewer` devient `mutableStateOf<Triple<String, Instant?, ImageDto?>?>(null)` et la ligne 924 `viewer?.let { (mediaId, date, image) -> PhotoViewer(mediaId, date, image) { viewer = null } }` ;
- menu « Enregistrer la photo » (695-700) : `savePhoto(mediaId, row.message.createdAt, row.message.image?.mime)`.

`MessageBubble.kt` : paramètre `playsAnimation: Boolean = false` passé à `Content(…)`, et dans `Content`, la branche image (lignes 280-294) commence par

```kotlin
    val image = message.image
    if (message.kind == "image" && image?.animated == true) {
        AnimatedBubbleImage(row, image, playsAnimation, actions)
    } else if (message.kind == "image") {
```

(le reste de l'ancienne branche dans ce `else if`), avec, en bas du fichier :

```kotlin
/** An animated GIF or WebP (#13): its own size, the file playing or the JPEG thumbnail, « GIF » in a corner. */
@Composable
private fun AnimatedBubbleImage(row: MessageRow, image: ImageDto, playing: Boolean, actions: BubbleActions) {
    val (width, height) = BubbleImageSize.fitted(image.width, image.height) ?: (200f to 150f)
    val base = LocalMediaBaseUrl.current
    val mediaId = row.message.mediaId
    val pendingGif = row.pendingGifId
    val pendingBytes = row.pendingImage
    Box(Modifier.size(width.dp, height.dp).clip(RoundedCornerShape(Radius.thumbnail)).background(Bije.palette.placeholder)) {
        when {
            mediaId != null -> MediaImage(
                mediaId, thumbnail = !playing,
                Modifier.fillMaxSize().clickable { actions.onOpenImage(mediaId) }.testTag("bubble.gif"),
                contentScale = ContentScale.Crop, contentDescription = GifText.BUBBLE_LABEL,
            )
            pendingGif != null && base != null -> GifImage(MediaAuth.gifPreviewUrl(base, pendingGif), playing, Modifier.fillMaxSize())
            pendingBytes != null -> GifImage(pendingBytes, playing, Modifier.fillMaxSize())
        }
        Text(
            GifText.BADGE, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold,
            modifier = Modifier.align(Alignment.BottomStart).padding(6.dp)
                .background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(4.dp)).padding(horizontal = 5.dp, vertical = 1.dp)
                .clearAndSetSemantics {},
        )
    }
}
```

(imports manquants à ajouter : `ImageDto`, `BubbleImageSize`, `GifText`, `MediaAuth`, `clearAndSetSemantics`, `sp`, `FontWeight`.)

`Sheets.kt:245` : `fun PhotoViewer(mediaId: String, date: Instant?, image: ImageDto? = null, onDismiss: () -> Unit)` ; `MediaImage(mediaId, thumbnail = false, …)` joue déjà le GIF (décodeurs de Coil), même avec les animations coupées : c'est voulu ; `contentDescription = if (image?.animated == true) GifText.BADGE else "Photo"` ; le bouton : `savePhoto(mediaId, date, image?.mime)`.

`PhotoSaver.kt` : `rememberPhotoSaver(): (mediaId: String, date: Instant?, mime: String?) -> Unit` ; `waiting` garde un `Triple` ; `save(mediaId, date, mime)` écrit `PhotoSaver.insert(context, bytes, SavedPhoto.fileName(date ?: Instant.now(), mime = mime), mime ?: "image/jpeg")` ; `insert(context: Context, jpeg: ByteArray, fileName: String, mime: String = "image/jpeg")` met `mime` dans `MIME_TYPE` et dans `scanFile` (avant Android 10). `ConversationDetailsScreen.kt:586` : l'appel `PhotoViewer(mediaId, null) { … }` compile tel quel (paramètre `image` par défaut).

- [ ] **Step 6: CI et essai sur émulateur ou téléphone**

Run: `git add -A android && git commit -m "feat(android): GIF picker with Klipy logo, animated bubbles, own GIFs kept animated (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd" && git push && gh run watch $(gh run list --branch feat/gif-clients --workflow android.yml --limit 1 --json databaseId -q '.[0].databaseId') --exit-status`
Expected: la CI passe (dont `GifPickerTest` et `:app:lintDebug`). Essai à la main avec l'APK de la CI (artefact du run) contre le serveur local et le faux Klipy (adresse du serveur dans l'écran de connexion) : « + » → « GIF », la feuille et le logo (noir en clair, blanc en sombre), un GIF part avec la réponse, un GIF collé depuis Gboard reste animé, « Supprimer les animations » (Options pour les développeurs → échelles à 0) fige les bulles.

---

### Task 14: Tableau des fonctionnalités, confidentialité, vérification complète, PR

**Files:**
- Modify: `docs/fonctionnalites.md` (section des messages, date)
- Modify: `web/public/confidentialite.html` (si le plan 1 ne l'a pas déjà fait : il le possède ; ne rien écrire s'il y est)

- [ ] **Step 1: La ligne du tableau**

Dans `docs/fonctionnalites.md`, après la ligne « Messages vocaux, transcription et résumé (#14) » (U+00A0 avant `:` et `;`) :

```markdown
| GIF (#13) : sélecteur Klipy dans « + » (recherche, tendances, un toucher envoie), ses propres GIF et WebP animés gardés tels quels | ✅ | ✅ | ✅ | ✅ | ✅ | « Rechercher sur KLIPY » et logo « Powered by KLIPY » à côté du champ ; 2 colonnes sur iPhone et Android, 3 sur Mac et web ; la bulle joue en boucle avec un badge « GIF », 3 au plus à la fois, première image avec « Réduire les animations » ; la visionneuse joue et « Enregistrer » garde le `.gif` ou `.webp` ; aperçus « GIF » ; 15 Mo et 1 024 px de côté au plus pour ses propres GIF ; Android 8 : un WebP animé reste fixe ; spec `docs/superpowers/specs/2026-10-15-gif-design.md` |
```

et « Dernière mise à jour : » à la date du jour.

Run: `grep -n "Confidentialit\|GIF\|Klipy" web/public/confidentialite.html | head`
Expected: le paragraphe du plan 1 sur Klipy (sinon le signaler dans la PR plutôt que l'écrire ici).

- [ ] **Step 2: Tout vérifier**

Run:
```bash
cd server && TEST_DATABASE_URL=postgres://localhost/postgres cargo test && cargo clippy --all-targets -- -D warnings
cd ../ios/BijeKit && swift test
cd .. && xcodegen generate && xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGNING_ALLOWED=NO build -quiet
xcodebuild -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build -quiet
xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests
cd ../web && npm test && npm run check && npm run build && npm run e2e
```
Expected: tout PASS ; Android vert dans la CI (`gh pr checks`) ; `GifSendTests` lancé à la main une fois (tâche 7, étape 7) et noté dans la PR.

- [ ] **Step 3: Commit et PR**

```bash
git add docs/fonctionnalites.md
git commit -m "docs: GIF in the feature table (#13)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
git push
gh pr ready
gh pr edit --body-file <fichier du corps de la PR>
```

Corps de la PR : liens vers le spec et les deux plans ; ce qui change par client ; les règles tranchées dans ce plan (« Ce GIF est trop grand », limites en octets, grille figée avec « Réduire les animations », Mac « Coller l'image » sans fichier en JPEG, « Fichier » inchangé, première image = vignette `/thumb`, message d'erreur unique pour 503, 429 et réseau) ; résultats des essais à la main (iPhone `GifSendTests`, Mac, web, APK) ; le rappel du spec (8f25190) : demander la clé de production Klipy une fois le sélecteur en service ; une phrase BIJE inventée pour la fonctionnalité ; et à la fin :

```
🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd
```

Ne pas fusionner : attendre la demande explicite de Justin pour cette PR.

---

## Self-review (fait en écrivant ce plan)

- **Couverture du spec, partie « Apps »** : entrée « GIF » du menu « + », pas en modification (tâches 7, 9, 13) ; feuille sur iPhone et Android, panneau sur Mac et web, 2 ou 3 colonnes (idem) ; « Rechercher sur KLIPY », logo officiel à côté du champ, libellé « Propulsé par KLIPY », pas de filigrane (idem, et Global Constraints) ; tendances sans texte, 400 ms, annulation (tâches 4, 8, 12) ; page suivante en bas (idem) ; aperçus `/gifs/preview/{id}` avec le jeton (tâches 3, 9, 12) ; toucher envoie, ferme, garde le brouillon, applique la réponse (tâches 3, 7, 9, 12, 13) ; bulle en attente avec l'aperçu, `purpose=gif` puis `kind=image`, mêmes reprises (tâches 3, 8, 12) ; erreurs « indisponible » et « Aucun GIF trouvé » (tâches 4, 8, 12 et interfaces) ; ses propres GIF tels quels, 15 Mo annoncés avant l'envoi (tâches 2, 9, 13) ; bulle en boucle, badge, taille par `image`, vignette pendant le chargement (tâches 5, 6, 9, 13) ; 3 à la fois (tâches 5, 6, 8, 9, 12, 13) ; « Réduire les animations » (tâches 6, 9, 13) ; visionneuse et « Enregistrer » d'origine (tâches 1, 6, 9, 11, 13) ; aperçus « GIF » (tâches 1, 8, 11) ; Android 8 et WebP fixe (tâche 13) ; tests unitaires et parcours de bout en bout (tâches 7 et 10) ; `docs/fonctionnalites.md` (tâche 14).
- **Tranché ici** : « Ce GIF est trop grand (1 024 px de côté au plus) » ; 15 000 000 octets ; la première image d'une bulle est la vignette `/thumb` ; la grille aussi est figée avec « Réduire les animations » (web : `StillImage` sur un canvas ; un GIF à soi en attente sur le web joue quand même) ; une seule erreur affichée pour 503, 429, réseau et le reste ; échec d'une page suivante : la liste reste, plus de pages ; « Fichier » envoie toujours un GIF comme fichier ; Mac « Coller l'image » sans fichier reste en JPEG ; l'étoile des stats (`StarMessage`, sans `image`) garde « 📷 ».
- **Types** : `ImageDTO`/`ImageDto`/`MessageImage`, `GifItem`, `GifPage` (`hasNext`/`has_next`), `AnimatedImageInfo`, `AnimatedImageSniffer` (`sniff`, `check`) / `sniffAnimated` + `animatedProblem`, `AnimatedSlots` (`order`, `playing`) / `animatedOrder` + `playingAnimated`, `BubbleImageSize.fitted` / `bubbleImageSize`, `GifSearchModel` / `GifSearch` (`start`, `search`, `loadMore`), `GifText` / `GIF_TEXT`, `pendingGifId`, `enqueueGif`, `sendGif`, `uploadGif`, `gifsTrending`, `gifsSearch` ont les mêmes rôles et des noms alignés sur les trois clients.

# Android, partie 1 : socle — plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Un projet Android qui se construit, avec `:kit` (équivalent de BijeKit) complet et testé, une CI, un APK signé publiable, et une app qui se connecte et affiche la liste des conversations.

**Architecture:** Gradle, modules `:kit` (bibliothèque Android, sans Compose) et `:app` (Compose). Chaque unité de `:kit` est un portage de son équivalent BijeKit ; la référence est le code Swift et ses tests (`ios/BijeKit/Sources/BijeKit/…`, `ios/BijeKit/Tests/BijeKitTests/…`), dont on reprend les cas de test.

**Tech Stack:** AGP 9.4.1 (Kotlin intégré), Kotlin 2.4.20, Gradle 9.8, KSP 2.3.12, Compose BOM 2026.09.00, Room 2.8.5, OkHttp 5.5.0, kotlinx.serialization 1.11.0, coroutines 1.11.0, Coil 3.6.3, Robolectric 4.17, JUnit 4, MockWebServer (OkHttp).

**Spec:** `docs/superpowers/specs/2026-10-06-android-client-design.md`

## Global Constraints

- `applicationId` / namespace `com.riento.bije` (app), `com.riento.bije.kit` (kit). `minSdk` 26, `compileSdk`/`targetSdk` 36. JDK 21 (celui d'Android Studio).
- Le serveur ne change pas. Contrat : `docs/superpowers/research/2026-09-30-server-api.md`, exemples `contract/fixtures/`.
- Clés JSON inconnues et types d'événements inconnus ignorés (`ignoreUnknownKeys = true`, événement `Unknown`).
- Textes de l'interface en français, identiques à l'iPhone. Code et commits en anglais.
- Tests de `:kit` sur la JVM : `cd android && ./gradlew :kit:testDebugUnitTest`.
- Rien ne pilote la souris ou le clavier du Mac. L'émulateur peut tourner (il ne prend pas la main).

## Review Focus

- Snapshot après envoi en attente : un message local `local:<clientId>` doit être remplacé, jamais dupliqué, quand le serveur le renvoie (même `client_id`).
- Événement sur une conversation inconnue : resynchro depuis 0 sans vider le cache ni la file d'envoi.
- Erreur 401 pendant la synchro : retour à l'accueil, jeton effacé ; pas de boucle de reconnexion.
- Jeton illisible après réinstallation ou restauration (clé Keystore disparue) : session considérée absente, pas de plantage.
- JSON du serveur avec un champ nouveau ou `null` partout où le contrat le permet : décodage sans erreur.

---

### Task 1: Projet Gradle et CI de PR

**Files:** `android/settings.gradle.kts`, `android/build.gradle.kts`, `android/gradle.properties`, `android/gradle/libs.versions.toml`, `android/gradle/wrapper/*`, `android/gradlew*`, `android/kit/build.gradle.kts`, `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`, `android/app/src/main/java/com/riento/bije/MainActivity.kt`, `android/.gitignore`, `.github/workflows/android.yml`.

- [ ] Wrapper Gradle 9.8 (`gradle wrapper` via la distribution téléchargée), catalogue de versions avec la stack ci-dessus.
- [ ] `:kit` : `com.android.library`, plugins sérialisation et KSP, Room avec `room.schemaLocation` = `android/kit/schemas` (schémas versionnés).
- [ ] `:app` : `com.android.application`, Compose, `MainActivity` qui affiche « Bije ». Icône de lancement depuis `docs/brand/bije-logo.svg` (vecteur adaptatif).
- [ ] Un test JVM trivial dans `:kit` qui échoue puis passe (vérifie la chaîne de test).
- [ ] `android.yml` : sur PR touchant `android/**`, `contract/**` ou le workflow : JDK 21 (temurin), `./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest :app:assembleDebug lint`. Actions épinglées par SHA comme `server.yml`.
- [ ] Vérifier : `./gradlew assembleDebug` OK ; l'APK s'installe et s'ouvre sur l'émulateur (`adb install`, capture d'écran).
- [ ] Commit `build(android): Gradle project with kit and app modules`.

### Task 2: Modèles et contrat

**Files:** `kit/src/main/java/com/riento/bije/kit/model/{Dtos,Events,Requests,Json,Timestamp}.kt`, test `kit/src/test/.../model/ContractFixturesTest.kt`.

**Produces:** `BijeJson` (instance `Json`), DTO `UserDto`, `ConversationDto`, `MemberDto`, `MessageDto`, `ReactionDto`, `SessionDto`, `DeviceDto`, `UploadDto`, `FolderDto`, `QuickReactionsDto`, `LeaderboardDto`, `MyStatsDto`, `SummaryDto`, `ReadDto`, `SyncResponse` (snapshot ou événements), `SyncEvent` (scellée, avec `Unknown`), `WsFrame` (scellée), `ErrorDto`, `WebSessionDto` non nécessaire ; requêtes. Dates : `Instant` (format RFC 3339 avec ou sans fractions, comme `Timestamp.swift`).

- [ ] Test d'abord : pour chaque fichier de `contract/fixtures/*.json` (lu par chemin relatif `../../contract/fixtures`, via une propriété système posée dans `kit/build.gradle.kts`), décoder vers le type attendu ; une table fichier → décodeur couvre tous les fichiers, et un fichier sans entrée fait échouer le test. Cas en plus repris de `ios/BijeKit/Tests/BijeKitTests/*Decoding*` : type d'événement inconnu → `Unknown`, clé inconnue ignorée.
- [ ] Implémenter en portant `DTOs.swift`, `Events.swift`, `Requests.swift`, `Timestamp.swift`.
- [ ] Commit `feat(android): API models decoding the shared contract fixtures`.

### Task 3: Client HTTP

**Files:** `kit/.../net/{ApiClient,HttpApiClient,ApiError,Multipart}.kt`, test `HttpApiClientTest.kt` (MockWebServer).

**Produces:** `interface ApiClient` avec une méthode `suspend` par route utilisée par `APIClient.swift` (mêmes noms en camelCase), `class HttpApiClient(baseUrl: () -> HttpUrl, token: () -> String?, client: OkHttpClient)`, `sealed class ApiError { Http(status, code, message), Network, Decoding }` avec `isPermanent` (4xx sauf 401, 408, 429 ; 413 compris).

- [ ] Tests d'abord : en-tête `Authorization: Bearer`, corps JSON des requêtes, décodage, erreur du contrat → `ApiError.Http` avec `code`, téléversement multipart (`purpose`, type `image/jpeg`), `isPermanent` pour 400, 401, 408, 413, 429, 500.
- [ ] Implémenter en portant `HTTPAPIClient.swift`, `Multipart.swift`, `APIError.swift`.
- [ ] Commit `feat(android): HTTP API client`.

### Task 4: Cache Room

**Files:** `kit/.../store/{Entities,Daos,BijeDatabase,Store,StoreSnapshot,StoreEvents,StoreOutbox,StoreFolders,StoreQuickReactions,Queries}.kt`, tests Robolectric `StoreSnapshotTest`, `StoreEventsTest`, `QueriesTest`.

**Produces:** `class Store(db: BijeDatabase)` avec `applySnapshot`, `applyEvents` (retourne `NeedsFullResync` si conversation inconnue), `cursor`, `reset(keepOutbox)`, et les requêtes en `Flow` de `Queries.swift` (`conversationRows`, `messages(conversationId)`, `members`, `reactions`, `unreadCount`…).

- [ ] Schéma Room = `Schema.swift` après toutes ses migrations (version 1 côté Android, pas d'historique à reprendre). Dates en millisecondes.
- [ ] Tests d'abord, repris de `StoreTests`, `StoreEventsTests`, `QueriesTests` de BijeKit (et règles de la section 7 du relevé) : snapshot qui supprime les conversations absentes et garde l'historique plus ancien ; `message.updated` et `reaction.set` ignorés si message inconnu ; `read.updated` jamais en arrière ; `member.removed` de moi supprime la conversation ; message reçu avec `client_id` remplace l'envoi local.
- [ ] Implémenter.
- [ ] Commit `feat(android): Room cache mirroring BijeKit's store`.

### Task 5: Synchronisation et file d'envoi

**Files:** `kit/.../sync/{SyncEngine,Outbox}.kt`, tests `SyncEngineTest`, `OutboxTest` (faux `ApiClient` en mémoire, vraie base Robolectric).

**Produces:** `SyncEngine(api, store).sync(): SyncResult` (au plus 2 `sync_reset`, resynchro depuis 0 sur conversation inconnue, sans vider), `Outbox(api, store).enqueueText/enqueueImage/flush/retry/discard`.

- [ ] Tests d'abord, repris de `SyncEngineTests` et `OutboxTests` (relevé, sections 7 et 8).
- [ ] Implémenter.
- [ ] Commit `feat(android): sync engine and outbox`.

### Task 6: Temps réel

**Files:** `kit/.../net/WebSocketClient.kt`, `kit/.../realtime/{RealtimeState,Connectivity,ReadThrottle,ReadMarker}.kt`, tests.

- [ ] Tests d'abord : trames `poke`, `typing`, `presence`, `pong` décodées ; ping toutes les 30 s ; attente de reconnexion 1, 2, 4… 30 s, remise à 1 s après succès (horloge injectée) ; état « écrit… » qui expire comme `RealtimeState.swift` ; `ReadThrottle` comme BijeKit.
- [ ] Implémenter (OkHttp WebSocket, `Authorization` sur la requête de connexion).
- [ ] Commit `feat(android): WebSocket and realtime state`.

### Task 7: Session

**Files:** `kit/.../session/{TokenStore,SessionController,LiveSession,LiveSessionActions,Validation,InviteCode,AppConfig}.kt`, tests.

**Produces:** `TokenStore` (jeton chiffré AES-GCM par une clé du Keystore Android, stocké en `SharedPreferences` ; interface pour les tests), `SessionController` (état `SignedOut | SignedIn(session)`, connexion, inscription, déconnexion, URL du serveur), `LiveSession` (orchestration : synchro, socket, file d'envoi, actions de `LiveSession+Actions.swift`).

- [ ] Tests d'abord : `Validation` et `InviteCode` (cas de `ValidationTests`, `InviteCodeTests`) ; 401 pendant la synchro → `SignedOut` et jeton effacé ; jeton illisible → `SignedOut`.
- [ ] Implémenter.
- [ ] Commit `feat(android): session and live session`.

### Task 8: Logique de présentation

**Files:** `kit/.../presentation/*.kt` (un fichier par fichier de `Presentation/`, sauf ce qui est propre à Apple : `ComposerReturnKey`, `ImagePaste` côté Mac), tests un par un.

- [ ] Pour chaque fichier : porter les tests de `ios/BijeKit/Tests/BijeKitTests/<Nom>Tests.swift` d'abord, les voir échouer, porter le code. Dates en `fr-FR`, fuseau injecté (`Europe/Paris` dans les tests). Longueurs en graphèmes (`BreakIterator`).
- [ ] Commits par groupe : `feat(android): markdown and mentions`, `feat(android): message layout, texts and dates`, `feat(android): reactions, quick reactions, stats and unread`.

### Task 9: Préparation des images

**Files:** `kit/.../media/ImagePreparer.kt`, test Robolectric.

- [ ] Tests d'abord : image 4000×3000 → JPEG 2048×1536 ; petite image non agrandie ; rotation EXIF appliquée ; PNG converti en JPEG.
- [ ] Implémenter (`BitmapFactory`, `ExifInterface`).
- [ ] Commit `feat(android): image preparation`.

### Task 10: App minimale

**Files:** `app/.../AppServices.kt`, `app/.../ui/theme/*`, `app/.../ui/onboarding/OnboardingScreen.kt`, `app/.../ui/list/ConversationListScreen.kt`, `app/src/debug/res/xml/network_security_config.xml`, tests Compose Robolectric.

- [ ] Tests d'abord : accueil (connexion, inscription, erreurs affichées comme sur l'iPhone) et liste (titre, aperçu, heure, pastille) sur des données en mémoire.
- [ ] Implémenter, thème clair et sombre depuis `Theme.swift`.
- [ ] Vérifier à la main sur l'émulateur contre un serveur local (`http://10.0.2.2:8080`) avec Tom : connexion, liste, temps réel (un message de Tom par l'API apparaît).
- [ ] Commit `feat(android): sign-in and conversation list`.

### Task 11: APK signé et release

**Files:** `.github/workflows/android.yml` (job `release`), `android/app/build.gradle.kts` (signature depuis variables d'environnement), `android/README.md`.

- [ ] Signature : `signingConfigs.release` lit `BIJE_KEYSTORE_FILE`, `BIJE_KEYSTORE_PASSWORD`, `BIJE_KEY_ALIAS`, `BIJE_KEY_PASSWORD` ; absent → pas de signature de release (build local inchangé).
- [ ] Job `release` sur push `main` (chemins `android/**`) et `workflow_dispatch` : secrets absents → échec avec message « secrets de signature manquants » ; sinon `assembleRelease` avec `versionCode = GITHUB_RUN_NUMBER`, release `android-<n>` avec l'APK (`gh release create`).
- [ ] Générer la clé (`keytool`, RSA 4096, validité 30 ans) dans le scratchpad, vérifier qu'un APK signé localement s'installe ; la clé n'entre jamais dans le repo.
- [ ] `android/README.md` : outillage, émulateur, serveur local, tests, publier une version, secrets à ajouter.
- [ ] Commit `ci(android): signed APK release`.

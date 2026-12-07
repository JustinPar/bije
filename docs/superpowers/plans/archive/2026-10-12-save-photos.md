# Enregistrer les photos (#93) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Enregistrer la photo d'un message (ou une photo ouverte en plein écran) sur chaque client, avec le geste de la plateforme.

**Architecture:** Pas de changement serveur ni d'API : `GET /media/{id}` sert déjà l'original, toujours en JPEG. Chaque client récupère ces octets avec son authentification habituelle et les enregistre tels quels. Une règle commune (nom du fichier, messages concernés) est écrite dans chaque kit et testée.

**Tech Stack:** SwiftUI + Photos + AppKit (`NSSavePanel`, `Transferable`) ; Svelte ; Kotlin/Compose + MediaStore.

**Spec:** issue #93 (pas de spec séparée, décisions prises dans la conversation du 12 octobre 2026).

## Global Constraints

- Point d'entrée : bouton dans la visionneuse plein écran, et « Enregistrer la photo » dans le menu des messages photo.
- Nom du fichier : `Bije-AAAA-MM-JJ-HHMMSS.jpg`, heure locale, date du message (date du moment pour une photo de profil, qui n'a pas de message).
- Octets enregistrés tels que servis par `GET /media/{id}` (JPEG), sans recompression.
- iPhone : bibliothèque Photos, permission d'ajout seul (`NSPhotoLibraryAddUsageDescription`).
- Android : galerie (MediaStore, `Pictures/Bije`) ; avant Android 10, permission `WRITE_EXTERNAL_STORAGE` (maxSdkVersion 28).
- Web : téléchargement du navigateur (`<a download>`, même origine, cookie de session).
- Mac : `NSSavePanel` (entitlement `files.user-selected.read-write`), et glisser la photo hors de l'app (bulle et visionneuse).
- Menu : seulement sur un message photo acquitté, non supprimé, avec un `media_id`.

## Review Focus

- Photo en cours d'envoi ou en échec (pas de `media_id` serveur) : pas d'entrée « Enregistrer ».
- Permission Photos refusée sur iPhone : message d'erreur clair, pas d'échec silencieux.
- Réseau coupé pendant le téléchargement : erreur affichée, rien d'enregistré.
- Annulation de la fenêtre d'enregistrement sur Mac : rien ne se passe, pas d'erreur.
- Photo de profil ouverte dans la visionneuse : le bouton marche aussi (nom daté du moment).

---

### Task 1: Règle commune dans les trois kits

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/SavedPhoto.swift`, test `ios/BijeKit/Tests/BijeKitTests/SavedPhotoTests.swift`
- Create: `android/kit/src/main/java/com/riento/bije/kit/presentation/SavedPhoto.kt`, test `android/kit/src/test/java/com/riento/bije/kit/presentation/SavedPhotoTest.kt`
- Modify: `web/src/lib/logic/menu.ts` (+ `save`, `savedPhotoName`), `web/src/lib/logic/menu.test.ts`

**Interfaces (produits) :**
- Swift : `SavedPhoto.fileName(for date: Date, timeZone: TimeZone = .current) -> String` ; `SavedPhoto.mediaId(of message: MessageRecord) -> String?` (kind `image`, non supprimé, `mediaId` présent).
- Kotlin : `SavedPhoto.fileName(at: Instant, zone: ZoneId = ZoneId.systemDefault()): String` ; `SavedPhoto.mediaId(message: MessageRecord): String?`.
- TS : `savedPhotoName(date: Date): string` (heure locale) ; `MenuActions.save: boolean`.

- [ ] Tests : `2026-10-12T14:30:05Z` en `Europe/Paris` → `Bije-2026-10-12-163005.jpg` ; mois et heures sur deux chiffres ; `mediaId` nil pour un texte, une photo supprimée, une photo sans `mediaId`.
- [ ] Implémenter, lancer `swift test` (ios/BijeKit), `./gradlew :kit:test`, `npm test` (web). Commit.

### Task 2: iPhone et Mac : enregistrer

**Files:**
- Create: `ios/Bije/Platform/PhotoSaver.swift` : `PhotoSaver.save(mediaId:fileName:baseURL:) async throws -> Bool` (vrai si enregistrée ; faux si annulé sur Mac). Octets par `ImagePipeline.shared.data(for:)` (chargeur authentifié). iPhone : `PHPhotoLibrary.requestAuthorization(for: .addOnly)` puis `PHAssetCreationRequest.forAsset().addResource(with: .photo, data:)` avec `originalFilename`. Mac : `NSSavePanel` (`nameFieldStringValue`, type JPEG), écriture des octets.
- Modify: `ios/project.yml` (`NSPhotoLibraryAddUsageDescription`), `ios/Bije/Bije-macOS.entitlements` et `Bije-macOS-local.entitlements` (read-only → read-write).
- Modify: `MessageMenuOverlay.swift` (`Kind.save`), `ConversationView.swift` (`menuActions` : « Enregistrer la photo », « … » sur Mac), `PhotoViewer.swift` (bouton, `date` optionnelle), `ConversationDetailsView.swift` (visionneuse de l'avatar).
- Retour : iPhone, bandeau « Photo enregistrée » 2 s ; erreurs dans l'alerte existante (`run(reportingTo:)`), permission refusée → « Autorise Bije à ajouter des photos dans Réglages. »

- [ ] Implémenter, `xcodegen`, build iOS simulateur et macOS, essai à la main sur simulateur (menu + visionneuse). Commit.

### Task 3: Mac : glisser la photo hors de l'app

- `Transferable` `DraggedPhoto(mediaId:fileName:baseURL:)` avec `FileRepresentation(exportedContentType: .jpeg)` : écrit les octets dans un dossier temporaire au nom `fileName`, renvoie `SentTransferredFile`.
- `.draggable(...)` sur la photo de la bulle et de la visionneuse, Mac seulement (`#if os(macOS)`).
- [ ] Build macOS, essai à la main (glisser vers le bureau) après accord de l'utilisateur. Commit.

### Task 4: Web

- `MessageMenu.svelte` : « Enregistrer la photo » si `actions.save` ; `ConversationView.svelte` : déclenche `<a href="/media/{id}" download={savedPhotoName(date)}>` créé à la volée.
- `PhotoViewer.svelte` : bouton « Enregistrer » (lien `download`), `date` optionnelle.
- [ ] `npm test`, `npm run check`, `npm run build`, essai dans le navigateur contre un serveur local. Commit.

### Task 5: Android

- `ApiClient.media(id: String): ByteArray` (`GET /media/{id}`, authentifié), `FakeApiClient` mis à jour.
- `app/.../ui/conversation/PhotoSaver.kt` : `MediaStore.Images` avec `RELATIVE_PATH = Pictures/Bije` et `IS_PENDING` (API 29+) ; avant, permission `WRITE_EXTERNAL_STORAGE` demandée puis insertion classique. Manifest : permission `maxSdkVersion="28"`.
- Menu (« Enregistrer la photo ») et bouton de la visionneuse ; Toast « Photo enregistrée » ou erreur.
- [ ] `./gradlew :kit:test :app:testDebugUnitTest :app:assembleDebug`, essai sur émulateur. Commit.

### Task 6: Docs et PR

- `docs/fonctionnalites.md` : ligne « Enregistrer une photo (#93) » (U+00A0 avant les deux-points, comme le reste du fichier).
- `docs/superpowers/research/2026-10-06-bijekit-logic-for-web.md` : règle `SavedPhoto`.
- PR vers `develop`, « Closes #93 ».

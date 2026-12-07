# Client Mac, partie 1 (l'app démarre et on discute) : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** L'app Bije se construit pour macOS depuis la même cible que l'iPhone et s'utilise au clavier et à la souris sur un Mac : liste et conversation côte à côte, défilement dans le bon sens, menu d'un message au clic droit, Entrée pour envoyer.

**Architecture:** Une seule cible `Bije` (`supportedDestinations: [iOS, macOS]`). Les écarts de plateforme vivent dans `ios/Bije/Platform/` (adaptateurs et modificateurs neutres). Sur Mac, la racine est une `NavigationSplitView` qui réutilise le contenu de la liste ; l'iPhone garde sa pile. La règle « lu seulement au premier plan » vit dans `BijeKit` (`LiveSession.markSeen`).

**Tech Stack:** SwiftUI (iOS 17, macOS 14, SDK 27), AppKit pour les points sans équivalent SwiftUI, GRDB, Nuke, XcodeGen 2.46, XCTest.

**Spec:** `docs/superpowers/specs/2026-10-03-macos-client-design.md`. Règles : `docs/superpowers/specs/2026-10-03-client-parity-design.md`.

**Partie 2 (plan séparé, plus tard)** : push sur Mac (il faut la signature de l'équipe de Justin), tests UI Mac, scripts Xcode Cloud, colonne Mac du tableau des fonctionnalités à la sortie TestFlight Mac. Les photos par fichier, glisser-déposer, collage et ⌘V, et l'icône Mac, ont été faites dans cette partie.

## Global Constraints

- L'iPhone ne change pas : mêmes écrans, mêmes comportements. Toute différence passe par `#if os(macOS)` / `#if os(iOS)` dans `ios/Bije/Platform/` ou dans le conteneur concerné.
- Code, identifiants et commits en anglais, textes visibles en français (tutoiement). Commits terminés par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Ajout par chemin, jamais `git add -A`.
- Vérification de chaque tâche : `cd ios && xcodegen generate`, puis les deux constructions :
  - iPhone : `xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'generic/platform=iOS Simulator' build`
  - Mac (signature locale, sans compte) : `xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=macOS' CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= build`
  - et `cd ios/BijeKit && swift test`.
- Sur ce Mac, aucun compte Apple : l'app Mac se signe en local (`CODE_SIGN_IDENTITY=-`). Pas de droit push sur Mac dans cette partie (il exige un profil de l'équipe).
- Le trousseau reste celui d'aujourd'hui (pas de `kSecUseDataProtectionKeychain`) : le trousseau moderne exige une signature d'équipe.

## Décisions prises ici

- **Réglages** : une feuille, comme sur l'iPhone, ouverte par le bouton de la barre d'outils ou ⌘,. La scène Réglages du Mac (spec section 4) demanderait de recâbler la session dans une seconde scène : reporté.
- **Menu d'un message** : sur Mac, un menu contextuel natif au clic droit (réactions rapides, « Autre réaction… », puis les actions). L'appui long et sa surcouche plein écran restent à l'iPhone.
- **Liste des messages** : retournée sur iPhone, à l'endroit sur Mac (le retournement inverse la molette et le trackpad), ancrée en bas.
- **Lecture** : `LiveSession.markSeen` ne marque rien tant que la session est en arrière-plan ; au retour, toutes les lectures retenues partent (`sendReadsHeldInBackground`), y compris celles de conversations quittées entre-temps.
- **Premier plan sur Mac** : suivi par `MacAppDelegate` (`MacForeground`). En direct (WebSocket ouvert) dès que la fenêtre est visible et l'écran déverrouillé ; lu seulement si l'app est en plus active (`SessionController.readsHeld`, `LiveSession.holdReads`). Décidé avec Jérémy le 2026-10-04 après essai (révise la spec section 5) et vérifié à la main : lu en direct au premier plan, en direct mais non lu fenêtre visible derrière une autre app, lu au retour.
- **Liste Mac collée au bas** (`BottomFollow`) : les photos ne prennent leur hauteur qu'une fois chargées (le serveur n'envoie pas leurs dimensions) ; la liste revient en bas quand elle grandit alors que le bas était visible. Envoyer les dimensions dans l'API éviterait le saut : amélioration possible.
- **Session en Debug sur Mac** : la signature locale change à chaque compilation et le trousseau refuse l'élément précédent ; en Debug sur Mac seulement, le jeton est gardé dans un fichier du conteneur (`DevFileTokenStore`). Release garde le trousseau actuel. Le trousseau moderne (`kSecUseDataProtectionKeychain`, spec section 3) exige la signature de l'équipe : à reprendre en partie 2.
- **⌘V** : envoie l'image du presse-papiers seulement si c'est clairement une image (`ImagePaste`), depuis le champ de saisie ou sans champ actif, jamais pendant une modification de message.

## Reporté (relecture du 2026-10-04)

- Maj+Entrée ajoute le retour à la ligne en fin de texte, pas au curseur.
- « Coller l'image » d'un PDF copié envoie son icône ; les gros fichiers sont lus sur le fil principal.
- ⌘N, ⌘, et l'ouverture depuis une notification vivent dans la barre latérale : barre repliée, ils ne répondent plus.
- La conversation ouverte n'est pas retenue d'une relance à l'autre.
- L'avertissement de compilation sur la fermeture stockée dans l'environnement (`closeConversation`).
- Spec section 7 : Entrée pendant une composition (touche morte, méthode de saisie) non vérifiée.

## Review Focus

1. L'iPhone se construit et ses tests UI passent toujours (régression).
2. Une fenêtre Mac en arrière-plan ne marque pas lus les messages qui arrivent.
3. Le défilement Mac va dans le bon sens et s'ouvre sur le dernier message.
4. Une notification ou une nouvelle conversation sélectionne la bonne conversation dans la colonne de droite.
5. Entrée envoie, Maj+Entrée va à la ligne, un champ vide n'envoie rien.

---

### Task 1 : La cible se construit pour macOS

**Files:** `ios/project.yml`, nouveau `ios/Bije/Bije-macOS.entitlements`, nouveau `ios/Bije/Platform/Platform.swift`, et les fichiers qui utilisent UIKit ou des modificateurs propres à iOS (liste établie par `grep`, voir l'étape 2).

- [ ] **Step 1 : constater l'échec.** Ajouter à `project.yml` : `options.deploymentTarget.macOS: "14.0"`, pour la cible `Bije` `platform: auto` et `supportedDestinations: [iOS, macOS]`, `LSApplicationCategoryType: public.app-category.social-networking` dans `info.properties`, et le réglage `CODE_SIGN_ENTITLEMENTS[sdk=macosx*]: Bije/Bije-macOS.entitlements` (bac à sable, accès réseau sortant, fichiers choisis par l'utilisateur en lecture). Lancer la construction Mac : échec sur `UIKit`.
- [ ] **Step 2 : adaptateurs.** `Platform.swift` fournit `PlatformImage` (UIImage/NSImage) et `Image(platformImage:)`, `Pasteboard.copy(_:)`, `DeviceInfo.name`, `Keyboard.dismiss() -> Bool`, et les modificateurs neutres `inlineNavigationTitle()`, `noAutocapitalization()`, `urlKeyboard()`, `dismissesKeyboardInteractively()`, `coverOrSheet(item:onDismiss:content:)`, `listSearchable(text:prompt:)`, et `ToolbarItemPlacement.leadingBar` / `.trailingBar`. Remplacer chaque usage relevé par `grep -rnE "UI[A-Z]|fullScreenCover|navigationBarTitleDisplayMode|topBar(Leading|Trailing)|textInputAutocapitalization|keyboardType|scrollDismissesKeyboard|navigationBarDrawer|EditButton" ios/Bije`.
- [ ] **Step 3 : ce qui n'existe que sur iPhone.** `Haptics`, `CameraPicker` (absent sur Mac : `isAvailable` faux, `cameraCapture` neutre), `SwipeToReplyModifier` (neutre sur Mac), `EmojiTextField` (sur Mac, un champ normal qui ouvre la palette de caractères), `AppDelegate` et `UIKitBackgroundActivity` sous `#if os(iOS)` ; un `MacAppDelegate` minimal ; `BijeApp` choisit l'adaptateur de délégué selon la plateforme ; couleurs dynamiques via `NSColor(name:dynamicProvider:)` ; `#available(iOS 26, *)` complétés par `macOS 26`.
- [ ] **Step 4 : vérifier.** Les deux constructions passent, `swift test` passe.
- [ ] **Step 5 : commit** `feat(ios): build the app for macOS from the same target`.

### Task 2 : Cycle de vie Mac et règle de lecture

**Files:** `ios/BijeKit/Sources/BijeKit/Session/LiveSession+Actions.swift`, `ios/BijeKit/Tests/BijeKitTests/SessionTests.swift`, `ios/Bije/App/BijeApp.swift`, `ios/Bije/App/AppServices.swift`, `ios/Bije/App/MacAppDelegate.swift`.

- [ ] **Step 1 : test qui échoue** dans `SessionTests` :

```swift
    func testReadSeenInTheBackgroundIsSentOnlyBackInTheForeground() async throws {
        live.start()
        live.openConversationId = "g"
        live.enterBackground()
        live.markSeen(conversationId: "g", seq: 12)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(api.reads.isEmpty, "a window in the background must not mark messages read")
        live.enterForeground()
        await waitUntil("sent back in the foreground") { self.api.reads.count == 1 }
        XCTAssertEqual(api.reads.map(\.1), [12])
    }
```

- [ ] **Step 2 : l'implémenter.** Dans `markSeen`, après la mise à jour de `offeredReads`, ne rien envoyer si `inBackground`.
- [ ] **Step 3 : Mac.** Fenêtre unique (`Window("Bije", id: "main")`), l'app reste ouverte quand on la ferme, un clic sur le Dock la rouvre. `services.setActive` suit `NSApplication.didBecomeActive` / `didResignActive` (pas `scenePhase`). `AppServices` lit `NSApplication.shared.isActive` au lancement. Pas d'enregistrement push sur Mac dans cette partie.
- [ ] **Step 4 : vérifier** (`swift test` dont le nouveau test, deux constructions) et **commit** `feat(ios): Mac lifecycle, and no read while in the background`.

### Task 3 : Fenêtre à deux colonnes

**Files:** `ios/Bije/Screens/ConversationListView.swift`, `ios/Bije/Screens/RootView.swift`, nouveau `ios/Bije/Screens/MacRootView.swift`, `ios/Bije/Screens/ConversationView.swift`.

- [ ] **Step 1 :** extraire de `ConversationListView` le contenu (liste, recherche, barre d'outils, feuilles, observation) dans `ConversationListContent`, paramétré par `open: (String) -> Void` et une sélection facultative. L'iPhone garde `NavigationStack(path:)` autour, à l'identique.
- [ ] **Step 2 :** `MacRootView` : `NavigationSplitView` ; à gauche le contenu de la liste avec sélection ; à droite `NavigationStack { ConversationView(conversationId:).id(id) }` ou « Choisis une conversation ». Une notification touchée, une conversation créée ou démarrée depuis la recherche change la sélection. Une conversation quittée ou disparue vide la sélection (environnement `closeConversation`, appelé là où l'écran fait `dismiss()`).
- [ ] **Step 3 :** détails de conversation dans un inspecteur sur Mac (`.inspector`), ⌘N pour une nouvelle conversation, ⌘, pour les réglages.
- [ ] **Step 4 : vérifier** (deux constructions) et **commit** `feat(ios): two-column window on the Mac`.

### Task 4 : Liste des messages à l'endroit sur Mac

**Files:** `ios/Bije/Screens/ConversationView.swift`, `ios/Bije/Platform/Platform.swift`.

- [ ] **Step 1 :** un seul point de vérité `ListFlip.isFlipped` (vrai sur iPhone, faux sur Mac) et un modificateur `flippedForList()` (retournement sur iPhone, rien sur Mac) qui remplace chaque `scaleEffect(x: 1, y: -1)` du fichier.
- [ ] **Step 2 :** sur Mac, lignes dans l'ordre chronologique, enfants d'une ligne dans l'ordre visuel (jour, « non lus », message), `defaultScrollAnchor(.bottom)`, et « revenir au dernier message » ancré en bas.
- [ ] **Step 3 : vérifier** (deux constructions) et **commit** `feat(ios): upright message list on the Mac`.

### Task 5 : Menu d'un message au clic droit, visionneuses en feuille

- [ ] **Step 1 :** sur Mac, pas d'appui long ; `contextMenu` sur la bulle : réactions rapides, « Autre réaction… », séparateur, puis les actions de `menuActions(for:)` (destructives en rouge).
- [ ] **Step 2 :** visionneuse photo, avatar en grand, menu plein écran : `coverOrSheet` (plein écran sur iPhone, feuille à la taille de la fenêtre sur Mac).
- [ ] **Step 3 : vérifier** et **commit** `feat(ios): right-click message menu on the Mac`.

### Task 6 : Entrée envoie

**Files:** nouveau `ios/BijeKit/Sources/BijeKit/Presentation/ComposerReturnKey.swift` et son test, `ios/Bije/Screens/ComposerView.swift`.

- [ ] **Step 1 : test qui échoue** : `ComposerReturnKey.outcome(shift:option:)` vaut `.send` sans modificateur, `.newline` avec Maj ou ⌥.
- [ ] **Step 2 :** l'implémenter ; sur Mac, `onKeyPress(.return)` sur le champ : `.send` appelle l'envoi (rien si le champ est vide), `.newline` insère un retour à la ligne.
- [ ] **Step 3 : vérifier** et **commit** `feat(ios): Return sends on the Mac`.

### Task 7 : Lancer l'app sur ce Mac

- [ ] Construire en Debug pour macOS (signature locale), lancer l'app, se connecter avec le compte de Jérémy sur `http://localhost:8080`, ouvrir la conversation avec Tom, envoyer un message, vérifier qu'il arrive côté Tom (API) et qu'une réponse de Tom s'affiche en direct.
- [ ] Régression iPhone : `xcodebuild test -project ios/Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests` (le test de fumée est ignoré sans invitation).

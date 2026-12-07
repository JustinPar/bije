# Réglages d'une conversation revus : clients (2/2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** l'écran d'infos d'une conversation suit la nouvelle organisation sur iPhone, Mac, web et Android, avec l'interrupteur « Agents IA externes ».

**Architecture:** par client, d'abord le modèle (champ `agents_blocked` sur la conversation et sur le membre, requête, action de session, tests), puis l'écran. Les pages Classement et Réactions rapides deviennent des pages poussées depuis l'écran d'infos.

**Tech Stack:** SwiftUI + BijeKit (GRDB), Svelte 5 + TypeScript, Kotlin + Compose.

**Spec:** `docs/superpowers/specs/2026-10-20-conversation-settings-redesign-design.md` (partie 2, et partie 1 côté clients). Prérequis : plan `2026-10-20-conversation-settings-1-server.md` fusionné (champs et fixtures). Issue #224.

## Global Constraints

- Ordre de l'écran, vue admin d'un groupe : en-tête (photo, nom ✎, « Groupe privé · N membres », description ✎), rangée **Silence · Classement · Ajouter**, zone **IA** (consigne ✎, mémoire, « Ce que retient l'IA › », Agents IA externes), zone **Groupe** (Groupe public, Rôle des nouveaux membres, Réactions rapides ›), **N membres**, **Quitter le groupe**.
- Vue membre : sans ✎, sans badge 📷, sans Ajouter ; agents en texte « Autorisés » / « Bloqués ».
- Conversation à deux : Silence seul ; zone IA = interrupteur Agents IA externes lié à **mon** `agents_blocked` (ma ligne de membre) ; zone « Conversation » : Réactions rapides.
- Textes, exacts :
  - pied admin : « Désactivé : les agents (Claude, ChatGPT…) branchés par les membres ne voient plus cette conversation. @ia n'est pas concernée. »
  - pied membre si bloqué : « Bloqués par un admin : les agents branchés par les membres ne voient pas cette conversation. »
  - pieds conversation à deux : « Désactivé : ni ton agent ni celui de {nom} ne verront cette conversation. » (personne ne refuse) ; « Ni ton agent ni celui de {nom} ne voient cette conversation. » (je refuse) ; « {nom} a bloqué les agents IA externes : ni ton agent ni le sien ne voient cette conversation. » (seul l'autre refuse).
  - vides : « Ajouter une description », « Ajouter une consigne » (admin seulement ; masqués pour un membre).
- Champ `agents_blocked` absent de la réponse (serveur plus ancien) : ni interrupteur ni état.
- Photo (décision du plan, unifiée) : admin, un toucher ouvre un menu **Voir la photo** (si photo) / Prendre une photo (iPhone, Android) / Choisir dans la photothèque / Choisir un fichier… (Mac, web) / **Retirer la photo** (si photo) ; badge 📷. Membre : un toucher ouvre la visionneuse.
- Silence (décision du plan, unifiée) : bouton de la rangée qui ouvre un menu avec les choix existants (Activées, 8 heures, 1 semaine, Toujours) ; son étiquette est « Silence » quand les notifications sont activées, « En silence » sinon.
- Classement : bouton masqué quand le serveur ne fournit pas les statistiques (état « indisponible » actuel) ; la page garde les états vide et hors ligne existants.
- Réactions rapides : une entrée ; sa page montre « Mes réactions rapides ici » puis, pour un admin de groupe, « Réactions rapides du groupe », chacune en ligne qui pousse l'éditeur existant.
- Description et consigne se modifient séparément (deux éditeurs à un champ, mêmes limites qu'aujourd'hui : `GroupAbout.maxDescription` / `maxAiInstructions` et équivalents).
- Garder les identifiants de test existants quand l'élément survit ; nouveaux identifiants : `info.action.mute`, `info.action.leaderboard`, `info.action.add`, `info.editDescription`, `info.editAiInstructions`, `info.agents` (interrupteur ou état), `info.quickReactions`. Web : mêmes noms en `data-testid`.
- Captures de chaque client (admin, membre, conversation à deux) avant de montrer (règle de relecture visuelle).

## Review Focus

- Groupe sans description ni consigne, vu par un membre : aucune ligne vide, la zone IA ne montre que ce qui existe.
- Conversation à deux où seul l'autre refuse : mon interrupteur reste activé et le pied nomme l'autre.
- Mac : l'en-tête utilise déjà un menu sur la photo ; ne pas le dupliquer.
- Web : Échap ferme d'abord le menu Silence ou photo ouvert, puis la page, puis le panneau (pile de `dismiss()`).
- Serveur plus ancien sans `agents_blocked` : aucun plantage au décodage, interrupteur masqué.

---

### Task 1 : BijeKit (iPhone et Mac), modèle et action

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift` (`ConversationDTO` l. 45-116, `MemberDTO`), `Store/Records.swift` (`ConversationRecord` l. 40-81, `MemberRecord`), `Store/Schema.swift` (migration `v19-agents-blocked` après `v18-polls`, modèle `v15-ai-memory` l. 176), `Store/Queries.swift` (`ConversationDetails` l. 116-158), `Models/Requests.swift` (`UpdateConversationRequest` l. 127-185), `Session/LiveSession+Actions.swift`, `Session/Validation.swift:29`
- Test: `ios/BijeKit/Tests/BijeKitTests/AgentsBlockedTests.swift` (nouveau), `ContractFixturesTests.swift`, `SchemaMigrationTests.swift`

**Interfaces:**
- Produces: `ConversationDTO.agentsBlocked: Bool?`, `MemberDTO.agentsBlocked: Bool?` ; `ConversationDetails.agentsState: AgentsState?` avec `enum AgentsState { case allowed, blockedByGroup, blockedByMe, blockedByOther(name: String) }` (nil si le champ manque) et `ConversationDetails.canSwitchAgents: Bool` (admin de groupe, ou conversation à deux) ; `LiveSession.setAgentsBlocked(conversationId: String, blocked: Bool) async throws` (lance `FeatureUnavailable.agentsBlock` si la réponse ne porte pas le champ).

- [ ] **Step 1 : tests qui échouent** : décodage avec et sans le champ (nil) ; stockage et relecture ; `agentsState` pour les quatre cas (groupe bloqué, à deux bloqué par moi, à deux bloqué par l'autre, autorisé) ; `canSwitchAgents` (membre non admin d'un groupe → false) ; `setAgentsBlocked` envoie `{"agents_blocked":true}` (via `FakeAPIClient`) ; fixtures `conversation` et `conversation_with_members` décodent `agentsBlocked == false`.
- [ ] **Step 2 :** `cd ios/BijeKit && swift test` → FAIL.
- [ ] **Step 3 :** implémenter (champ dans `CodingKeys`, init et `encode` de la requête ; colonnes nullable dans la migration GRDB).
- [ ] **Step 4 :** `swift test` → vert. Commit `feat(ios): agents_blocked in BijeKit (#224)`.

### Task 2 : écran d'infos iPhone et Mac

**Files:**
- Modify: `ios/Bije/Screens/ConversationDetailsView.swift`
- Replace: `ios/Bije/Screens/GroupAboutSheet.swift` par un éditeur à un champ `GroupTextSheet(live:conversationId:field:text:)` avec `enum GroupTextField { case description, aiInstructions }` (réutilise `LiveSession.setGroupAbout` en ne changeant qu'un champ)
- Create: `ios/Bije/Screens/LeaderboardView.swift` (contenu de la section l. 190-212 et `loadLeaderboard`), `ios/Bije/Screens/QuickReactionsHubView.swift` (deux lignes vers `QuickReactionsView(scope:)`)
- Modify (tests UI): `ios/BijeUITests/GroupPhotoTests.swift`, `ReactionStatsTests.swift`, `QuickReactionsTests.swift`, `PublicGroupsTests.swift`, `ios/BijeMacUITests/MacWindowTests.swift`

**Interfaces:**
- Consumes: Task 1 (`agentsState`, `canSwitchAgents`, `setAgentsBlocked`).

- [ ] **Step 1 :** mettre à jour les tests UI pour la nouvelle structure : photo par le menu de l'avatar (`groupInfo.changePhoto` sur l'avatar), classement par `info.action.leaderboard` puis `leaderboard.score.lea`, réactions par `info.quickReactions` puis les deux lignes `details.quickReactions` / `details.groupQuickReactions`, visibilité inchangée. Ajouter un test `AgentsBlockTests` : l'admin bascule `info.agents`, une ligne système « … a bloqué les agents IA externes » apparaît.
- [ ] **Step 2 :** construire l'écran dans l'ordre des contraintes globales. Sur Mac, la page Classement et la page Réactions rapides utilisent le motif `macPage` existant (l. 56-73) ; sur iPhone, `NavigationLink`. L'en-tête iPhone prend le menu d'avatar du Mac (l. 652-693) avec « Prendre une photo ». Supprimer les lignes Renommer / Changer la photo / Retirer la photo, la section Notifications, la ligne « Ajouter un membre » de la section Membres.
- [ ] **Step 3 :** `cd ios && xcodegen generate && xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build` → OK ; tests UI iPhone (`-only-testing:BijeUITests`) → verts.
- [ ] **Step 4 :** captures iPhone (admin, membre, conversation à deux, pages Classement et Réactions rapides), ajuster espacements et alignements. Mac : construire en local ; les tests UI Mac prennent la souris, **prévenir l'utilisateur et attendre son accord** avant de les lancer.
- [ ] **Step 5 : commit** `feat(ios): conversation info redesign and agents switch (#224)`.

### Task 3 : web, modèle et action

**Files:**
- Modify: `web/src/lib/api/types.ts` (`Conversation` l. 20-39, `Member`), `web/src/lib/api/client.ts:138` (corps de `updateConversation`), `web/src/lib/session.svelte.ts` (près de `setAiMemory` l. 396)
- Create: `web/src/lib/logic/agents.ts` + `agents.test.ts`
- Test: `web/src/lib/api/fixtures.test.ts`

**Interfaces:**
- Produces: `agentsState(conversation, members, me): AgentsState | null` avec `type AgentsState = { kind: 'allowed' } | { kind: 'blockedByGroup' } | { kind: 'blockedByMe' } | { kind: 'blockedByOther', name: string }` ; `agentsFooter(state, isGroup, canSwitch, otherName): string | null` (textes exacts des contraintes) ; `session.setAgentsBlocked(conversationId, blocked): Promise<void>` (lance `OLD_SERVER` si le champ manque dans la réponse).

- [ ] **Step 1 : tests qui échouent** : les quatre états, les pieds exacts, `null` sans le champ ; fixture `conversation` porte `agents_blocked === false`.
- [ ] **Step 2 :** `cd web && npm test` → FAIL. **Step 3 :** implémenter. **Step 4 :** `npm test && npm run check` → vert. Commit `feat(web): agents_blocked state and action (#224)`.

### Task 4 : écran d'infos web

**Files:**
- Modify: `web/src/ui/ConversationInfo.svelte` (nouvelles valeurs de `page` : `'leaderboard'`, `'quick'` ; `editing` devient `editing: 'description' | 'aiInstructions' | null`), `web/src/ui/Leaderboard.svelte` (reçoit le résultat déjà chargé en prop ; `ConversationInfo` appelle `session.leaderboard()` et masque le bouton si `null`)
- Modify: `web/e2e/web.spec.ts` (l. 648-685 édition, l. 1005-1085 en-tête, photo, silence, réactions, l. 1142-1148 classement)

**Interfaces:**
- Consumes: Task 3.

- [ ] **Step 1 :** mettre à jour les e2e : édition de la description et de la consigne par `info.editDescription` / `info.editAiInstructions` ; clic sur `info-photo` pour un admin → menu (`group-photo-choose`, `group-photo-remove`, « Voir la photo ») ; silence par `info.action.mute` puis `mute.always` ; classement par `info.action.leaderboard` puis `leaderboard` ; réactions par `info.quickReactions` puis `info-quick-mine` / `info-quick-group` ; ajout par `info.action.add` (garder aussi `add-member-button` sur ce bouton). Nouveau test : bascule `info.agents` et ligne système.
- [ ] **Step 2 :** réorganiser le markup dans l'ordre des contraintes globales ; le menu Silence et le menu photo s'ajoutent à la pile `dismiss()` (l. 105-116).
- [ ] **Step 3 :** `cd web && npm test && npm run check`, puis `cd server && cargo build` et `cd web && npm run build && npm run e2e` → verts.
- [ ] **Step 4 :** captures (admin, membre, conversation à deux, thème clair et sombre), ajuster. Commit `feat(web): conversation info redesign and agents switch (#224)`.

### Task 5 : Android, modèle et action

**Files:**
- Modify: `android/kit/src/main/java/com/riento/bije/kit/model/Dtos.kt` (`ConversationDto` l. 37-60, `MemberDto`), `kit/store/Records.kt`, `kit/store/Db.kt` (`VERSION` 14 → 15, migration sur le modèle `oldVersion < 11` l. 109-113, curseur remis à zéro), `kit/store/Queries.kt` (`ConversationDetails` l. 94-128), `kit/model/Requests.kt` (`Requests.agentsBlocked(blocked)`), `kit/session/LiveSession.kt` (près de `setAiMemory` l. 568), `kit/session/Validation.kt:42`
- Test: `android/kit/src/test/.../session/LiveSessionTest.kt`, `model/ContractFixturesTest.kt`, `presentation/AgentsStateTest.kt` (nouveau)

**Interfaces:**
- Produces: `ConversationDto.agentsBlocked: Boolean? = null`, `MemberDto.agentsBlocked: Boolean? = null` ; `ConversationDetails.agentsState: AgentsState?` (`sealed interface AgentsState { Allowed; BlockedByGroup; BlockedByMe; data class BlockedByOther(val name: String) }`), `ConversationDetails.canSwitchAgents` ; `LiveSession.setAgentsBlocked(conversationId: String, blocked: Boolean)` (lance `FeatureUnavailable.AgentsBlock` si le champ manque).

- [ ] **Step 1 : tests qui échouent** (mêmes cas que Task 1, plus la migration de base). **Step 2 :** `cd android && ./gradlew :kit:testDebugUnitTest` → FAIL. **Step 3 :** implémenter. **Step 4 :** vert. Commit `feat(android): agents_blocked in kit (#224)`.

### Task 6 : écran d'infos Android

**Files:**
- Modify: `android/app/src/main/java/com/riento/bije/ui/details/ConversationDetailsScreen.kt` (deux `AlertDialog` à un champ à la place de « Description et consignes » l. 443-472 ; nouveaux paramètres `onLeaderboard: () -> Unit`, `onQuickReactions: () -> Unit`)
- Create: `android/app/src/main/java/com/riento/bije/ui/details/LeaderboardScreen.kt` (contenu l. 319-337 et chargement l. 192-205), `ui/details/QuickReactionsHubScreen.kt`
- Modify: `android/app/src/main/java/com/riento/bije/ui/MainScreen.kt` l. 110-130 (routes `leaderboard/{id}` et `quick/{id}`)

**Interfaces:**
- Consumes: Task 5.

- [ ] **Step 1 :** réorganiser l'écran dans l'ordre des contraintes globales (rangée d'actions en `Row` de trois boutons ; menu photo sur l'avatar ; `details.addMember` porté par le bouton Ajouter).
- [ ] **Step 2 :** `./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest :app:lintDebug` → vert.
- [ ] **Step 3 :** captures sur l'émulateur (admin, membre, conversation à deux, pages), ajuster. Commit `feat(android): conversation info redesign and agents switch (#224)`.

### Task 7 : docs et PR

- [ ] **Step 1 :** `docs/fonctionnalites.md` : ligne « Bloquer les agents IA externes » passe à ✅ partout ; mettre à jour les lignes renommer, photo, description, consigne, classement, réactions rapides, sourdine (nouvel emplacement). `docs/notes-de-version.md` : une ligne pour le nouvel écran.
- [ ] **Step 2 :** merger `origin/develop`, relancer les tests des trois clients, ouvrir la PR vers `develop` (`Closes #224`, captures, phrase BIJE). Ne pas fusionner.

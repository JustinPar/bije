# Suggestion de réponse locale (Mac et web) : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** une réponse proposée par le modèle de l'appareil, en gris dans le champ vide, reprise par Tab, sur Mac et web, activable dans les Réglages.

**Architecture:** les règles (quand demander, texte envoyé au modèle, nettoyage, suivi par conversation) sont pures, écrites une fois en Swift dans BijeKit et reprises en TypeScript dans `web/src/lib/logic/`. Un « centre » par client lance les demandes, les annule et ne garde que le résultat encore d'actualité. Le modèle est derrière une interface (`ReplySuggester`) : FoundationModels sur Mac, Prompt API de Chrome sur le web, faux modèle dans les tests. Le texte gris est le texte d'invite du champ, remplacé par la suggestion.

**Tech Stack:** Swift 6 / SwiftUI / FoundationModels (macOS 26, sous `#available`), Svelte 5 / TypeScript / vitest.

**Spec:** `docs/superpowers/specs/2026-10-17-local-reply-suggestions-design.md` (issue #217 ; iPhone #218, Android #219).

## Global Constraints

- Rien ne part au serveur ; pas de changement d'API ni de contrat.
- Réglage « Suggestions de réponse », mention « Expérimental », phrase : « Une réponse proposée par l'IA de cet appareil. Rien n'est envoyé au serveur. Tab pour la reprendre. » Désactivé par défaut, stocké sur l'appareil : Mac `UserDefaults` clé `replySuggestions.enabled`, web `localStorage` clé `bije.replySuggestions`.
- Réglage visible seulement si le modèle est utilisable : Mac `#if os(macOS)` + `#available(macOS 26, *)` + `SystemLanguageModel.default.availability == .available` ; web `LanguageModel` présent et `availability()` ≠ `"unavailable"`. Jamais sur iPhone (la cible reste iOS 17 / macOS 14).
- Contexte : 15 derniers messages au plus, une réponse d'une phrase, 120 caractères au plus.
- Seuls les auteurs `kind == "human"` ou `"bot"` comptent (le compte système `kind == "system"` de #213 et tout type inconnu sont ignorés), et seuls les messages `kind != "system"`, non supprimés, avec un `body` non vide.
- Tab remplit le champ, n'envoie jamais. Sans suggestion affichée, Tab garde son comportement actuel.
- Prompt API de Chrome : options `expectedInputs` / `expectedOutputs` `[{ type: 'text', languages: ['fr', 'en'] }]`, identiques pour `availability()` et `create()`.
- Code et commits en anglais, docs en français (espaces insécables U+00A0 avant `:` dans `docs/fonctionnalites.md`).

## Review Focus

1. Un message très long dans le contexte (copier-coller de 5 000 caractères) : chaque texte est coupé à 500 caractères, sinon le modèle Apple (≈ 4 000 tokens) échoue. Test dans les tâches 1 et 2.
2. Des messages qui arrivent vite : une réponse du modèle pour un message qui n'est plus le dernier ne s'affiche jamais. Test du centre, tâches 1 et 2.
3. L'utilisateur tape pendant la génération : le résultat arrivé ensuite ne s'affiche pas (le champ n'est plus vide). Test du centre, tâches 1 et 2.
4. Le modèle refuse (garde-fous Apple), répond vide ou en plusieurs lignes avec « Moi : » devant : rien ne s'affiche, ou une seule ligne nettoyée. Tests de `clean`, tâches 1 et 2.
5. Une conversation où le dernier message est le mien, ou une ligne système : aucune demande. Tests de `anchor`, tâches 1 et 2.

---

### Task 1: Règles et centre Swift (BijeKit)

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/ReplySuggestion.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/ReplySuggestionTests.swift`

**Interfaces:**
- Produces:
  - `public struct ReplySuggestion.Line: Equatable, Sendable { id: String; authorName: String; authorKind: String; isMine: Bool; kind: String; body: String; isDeleted: Bool }` et `init(row: MessageRow, me: String)` (nom `author?.displayName ?? ""`, kind `author?.kind ?? ""`).
  - `public enum ReplySuggestion` avec `static let maxLines = 15`, `maxReplyLength = 120`, `maxBodyLength = 500` et :
    - `static func anchor(lines: [Line], quoted: Line?) -> Line?` : le message auquel répondre, ou nil.
    - `static func prompt(title: String, lines: [Line], quoted: Line?) -> String`
    - `static func clean(_ raw: String, last: Line) -> String?`
  - `public protocol ReplySuggester: Sendable { func suggest(prompt: String) async throws -> String }`
  - `@MainActor @Observable public final class ReplySuggestionCenter { init(suggester: ReplySuggester); func update(conversationId: String, title: String, lines: [Line], quoted: Line?, draftIsEmpty: Bool, enabled: Bool); func dismiss(conversationId: String); func text(for conversationId: String) -> String? }`

- [ ] **Step 1: Write the failing tests** (`@Test` Swift Testing, comme les autres fichiers du dossier)

```swift
// anchor
#expect(ReplySuggestion.anchor(lines: [other("a", "Salut")], quoted: nil)?.id == "a")
#expect(ReplySuggestion.anchor(lines: [other("a", "Salut"), mine("b", "Yo")], quoted: nil) == nil)
#expect(ReplySuggestion.anchor(lines: [other("a", "Salut", authorKind: "system")], quoted: nil) == nil)
#expect(ReplySuggestion.anchor(lines: [other("a", "", kind: "image")], quoted: nil) == nil)
#expect(ReplySuggestion.anchor(lines: [other("a", "x", kind: "system")], quoted: nil) == nil)
#expect(ReplySuggestion.anchor(lines: [other("a", "Salut", deleted: true)], quoted: nil) == nil)
#expect(ReplySuggestion.anchor(lines: [mine("b", "Yo")], quoted: other("a", "Salut"))?.id == "a")   // reply in progress
#expect(ReplySuggestion.anchor(lines: [other("a", "Salut", authorKind: "bot")], quoted: nil)?.id == "a")

// prompt
let p = ReplySuggestion.prompt(title: "Tech", lines: (1...20).map { other("\($0)", "m\($0)") } + [mine("x", "moi")], quoted: nil)
#expect(p.hasPrefix("Tu proposes une réponse pour « Moi » dans la conversation « Tech »."))
#expect(!p.contains("Ana : m6\n") && p.contains("Ana : m7\n") && p.hasSuffix("Moi : moi"))   // 15 last eligible lines
#expect(ReplySuggestion.prompt(title: "T", lines: [other("a", String(repeating: "é", count: 5000))], quoted: nil).count < 1000)
#expect(ReplySuggestion.prompt(title: "T", lines: [mine("b", "Yo")], quoted: other("a", "Salut"))
        .hasSuffix("Message auquel Moi répond :\nAna : Salut"))
// ignored lines (system author, system kind, empty body, deleted) never appear

// clean
#expect(ReplySuggestion.clean("  « Oui, je viens ! »  ", last: other("a", "Tu viens ?")) == "Oui, je viens !")
#expect(ReplySuggestion.clean("Moi : Ok\nautre ligne", last: other("a", "x")) == "Ok")
#expect(ReplySuggestion.clean("", last: other("a", "x")) == nil)
#expect(ReplySuggestion.clean(String(repeating: "a", count: 121), last: other("a", "x")) == nil)
#expect(ReplySuggestion.clean("tu viens ?", last: other("a", "Tu viens ?")) == nil)

// center (fake suggester with controllable continuation)
// - enabled + empty draft + anchor -> text(for:) == cleaned reply
// - a newer update (new anchor) before the first reply returns -> first reply never shown
// - update with draftIsEmpty: false while pending -> nothing shown
// - suggester throws -> text(for:) == nil
// - dismiss -> nil, and the same anchor does not ask again; a new anchor asks again
// - same anchor again (back to the conversation) -> suggester called once
// - enabled: false -> suggester never called
```

`other(id, body, authorKind: "human", kind: "text", deleted: false)` donne l'auteur « Ana », `mine` l'auteur « Moi » avec `isMine: true`.

- [ ] **Step 2: Run** `cd ios/BijeKit && swift test --filter ReplySuggestion` — Expected: FAIL (types absents).

- [ ] **Step 3: Implement** dans `ReplySuggestion.swift`.

Ligne retenue : `["human", "bot"].contains(authorKind) && kind != "system" && !isDeleted && !body.trimmed.isEmpty`. Sans citation, l'ancre est la dernière ligne retenue si elle n'est pas `isMine` et si c'est aussi la dernière ligne tout court (une ligne système en dernier bloque). Texte exact du prompt :

```
Tu proposes une réponse pour « Moi » dans la conversation « {title} ». Écris une seule réponse courte (une phrase, 120 caractères au plus), dans la langue de la conversation, sans guillemets ni préfixe.

Conversation :
{Nom} : {texte}            ← une ligne par message retenu, « Moi » pour isMine, texte coupé à 500 caractères
[\n\nMessage auquel Moi répond :\n{Nom} : {texte}]   ← seulement avec une citation
```

`clean` : première ligne non vide, espaces retirés, préfixe `Moi :` / `Moi:` retiré, guillemets `« » " “ ” '` retirés aux bords ; nil si vide, > 120 caractères, ou égale au texte de l'ancre sans tenir compte de la casse ni des espaces. Le centre garde par conversation `(anchorId, text?, dismissed)` et une `Task` en cours ; il n'applique un résultat que si l'ancre est toujours la même et si le dernier `update` disait `draftIsEmpty`. Délai maximal d'attente du modèle : 10 s (au-delà, abandon silencieux).

- [ ] **Step 4: Run** `cd ios/BijeKit && swift test` — Expected: PASS, tout le paquet.

- [ ] **Step 5: Commit** `feat(ios): reply suggestion rules and center (#217)`

### Task 2: Règles et centre web

**Files:**
- Create: `web/src/lib/logic/replySuggestion.ts`, `web/src/lib/logic/replySuggestion.test.ts`, `web/src/lib/replySuggestion/center.svelte.ts`, `web/src/lib/replySuggestion/center.svelte.test.ts`

**Interfaces:**
- Consumes: le comportement de la tâche 1 (mêmes règles, même texte de prompt, mêmes limites).
- Produces:
  - `export interface SuggestionLine { id: string; authorName: string; authorKind: string; isMine: boolean; kind: string; body: string; isDeleted: boolean }`
  - `export function lineOf(m: Message, author: User | undefined, me: string): SuggestionLine`
  - `export function anchor(lines: SuggestionLine[], quoted: SuggestionLine | null): SuggestionLine | null`
  - `export function prompt(title: string, lines: SuggestionLine[], quoted: SuggestionLine | null): string`
  - `export function clean(raw: string, last: SuggestionLine): string | null`
  - `export type Suggester = (prompt: string, signal: AbortSignal) => Promise<string>`
  - `export class SuggestionCenter { constructor(suggester: Suggester); update(conversationId: string, title: string, lines: SuggestionLine[], quoted: SuggestionLine | null, draftIsEmpty: boolean, enabled: boolean): void; dismiss(conversationId: string): void; text(conversationId: string): string | null }` (état `$state`, annulation par `AbortController`, délai maximal 10 s).

- [ ] **Step 1: Write the failing tests** : les mêmes cas que la tâche 1 (`anchor`, `prompt`, `clean`, centre), transcrits en vitest. Le centre se teste avec un faux `Suggester` dont on résout les promesses à la main.
- [ ] **Step 2: Run** `cd web && npx vitest run src/lib/logic/replySuggestion src/lib/replySuggestion` — Expected: FAIL.
- [ ] **Step 3: Implement.** Comparer `authorKind` à des chaînes (`User.kind` ne connaît pas encore `'system'` sur `develop`).
- [ ] **Step 4: Run** `cd web && npm test && npm run check` — Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): reply suggestion rules and center (#217)`

### Task 3: Modèle et réglage Mac

**Files:**
- Create: `ios/Bije/Platform/AppleReplySuggester.swift`
- Modify: `ios/Bije/Screens/SettingsView.swift` (nouvelle `Section` avant « Serveur »)

**Interfaces:**
- Consumes: `ReplySuggester` (tâche 1).
- Produces: `enum LocalReplyModel { static var isAvailable: Bool; static func makeSuggester() -> ReplySuggester? }` (false / nil hors macOS 26 et sur iOS), `@AppStorage("replySuggestions.enabled")`.

- [ ] **Step 1: Implement** `AppleReplySuggester` sous `#if os(macOS) && canImport(FoundationModels)`, `@available(macOS 26, *)` : une `LanguageModelSession` neuve par demande, `respond(to: prompt, generating: Reply.self)` avec `@Generable struct Reply { @Guide(description: "La réponse, une phrase") var text: String }`, renvoie `text`. Toute erreur (garde-fous, contexte trop long) est relancée ; le centre l'avale.
- [ ] **Step 2: Implement** la section du réglage, compilée `#if os(macOS)` et affichée si `LocalReplyModel.isAvailable` : `Toggle` « Suggestions de réponse », badge « Expérimental », phrase du réglage en dessous (texte exact des Global Constraints). Identifiant d'accessibilité `settings.replySuggestions`.
- [ ] **Step 3: Build** Mac (commande `ios/README.md`, section macOS) et iPhone simulateur — Expected: BUILD SUCCEEDED pour les deux. Ouvrir l'app : le réglage apparaît sur ce Mac (macOS 26, Apple Intelligence activé) ; sinon il est masqué.
- [ ] **Step 4: Commit** `feat(mac): local model and reply suggestion setting (#217)`

### Task 4: Texte gris et Tab sur Mac

**Files:**
- Modify: `ios/Bije/Screens/ComposerView.swift` (paramètres, `textInput` l.181, touches l.125-162, `MacComposerEditor` l.470-515), `ios/Bije/Screens/ConversationView.swift` (l.81-92 état, l.1136 appel)

**Interfaces:**
- Consumes: `ReplySuggestionCenter`, `ReplySuggestion.Line(row:me:)` (tâche 1), `LocalReplyModel` (tâche 3).
- Produces: `ComposerView(…, suggestion: String? = nil, onDismissSuggestion: (() -> Void)? = nil, …)`.

- [ ] **Step 1: Composer.** `MacComposerEditor(placeholder: suggestion ?? "Message")`, texte d'invite sur une ligne (`lineLimit(1)`, troncature en fin). Tab (l.140) : si aucun menu ne le prend et `text.isEmpty && suggestion != nil` → `text = suggestion`, curseur en fin, `.handled`, rien n'est envoyé. Échap (l.151) : si aucun menu ne le prend et une suggestion est affichée → `onDismissSuggestion()`, `.handled` ; sinon comportement actuel (annuler la citation, etc.). `onChange(of: text)` non vide → `onDismissSuggestion()`. Retour reste inchangé (champ vide : rien n'est envoyé).
- [ ] **Step 2: ConversationView.** Un `ReplySuggestionCenter` par écran (créé seulement si `LocalReplyModel.makeSuggester()` n'est pas nil). Appeler `update(…)` quand `rows`, `draft`, `replyTo`, `editing` ou le réglage changent (`draftIsEmpty: draft.isEmpty && editing == nil`, `quoted: replyTo.map { Line(row: $0, me: live.me) }`, `title: details?.title ?? ""`). Passer `suggestion: center.text(for: conversationId)` et `onDismissSuggestion: { center.dismiss(conversationId:) }`.
- [ ] **Step 3: Build et essai manuel** (Mac de dev, serveur local, utilisateur de test Tom) : prévenir l'utilisateur avant toute prise de contrôle souris/clavier. Vérifier : réglage coupé → rien ; réglage activé, Tom écrit → texte gris après quelques secondes ; Tab remplit sans envoyer ; taper efface ; Échap efface, un second Échap annule la citation ; Tab sans suggestion passe au contrôle suivant ; les menus « @ » et « :émoji » marchent comme avant. Capture d'écran en clair et en sombre (contraste du gris).
- [ ] **Step 4: Run** `cd ios/BijeKit && swift test` — Expected: PASS.
- [ ] **Step 5: Commit** `feat(mac): ghost reply suggestion in the composer, Tab to take it (#217)`

### Task 5: Modèle, réglage et champ de saisie web

D'abord vérifier, dans Chrome stable du Mac de dev, que `LanguageModel` existe sur une page normale (`http://localhost`) et que `availability({expectedInputs…})` ne répond pas `"unavailable"`. Si l'API n'est pas ouverte aux pages ordinaires : sauter cette tâche, ouvrir une issue « Suggestion de réponse locale sur le web » (labels `enhancement`, `web`) qui cite #217, et le noter dans la PR (décision de l'utilisateur, pas de jeton d'essai d'origine).

**Files:**
- Create: `web/src/lib/replySuggestion/chromeModel.ts`, `web/src/ui/ReplySuggestionSetting.svelte`
- Modify: `web/src/ui/Settings.svelte` (après `<StyleEditor>`), `web/src/ui/Composer.svelte` (props l.19-43, touches l.262-330, `textarea` l.493), `web/src/ui/ConversationView.svelte` (l.595), `web/src/ui/Composer.test.ts`

**Interfaces:**
- Consumes: `SuggestionCenter`, `lineOf`, `Suggester` (tâche 2).
- Produces: `chromeModel.ts` : `availability(): Promise<'unavailable' | 'downloadable' | 'downloading' | 'available'>` (`'unavailable'` sans `LanguageModel`), `prepare(onProgress: (loaded: number) => void): Promise<void>` (appelé au clic sur l'interrupteur : `LanguageModel.create` avec `monitor` sur `downloadprogress`), `chromeSuggester: Suggester` (session créée par demande, `prompt(text, { signal, responseConstraint })` avec le schéma `{ type: 'object', properties: { text: { type: 'string' } }, required: ['text'] }`, puis `destroy()`). `Composer` : props `suggestion: string | null = null`, `onDismissSuggestion: () => void = () => {}`.

- [ ] **Step 1: Write the failing tests** dans `Composer.test.ts` : avec `suggestion: 'Oui !'` et champ vide, le `placeholder` vaut `Oui !` ; Tab → la valeur du champ vaut `Oui !` et `onSend` n'est pas appelé ; une saisie → `onDismissSuggestion` appelé ; avec `reply` présent, Échap appelle `onDismissSuggestion` et pas `onCancelReply` ; sans suggestion, Échap appelle `onCancelReply`.
- [ ] **Step 2: Run** `cd web && npx vitest run src/ui/Composer.test.ts` — Expected: FAIL.
- [ ] **Step 3: Implement** `Composer.svelte` (placeholder sur une ligne, `text-overflow: ellipsis`), `chromeModel.ts`, `ReplySuggestionSetting.svelte` (même texte que le Mac ; état « Téléchargement du modèle… » pendant `prepare` ; rendu seulement si `availability()` ≠ `'unavailable'` ; valeur dans `localStorage` `bije.replySuggestions`, lecture et écriture dans `try/catch`), le centre dans `ConversationView.svelte` avec les mêmes déclencheurs qu'à la tâche 4.
- [ ] **Step 4: Run** `cd web && npm test && npm run check` — Expected: PASS.
- [ ] **Step 5: Essai manuel** dans Chrome (serveur local) : mêmes vérifications qu'à la tâche 4 ; Safari : pas de réglage. Captures en clair et en sombre.
- [ ] **Step 6: Commit** `feat(web): local reply suggestion with Chrome's Prompt API (#217)`

### Task 6: Docs et PR

**Files:**
- Modify: `docs/fonctionnalites.md` (section du champ de saisie), `docs/notes-de-version.md` (sous `## Prochaine version`, créée en haut si absente), `CLAUDE.md` (ligne « État du projet » qui pointe vers le spec et ce plan)

- [ ] **Step 1:** Ligne « Suggestion de réponse locale (expérimental) » : Serveur « sans objet » (calcul sur l'appareil), Mac ✅, Web ✅ (ou ❌ #n si la tâche 5 a été sautée), iPhone ❌ #218, Android ❌ #219. Note : réglage désactivé par défaut, masqué sans modèle local, Tab pour reprendre. Ligne de notes de version en une phrase.
- [ ] **Step 2:** `git fetch origin && git merge origin/develop`, relancer `swift test`, `npm test`, `npm run check`, builds Mac et iPhone. Expected: tout vert.
- [ ] **Step 3: Commit** `docs: local reply suggestions (#217)`, push, PR vers `develop` qui cite #217, #218, #219, avec captures et une phrase BIJE. Ne pas fusionner.

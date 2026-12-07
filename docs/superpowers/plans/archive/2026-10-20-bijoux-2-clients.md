# Bijoux, plan 2 : iPhone, Mac, web, Android (Implementation Plan)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Sur iPhone, Mac, web et Android : l'onglet « Bijoux » (liste À venir / Passés, pastille), la fiche d'un Bijou (invité et organisateur), le formulaire de création et de modification, la carte dans une conversation (visible ou « Sur invitation »), la barre de suggestion au-dessus du champ de saisie, le partage vers une conversation, les règles de la discussion d'un Bijou, l'ajout immédiat à l'agenda (📅), l'agenda Bije dans les Réglages et la feuille proposée après le premier « Je participe », et l'ouverture des notifications Bijou.

**Architecture:** Chaque noyau (BijeKit, `web/src/lib`, `kit`) gagne trois choses, dans cet ordre : (1) les DTO, les routes, le stockage local et les deux événements ; (2) un fichier de règles pures `Bijou` (validation, libellés, pastille, regroupement, passé ou à venir, droits, événement d'agenda) testé contre `contract/cases/bijoux.json` ; (3) les actions de session (charger, créer, répondre, inviter, partager, annuler, suggestions, agenda Bije). Les Bijoux ne sont pas dans le snapshot : la session charge `GET /bijoux?when=upcoming` à l'ouverture (pour la pastille) et recharge `GET /bijoux/{id}` à chaque `bijou.changed`. Les cartes vivent dans `MessageDto.bijou`, mises à jour par `message.updated` comme les sondages. Pas de file d'envoi hors ligne : erreur affichée. Les écrans ne font qu'afficher ce que les règles calculent.

**Tech Stack:** Swift (SwiftUI, GRDB, EventKit/EventKitUI, XCTest, XcodeGen), Svelte 5 + TypeScript (Vitest, Playwright), Kotlin (Compose Material 3, SQLiteOpenHelper, kotlinx.serialization, Robolectric).

**Spec:** `docs/superpowers/specs/2026-10-20-bijoux-design.md`. **API consommée :** plan 1, `docs/superpowers/plans/archive/2026-10-20-bijoux-1-server.md`, et les fixtures `contract/fixtures/bijou.json`, `bijou_message.json`, `bijou_message_hidden.json`, `bijou_suggestion.json`, `calendar_feed.json`, `sync_events.json`, cas partagés `contract/cases/bijoux.json`.

## Global Constraints

- **Alignement avec plan 1 (prime sur le reste de ce plan)** : liste `{"bijoux":[…],"next":…}` ; `banner` = `{id,width,height}` ou `null` ; un Bijou invisible répond 404 sur toutes les routes ; les événements partagés (`message.new`, `message.updated`) portent toujours la carte réduite (`visible:false`) d'un Bijou privé : à réception, le client appelle `GET /bijoux/{id}` pour remplir la carte s'il voit le Bijou (404 : garder la carte réduite) ; la suggestion se lit dans `{"suggestions":[…]}` ; dates d'exemple : samedi 24 octobre 2026 (le 25 est un dimanche) ; les clés de `contract/cases/bijoux.json` sont celles écrites par plan 1 (tâche 2), à relire avant la tâche 2 de ce plan.

- **Avant de commencer** : plan 1 fusionné dans `develop` (ou fait sur la même branche). `df -h /` : plus de 20 Go libres (sinon faire de la place, voir CLAUDE.md, #204). Worktree à soi : `git fetch origin && git worktree add -b feat/bijoux-clients ../bije-bijoux-clients origin/develop`. PR vers `develop` ; jamais de fusion sans demande explicite pour cette PR. Avant d'ouvrir la PR : `git merge origin/develop`, retester.
- **Schéma local** : iOS GRDB `v19-bijoux` après `v18-polls` ; Android `Db.VERSION = 15`. La branche `feat/conversation-info-224` (#224) peut prendre ces numéros : tâches 1 et 12, étape 1, vérifier sur `origin/develop` et prendre le suivant. Les deux migrations remettent le curseur de sync à zéro (les cartes déjà reçues gagnent `bijou` au prochain snapshot).
- **API (spec, sections API et Contrat)**, rappel de ce que ce plan utilise :
  - `BijouDto` : `id, conversation_id, origin_conversation_id, owner_id, organizer_ids, title, description, location, starts_at, ends_at, banner, visibility ("private"|"public"), guests_can_invite, cancelled_at, counts{going,maybe,invited}, responses[{user_id,status,invited_by}], my_status, created_at, updated_at`. `status` ∈ `invited|going|maybe|declined` ; `my_status` `null` si non invité (public).
  - `POST /bijoux` (201), `GET /bijoux?when=upcoming|past&before=<cursor>` (50 par page), `GET /bijoux/{id}` (404 si invisible), `PATCH /bijoux/{id}`, `PUT /bijoux/{id}/response` (409 `bijou_closed`, 403), `POST /bijoux/{id}/invitations`, `POST /bijoux/{id}/share` (201 MessageDto), `POST /bijoux/{id}/cancel`, `GET /bijoux/suggestions`, `DELETE /bijoux/suggestions/{id}`, `GET /me/calendar-feed`, `POST /me/calendar-feed/reset`, `POST /me/calendar-feed/offered`, `POST /media` `purpose=banner`.
  - `MessageDto.bijou` : `{id,title,starts_at,ends_at,location,banner,visibility,cancelled,counts,going_preview,header("created"|"shared"),visible,my_status}` ; `visible:false` → seuls `title`, `starts_at`, `banner`. `my_status` **absent** des événements partagés (garder la valeur locale, comme `my_votes`), **`null`** = pas invité.
  - `ConversationDto.bijou_id` ; `PATCH /conversations/{id}` sur titre, description, photo, visibilité ou rôle des nouveaux membres d'une discussion de Bijou : 400 `bijou_managed`.
  - Événements `bijou.changed {bijou_id}` et `bijou_suggestion.changed {conversation_id}` : aucune donnée en base, la session recharge.
  - Format de la page `GET /bijoux` (tranché ici, à aligner avec plan 1) : `{"bijoux":[BijouDto],"next":<cursor>|null}` (aligné sur plan 1, fixture `bijoux_page.json`).
- **Bannière** (tranché ici, à aligner avec plan 1 ; le spec écrit `{…MediaDto…}` sans le définir) : `{"id","width","height"}` ; image `GET /media/{id}`, vignette `GET /media/{id}/thumb`, comme les photos.
- **Notifications** (tranché ici, à aligner avec la ligne APNs/FCM/Web Push que plan 1 écrit dans le contrat) : invitation, rappels, changement, annulation → `{"type":"bijou","bijou_id",title,body}` : ouvrir la fiche. Suggestion → notification de type `message` avec `conversation_id` seul (sans `seq` ni `message_id`, plan 1) : ouvrir la conversation. Carte publiée ou partagée → notification de message ordinaire. APNs : `bijou_id` / `type` à la racine de `userInfo`.
- **Cas partagés `contract/cases/bijoux.json`** : plan 1 en est le propriétaire. Ce plan lit les clés ci-dessous (même forme que `polls.json` : un `_comment`, puis des tableaux). Les heures des cas sont en `Europe/Paris` (`"zone"`), les dates en RFC 3339. **Si une clé manque** dans le fichier de plan 1, la tâche 2 l'ajoute avec les lignes de ce plan (le serveur ignore les clés qu'il ne lit pas) :
  - `validation` : `{now, title, starts_at|null, ends_at|null, location, description, original_starts_at?, errors:[code]}` ; jetons `TITLE_81`, `LOCATION_201`, `DESCRIPTION_2001` = n fois « a » ; codes : `title_empty`, `title_too_long`, `start_missing`, `start_past`, `start_too_far`, `end_before_start`, `end_too_far`, `location_too_long`, `description_too_long`.
  - `when_line` : `{now, zone, starts_at, label}` (« Samedi, 21 h », « Aujourd'hui, 21 h 30 », « Demain, 9 h », « Samedi 8 novembre, 21 h », « Samedi 9 janvier 2027, 21 h »).
  - `date_line` : `{now, zone, starts_at, ends_at|null, label}` (« Samedi 25 octobre, 21 h – 2 h », « Samedi 25 octobre, 21 h », « Samedi 25 octobre, 21 h – lundi 27 octobre, 2 h »).
  - `pill` : `{zone, starts_at, weekday:"SAM", day:"25"}`.
  - `going` : `{count, label}` (0 « Aucun participant », 1 « 1 participe », 8 « 8 participent »).
  - `names` : `{names:[..], total, verb:"participe|est chaud", label}` (« Justin participe », « Justin et Gabou participent », « Justin, Gabou et Rom1 participent », « Justin, Gabou et 6 autres participent », « Justin, Gabou et 1 autre participent », « Justin, Gabou et Rom1 sont chauds »).
  - `sections` : `{now, zone, starts_at, section}` (« Aujourd'hui », « Cette semaine », « Novembre », « Janvier 2027 »).
  - `past` : `{now, starts_at, ends_at|null, past:bool}`.
  - `tag` : `{my_status|null, cancelled, past, tag|null}`.
  - `fallback` : texte de repli (serveur seul ; les clients ne le lisent pas).
- **Règles de libellés** (les cas les fixent ; heure de l'appareil) :
  - Heure : « 21 h », « 21 h 30 », « 9 h » ; l'espace entre le nombre et « h » est U+00A0. Séparateur « · » entouré d'espaces simples. Jours et mois en français, jour de semaine avec majuscule en tête de ligne, minuscule après « – ».
  - `when_line` (liste, carte) : même jour → « Aujourd'hui », lendemain → « Demain », veille → « Hier », sinon à 6 jours ou moins (avant ou après) → jour de semaine seul, sinon « Samedi 8 novembre » (+ année si autre année), puis « , 21 h ».
  - `date_line` (fiche) : date complète (« Samedi 25 octobre », + année si autre année), « , 21 h » ; avec fin moins de 24 h après le début : « – 2 h » ; sinon « – lundi 27 octobre, 2 h ».
  - Pastille : 3 lettres majuscules sans point (`LUN MAR MER JEU VEN SAM DIM`) et le numéro du jour.
  - Sections (À venir seulement) : début avant la fin d'aujourd'hui → « Aujourd'hui » ; avant dimanche 23 h 59 de la semaine en cours (lundi premier jour) → « Cette semaine » ; sinon le mois (« Novembre », + année si autre année). Passés : pas de sections, du plus récent au plus ancien.
  - Passé : `ends_at` dépassé, ou, sans fin, `starts_at + 6 h` dépassé.
  - Étiquette de la liste : `cancelled` → « Annulé » (barré) ; sinon `going` → « ✓ J'y vais », `maybe` → « Peut-être », `invited` et pas passé → « À répondre » (rose : `accent` de chaque thème s'il est rose, sinon une couleur `invitePink` ajoutée au thème, clair et sombre, contraste vérifié), sinon rien.
- **Textes fixés ici** (le spec ne les donne pas) :
  - erreurs du formulaire : `title_empty` « Donne un nom au Bijou. », `title_too_long` « 80 caractères au plus. », `start_missing` « Choisis le début. », `start_past` « Le début est déjà passé. », `start_too_far` « Le début doit être dans les 2 ans. », `end_before_start` « La fin doit être après le début. », `end_too_far` « Un Bijou dure 7 jours au plus. », `location_too_long` « 200 caractères au plus. », `description_too_long` « 2 000 caractères au plus. » (U+202F dans « 2 000 ») ;
  - bouton de réponse : pas de réponse → « Participer » ; `going` « ✓ Je participe ▾ », `maybe` « Peut-être ▾ », `declined` « Non ▾ » ; menu « Je participe », « Peut-être », « Non » (« Non » absent pour le propriétaire) ; un organisateur non propriétaire qui choisit « Non » confirme : « Tu ne seras plus organisateur de ce Bijou. » / « Répondre Non » / « Annuler » ;
  - 409 `bijou_closed` : « Ce Bijou n'accepte plus de réponses. » ; hors ligne : message d'erreur réseau existant de chaque client ;
  - compteurs de la fiche : « 8 participent · 3 peut-être · 5 sans réponse » (les trois toujours affichés) ; liste par réponse : sections « Je participe », « Peut-être », « Sans réponse », « Non » ;
  - ligne des organisateurs : « Organisé par Tony », « Tony et Rob », « Tony, Rob et 2 autres », puis « · Privé » ou « · Public » ;
  - en-tête de carte : « 💎 Tony a créé un Bijou » / « 💎 Bijou partagé par Tony » ; pour moi : « 💎 Tu as créé un Bijou » / « 💎 Tu as partagé un Bijou » ; carte cachée : « 🔒 Sur invitation », toucher → « Demande à un organisateur de t'inviter » (toast ou alerte) ; carte annulée : « Annulé », sans bouton ;
  - aperçu d'un message `bijou` (liste des conversations, notification locale, citation) : « 💎 <titre> » ;
  - suggestion : « 💎 Créer un Bijou ? » puis « <titre> · <noms> » (`names` avec le verbe « est chaud ») ; boutons « Créer », ✕ (libellé d'accessibilité « Ignorer ») ;
  - partage : titre « Partager dans… », interrupteur « Inviter tous les membres de <nom> » (allumé pour un organisateur, éteint pour un invité qui peut inviter, absent pour un Bijou public), bouton « Partager » ;
  - agenda Bije (ligne et écran) : titre « Agenda Bije », aide « Tes Bijoux où tu participes apparaissent tout seuls dans ton agenda. », boutons « Ajouter à Google Agenda », « Ajouter à Calendrier » (iPhone et Mac seulement), « Copier le lien », « Changer de lien » (confirmation « L'ancien lien cessera de fonctionner. Il faudra te réabonner. » / « Changer de lien » / « Annuler ») ; secours Google : « Dans Google Agenda sur ordinateur : Autres agendas › + › À partir de l'URL, puis colle le lien. » ; « Lien copié » après copie ;
  - feuille d'offre : titre « Retrouve tes Bijoux dans ton agenda », mêmes boutons, « Plus tard » ;
  - 📅 : libellé d'accessibilité « Ajouter à mon agenda » ; web : menu « Google Agenda » / « Fichier .ics (Apple, Outlook…) » ; Android sans app d'agenda : « Aucune app d'agenda sur ce téléphone. » ;
  - discussion d'un Bijou, Infos : « Ajouter un membre » devient « Inviter au Bijou » ; ligne « Voir le Bijou » ; aide sous le nom : « Le nom, la description et la photo viennent du Bijou. ».
- **Événement d'agenda** (📅, mêmes champs que l'abonnement) : titre « 💎 <nom> », début, fin (`ends_at` ou début + 2 h), lieu, description puis ligne vide puis `https://bije.pariente.org/b/<id>` (hôte = serveur de la session).
- **Lieu touchable** : Apple `http://maps.apple.com/?q=<lieu encodé>` ; Android et web `https://www.google.com/maps/search/?api=1&query=<lieu encodé>`.
- **Google Agenda** : abonnement `https://calendar.google.com/calendar/r?cid=<url webcal encodée>` (le spec demande de vérifier pendant le développement : tâche 16, étape 3) ; modèle web `https://calendar.google.com/calendar/render?action=TEMPLATE&text=…&dates=AAAAMMJJTHHMMSSZ/AAAAMMJJTHHMMSSZ&location=…&details=…`.
- **Droits** (règles pures, tests locaux) : voir = la réponse du serveur ; répondre = ni annulé ni passé ; inviter et partager = public, ou organisateur, ou (`guests_can_invite` et j'ai une réponse) ; modifier, annuler, gérer = organisateur ; « Non » interdit au propriétaire.
- **Discussion d'un Bijou** (`bijou_id` non nul) : icône d'agenda dans la liste (SF `calendar`, Android `Icons.Filled.DateRange`, web SVG agenda) à la place du cadenas ; toucher le titre ouvre la fiche ; dans Infos : pas de renommage, de photo, de description, de visibilité, de rôle des nouveaux membres ; « Quitter » envoie `PUT …/response declined` et est caché pour le propriétaire.
- **Accès aux réglages de la discussion** (tranché ici, le spec ne dit pas comment on rejoint Infos quand le titre ouvre la fiche) : la fiche montre, à un membre de la discussion, une ligne discrète « Réglages de la discussion » (sourdine, membres) sous les visages ; « 👑 Gérer les organisateurs » ouvre le même écran.
- **Mac et 📅** (tranché ici) : `EKEventEditViewController` n'existe pas sur macOS natif. Le Mac écrit un fichier `.ics` (même contenu que le web) dans le dossier temporaire et l'ouvre avec `NSWorkspace` : Calendrier affiche sa propre fenêtre d'ajout. Pas d'accès EventKit ni de droit sandbox en plus sur Mac.
- **Vérifications** :
  - BijeKit : `cd ios/BijeKit && swift test` ;
  - app : `cd ios && xcodegen generate && xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGNING_ALLOWED=NO build -quiet`, puis `-scheme BijeMac -destination 'platform=macOS'` ; tests UI iPhone : `xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/BijouxTests` ; **tests UI Mac : ne pas les lancer sans l'accord de l'utilisateur** (ils prennent la souris et le clavier) ;
  - web : `cd web && npm test && npm run check`, puis `cd server && cargo build && cd ../web && npm run build && npm run e2e` (Postgres local) ;
  - Android : `cd android && ./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest :app:lintDebug` ; sans Java sur la machine, pousser et lire la CI (`gh run watch <id> --exit-status`). Ne jamais lancer `gh workflow run android.yml` (publie une pré-version signée).
- **Captures avant de montrer l'interface** (mémoire « Design self-review ») : chaque client touché est photographié et retouché avant la PR. iPhone : `XCTAttachment(screenshot:)` dans `BijouxTests`. Mac : lancer l'app construite avec les arguments de fixtures (`open <Bije.app> --args -BijeUITestFixtures -BijeUITestBijoux -BijeUITestSection bijoux`) puis `screencapture -l <windowid>` : aucune souris pilotée. Web : `page.screenshot` dans `web/e2e/bijoux.spec.ts` quand `BIJE_SHOT_DIR` est défini. Android : émulateur `Bije_API_36` + `adb exec-out screencap -p` (si pas d'émulateur ou de Java, le dire dans la PR).
- `docs/fonctionnalites.md` et `docs/notes-de-version.md` (tâche 16), espace insécable U+00A0 avant `:` `;` `?` `!` (mémoire « NBSP in French docs »).
- Code, identifiants, commentaires, commits en anglais ; textes affichés en français, sans tiret cadratin. Chaque commit se termine par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

- **`my_status` absent d'un événement partagé** (quelqu'un d'autre répond, la carte reçoit `message.updated` sans `my_status`) : la carte garde « ✓ Je participe », elle ne repasse jamais à « Participer » ; `my_status: null` reçu dans une réponse faite pour moi efface bien la valeur. Tests de fusion tâches 1, 8, 12.
- **Bijou devenu invisible ou annulé pendant que sa fiche est ouverte** (désinvité d'un Bijou privé : `GET /bijoux/{id}` en 404 ; annulé : `cancelled_at`) : la fiche se ferme avec « Ce Bijou n'est plus disponible. » (404) ou passe en « Annulé » sans boutons de réponse ; le cache local supprime le Bijou en 404 et la pastille baisse. Tests tâches 3, 9, 13.
- **Fuseau de l'appareil et changement d'heure** (Bijou le samedi 25 octobre 2026 à 21 h, veille du passage à l'heure d'hiver ; fin à 2 h le lendemain) : libellés en heure locale, « – 2 h » sans date, pastille « SAM 25 », jamais « DIM 26 ». Lignes de cas `date_line` et `pill` à cheval sur le 25/26 octobre ajoutées par la tâche 2 si absentes.
- **Hors ligne ou serveur ancien** (route `/bijoux` en 404 sur un serveur sans plan 1) : l'onglet affiche l'erreur réseau ou « Le serveur ne gère pas encore les Bijoux. » au lieu d'une liste vide silencieuse ; aucun crash au décodage d'un message `kind:"bijou"` sans champ `bijou` (on montre le texte de repli). Tests tâches 1, 3, 8, 12.
- **Double toucher sur « Créer » ou « Participer »** (réseau lent) : un seul Bijou créé (même `client_id` réutilisé tant que la feuille est ouverte), bouton désactivé pendant l'appel. Tests de session tâches 3, 9, 13 (le `client_id` ne change pas entre deux appels du même formulaire).

---

### Task 1: BijeKit : DTO, routes, base locale, événements

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift` (`MessageDTO.bijou`, `ConversationDTO.bijouId`, nouveaux DTO)
- Create: `ios/BijeKit/Sources/BijeKit/Models/Bijou.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Models/Requests.swift` (requêtes, `MediaPurpose.banner`)
- Modify: `ios/BijeKit/Sources/BijeKit/Models/Events.swift` (`.bijouChanged`, `.bijouSuggestionChanged`)
- Modify: `ios/BijeKit/Sources/BijeKit/Network/APIClient.swift`, `HTTPAPIClient.swift`, `ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Schema.swift` (`v19-bijoux`), `Store/Records.swift`, `Store/Store.swift`, `Store/Store+Events.swift`, `Store/Queries.swift` (aperçu « 💎 »)
- Modify: `ios/BijeKit/Sources/BijeKit/Sync/SyncEngine.swift` (`setOnBijouChanged`, `setOnBijouSuggestionsChanged`, comme `setOnAiMemoryChanged`)
- Test: `ios/BijeKit/Tests/BijeKitTests/BijouStoreTests.swift`, `SchemaMigrationTests.swift`, `ContractFixturesTests.swift`

**Interfaces:**
- Produces:
  - `enum BijouStatus: String, Codable, Sendable { invited, going, maybe, declined }` ; `enum BijouVisibility: String { private_ = "private", public_ = "public" }` (noms au choix, valeurs fixes) ; `struct BijouCounts { going, maybe, invited: Int }` ; `struct BannerDTO { id: String, width: Int?, height: Int? }` ; `struct BijouResponseDTO { userId, status: BijouStatus, invitedBy: String? }`.
  - `struct BijouDTO: Codable, Equatable, Sendable, Identifiable` avec tous les champs du spec (`startsAt: Date`, `endsAt: Date?`, `cancelledAt: Date?`, `myStatus: BijouStatus?`).
  - `struct BijouCardDTO` : `id, title, startsAt, endsAt?, location?, banner?, visibility?, cancelled: Bool, counts?, goingPreview: [String], header: String?, visible: Bool, myStatus: BijouStatus?, hasMyStatus: Bool` (`hasMyStatus` = la clé `my_status` était présente ; décodeur à la main).
  - `struct BijouSuggestionDTO { id, conversationId, sourceMessageId, title, startsAt: Date?, location: String?, yesUserIds: [String], createdAt }` ; `struct CalendarFeedDTO { url, httpsUrl: String, offered: Bool }` ; `struct BijouPage { items: [BijouDTO], nextBefore: String? }`.
  - `public struct BijouForm: Encodable` (champs de `POST /bijoux` ; `PATCH` encode les mêmes sans `client_id`, `invite_user_ids`, `invite_origin_members`, `suggestion_id`).
  - `MessageDTO.bijou: BijouCardDTO?`, `ConversationDTO.bijouId: String?`, `MessageRecord.bijou`, `ConversationRecord.bijouId`.
  - `APIClient` : `bijoux(when: BijouWhen, before: String?) async throws -> BijouPage`, `bijou(id:) -> BijouDTO`, `createBijou(_ form: BijouForm) -> BijouDTO`, `updateBijou(id:_ form:) -> BijouDTO`, `respond(bijouId:status:) -> BijouDTO`, `invite(bijouId:userIds:) -> BijouDTO`, `shareBijou(id:conversationId:clientId:inviteMembers:) -> MessageDTO`, `cancelBijou(id:) -> BijouDTO`, `bijouSuggestions() -> [BijouSuggestionDTO]`, `dismissSuggestion(id:) async throws`, `calendarFeed() -> CalendarFeedDTO`, `resetCalendarFeed() -> CalendarFeedDTO`, `calendarFeedOffered() async throws`.
  - Store : table `bijoux(id TEXT PRIMARY KEY, json TEXT NOT NULL, startsAt DATETIME NOT NULL)` ; `Store.save(bijoux: [BijouDTO])`, `Store.deleteBijou(id:)`, `Store.bijoux(when:now:) -> [BijouDTO]` (observable par `ValueObservation` comme les autres requêtes), `Store.applyMyBijouStatus(bijouId:status:)` (corrige `my_status` des cartes en base) ; `EventPayload.bijouChanged(String)`, `.bijouSuggestionChanged(String)`.

- [ ] **Step 1: Vérifier le numéro de migration**

Run: `git fetch origin && git show origin/develop:ios/BijeKit/Sources/BijeKit/Store/Schema.swift | grep registerMigration | tail -1`
Expected: `v18-polls`. Sinon, prendre le suivant et renommer `v19-bijoux` partout dans cette tâche.

- [ ] **Step 2: Écrire les tests qui échouent**

`BijouStoreTests.swift` :

```swift
func testFixturesDecode() throws {
    let b: BijouDTO = try Fixture.decode("bijou")
    XCTAssertEqual(b.title, "Les 30 ans de Rob")          // valeurs du spec ; suivre bijou.json de plan 1
    XCTAssertEqual(b.counts, BijouCounts(going: 8, maybe: 3, invited: 5))
    let m: MessageDTO = try Fixture.decode("bijou_message")
    XCTAssertEqual(m.kind, "bijou"); XCTAssertEqual(m.bijou?.visible, true); XCTAssertTrue(m.bijou!.hasMyStatus)
    let h: MessageDTO = try Fixture.decode("bijou_message_hidden")
    XCTAssertEqual(h.bijou?.visible, false); XCTAssertNil(h.bijou?.location); XCTAssertNil(h.bijou?.counts)
    let s: BijouSuggestionDTO = try Fixture.decode("bijou_suggestion"); XCTAssertFalse(s.yesUserIds.isEmpty)
    let f: CalendarFeedDTO = try Fixture.decode("calendar_feed"); XCTAssertTrue(f.url.hasPrefix("webcal://"))
}
func testSharedUpdateKeepsMyStatus() throws {
    // insert bijou_message (my_status "going"), then upsert the same message with my_status removed from the JSON
    // and counts.going + 1 → stored card: myStatus == .going, counts.going == 9
}
func testExplicitNullMyStatusClears() throws { /* same with "my_status": null → nil */ }
func testApplyMyBijouStatusPatchesEveryCard() throws { /* two cards of the same bijou in two conversations → both .maybe */ }
func testBijouWithoutCardFieldDecodes() throws { /* message kind "bijou" with no "bijou" key → bijou == nil, body kept */ }
func testUpcomingAndPastQueries() throws { /* save 3 bijoux (past by ends_at, past by +6h, upcoming) → bijoux(.upcoming, now:) count 1 ascending; .past count 2 descending */ }
func testEventsDecode() throws { /* sync_events.json contains bijou.changed and bijou_suggestion.changed → payloads decoded, store unchanged */ }
func testMessagePreviewForBijou() throws { /* last message kind bijou titled "Les 30 ans de Rob" → list preview "💎 Les 30 ans de Rob" */ }
```

`SchemaMigrationTests` : une base `v18-polls` migrée a la table `bijoux`, les colonnes `messages.bijou`, `conversations.bijouId`, et un curseur vide. `ContractFixturesTests` : ajouter les cinq fixtures.

- [ ] **Step 3: Lancer les tests**

Run: `cd ios/BijeKit && swift test --filter 'BijouStoreTests|SchemaMigrationTests|ContractFixturesTests'`
Expected: FAIL (types absents).

- [ ] **Step 4: Implémenter** les DTO, requêtes, routes HTTP (`send(...)` existant ; `when` en query), faux client (réponses programmables comme pour les sondages), migration `v19-bijoux` (table, deux colonnes JSON/texte, `DELETE` du curseur), fusion de `myStatus` dans l'upsert à côté de celle de `myVotes` (`Store.swift:128`), décodage des deux événements dans `Events.swift`, passage aux rappels du `SyncEngine` sans toucher la base.

- [ ] **Step 5: Lancer les tests**

Run: `cd ios/BijeKit && swift test`
Expected: PASS, tous.

- [ ] **Step 6: Commit**

```bash
git add ios/BijeKit
git commit -m "feat(ios): Bijou DTOs, routes, local storage and events (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 2: BijeKit : règles et libellés `Bijou.swift` (cas partagés)

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/Bijou.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/BijouRulesTests.swift`
- Modify (si des clés manquent) : `contract/cases/bijoux.json`

**Interfaces:**
- Consumes: `BijouDTO`, `BijouCardDTO`, `BijouStatus` (tâche 1).
- Produces: `public enum BijouRules` :
  - `enum FormError: String { titleEmpty = "title_empty", … }` (les 9 codes) et `message(_:) -> String` (textes des Global Constraints) ; `validate(title:startsAt:endsAt:location:description:originalStartsAt:now:) -> [FormError]` (titre rogné ; `start_past`/`start_too_far` ignorés quand `startsAt == originalStartsAt` ; 2 ans = 2 années civiles ; fin ≤ début + 7 jours) ; constantes `maxTitle = 80`, `maxLocation = 200`, `maxDescription = 2000`.
  - `whenLine(_ start: Date, now: Date, calendar: Calendar) -> String`, `dateLine(start:end:now:calendar:) -> String`, `pill(_:calendar:) -> (weekday: String, day: String)`, `goingLabel(_ count: Int) -> String`, `names(_ names: [String], total: Int, verb: NamesVerb) -> String` (`NamesVerb.participate`, `.isKeen`), `section(_ start: Date, now:calendar:) -> String`, `isPast(start:end:now:) -> Bool`, `tag(myStatus:cancelled:past:) -> String?`, `countsLine(_ counts: BijouCounts) -> String`, `organizersLine(names:visibility:) -> String`, `responseButton(_ status: BijouStatus?) -> String`, `cardHeader(header:authorName:mine:) -> String`, `preview(title:) -> String`.
  - Droits : `canRespond(_ b: BijouDTO, now:) -> Bool`, `canInvite(_ b: BijouDTO, me: String) -> Bool` (= `canShare`), `isOrganizer(_:me:) -> Bool`, `canDecline(_:me:) -> Bool`, `inviteAllDefault(_:me:) -> Bool?` (`nil` = interrupteur absent).
  - `badgeCount(_ upcoming: [BijouDTO], now:) -> Int` (invités sans réponse, ni annulés ni passés).
  - `struct CalendarEvent { title, start, end: Date, location: String?, notes: String, url: URL }` ; `calendarEvent(_ b: BijouDTO, server: URL) -> CalendarEvent` ; `ics(_ e: CalendarEvent, uid: String, now: Date) -> String` (VCALENDAR/VEVENT, `UID:<id>@bije`, dates UTC `…Z`, échappement `\\ \; \, \n`, lignes repliées à 75 octets, fins de ligne CRLF) ; `googleTemplateURL(_:) -> URL`, `googleSubscribeURL(webcal: String) -> URL`, `mapsURL(_ location: String) -> URL` (Apple).

- [ ] **Step 1: Vérifier les clés du fichier de cas**

Run: `python3 -c "import json;print(sorted(json.load(open('contract/cases/bijoux.json')).keys()))"`
Expected: au moins `date_line, going, names, past, pill, sections, tag, validation, when_line`. Pour chaque clé absente, l'ajouter avec les lignes des Global Constraints, plus : `date_line` `{"now":"2026-10-20T10:00:00+02:00","zone":"Europe/Paris","starts_at":"2026-10-25T21:00:00+02:00","ends_at":"2026-10-26T02:00:00+01:00","label":"Samedi 25 octobre, 21 h – 2 h"}` et `pill` `{"zone":"Europe/Paris","starts_at":"2026-10-25T22:30:00Z","weekday":"DIM","day":"26"}` (23 h 30 UTC + 1 = dimanche) et `{"zone":"Europe/Paris","starts_at":"2026-10-25T19:00:00Z","weekday":"SAM","day":"25"}`. Mettre à jour `_comment`. Lancer aussi les tests serveur qui lisent ce fichier (`cd server && cargo test bijoux`), qui doivent rester verts.

- [ ] **Step 2: Écrire les tests qui échouent**

`BijouRulesTests.swift`, un test par clé de cas, sur le modèle de `PollTests` (`Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/bijoux.json")`, jetons `TITLE_81`… développés par un `expand()`), `calendar.timeZone = TimeZone(identifier: zone)`, locale `fr_FR` :

```swift
func testValidationCases() { for c in cases.validation { XCTAssertEqual(BijouRules.validate(...).map(\.rawValue), c.errors, c.title) } }
func testWhenLineCases() / testDateLineCases() / testPillCases() / testGoingCases() / testNamesCases() / testSectionCases() / testPastCases() / testTagCases()
func testRights() {
    // private, guests_can_invite false: guest (status invited) → canInvite false; organizer → true
    // private, guests_can_invite true: guest → true; public: user with my_status nil → true
    // owner → canDecline false; other organizer → true; cancelled → canRespond false; past → canRespond false
    // inviteAllDefault: public → nil; organizer private → true; guest private with right → false
}
func testBadgeCount() { /* 4 upcoming: invited, invited+cancelled, going, invited but past → 1 */ }
func testCalendarEventDefaultsToTwoHours() { /* ends_at nil → end == start + 7200 s; title "💎 Les 30 ans de Rob"; notes end with "\n\nhttps://bije.pariente.org/b/<id>" */ }
func testIcsFoldsAndEscapes() { /* 200-char description with "," and ";" → every line ≤ 75 octets, continuation lines start with " ", "\\," present, "\r\n" endings, "DTSTART:20261025T190000Z" */ }
func testGoogleURLs() { /* template: action=TEMPLATE, dates=20261025T190000Z/20261025T210000Z; subscribe: cid= the webcal URL percent-encoded */ }
```

- [ ] **Step 3: Lancer les tests**

Run: `cd ios/BijeKit && swift test --filter BijouRulesTests`
Expected: FAIL.

- [ ] **Step 4: Implémenter `Bijou.swift`** (jours et mois en tableaux français dans le fichier, comme `Poll.swift`, sans dépendre de la locale du système ; tous les calculs de jour avec le `Calendar` reçu).

- [ ] **Step 5: Lancer les tests**

Run: `cd ios/BijeKit && swift test`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add ios/BijeKit contract/cases/bijoux.json
git commit -m "feat(ios): Bijou rules and labels from the shared cases (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 3: BijeKit : actions de session, suggestions, agenda Bije

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Session/LiveSession+Bijoux.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Session/LiveSession.swift` (état observable, branchement des rappels du `SyncEngine`, chargement à l'ouverture)
- Test: `ios/BijeKit/Tests/BijeKitTests/BijouSessionTests.swift`

**Interfaces:**
- Consumes: tâches 1 et 2.
- Produces (sur `LiveSession`, `@MainActor`, tout `async throws` sauf mention) :
  - état : `suggestions: [BijouSuggestionDTO]` (observable), `bijouBadge: Int` (observable, `BijouRules.badgeCount` sur le cache à venir), `calendarFeed: CalendarFeedDTO?`, `bijouUnavailable: Set<String>` (ids en 404).
  - `loadBijoux(_ when: BijouWhen, more: Bool = false)` (première page ou suite par `nextBefore`, enregistre en base) ; `refreshBijou(id:)` (404 → `Store.deleteBijou`, id ajouté à `bijouUnavailable`) ;
  - `createBijou(_ form: BijouForm, banner: Data?) -> BijouDTO` (bannière : `prepareOffMain` puis `uploadMedia(purpose: .banner)`, puis `POST`) ; `updateBijou(id:_ form:banner: BannerChange)` (`BannerChange.keep|.remove|.set(Data)`) ;
  - `respond(_ bijou: BijouDTO, _ status: BijouStatus) -> CalendarOffer` où `enum CalendarOffer { none, offer(CalendarFeedDTO) }` : enregistre le Bijou, appelle `Store.applyMyBijouStatus`, et, si `status == .going` et que le flux (chargé au besoin par `calendarFeed()`) a `offered == false`, renvoie `.offer` ; 409 `bijou_closed` remonte en `BijouError.closed` ;
  - `invite(_ bijouId:, userIds:)`, `shareBijou(_ bijouId:, to conversationId:, inviteMembers: Bool)` (insère le message rendu), `cancelBijou(_:)` ;
  - `reloadSuggestions()`, `dismissSuggestion(_:)` ; `loadCalendarFeed()`, `resetCalendarFeed()`, `markCalendarFeedOffered()` (passe `offered` à `true` en local aussi).
  - Événements : `bijou.changed` → `refreshBijou(id:)` ; `bijou_suggestion.changed` → `reloadSuggestions()`. À l'ouverture de session et à chaque reconnexion : `loadBijoux(.upcoming)` et `reloadSuggestions()` (erreurs ignorées, comme les autres chargements de fond).

- [ ] **Step 1: Écrire les tests qui échouent** (`FakeAPIClient`, store en mémoire)

```swift
func testRespondGoingOffersFeedOnce() async throws {
    // fake: respond → bijou going; calendarFeed → offered false → result .offer
    // after markCalendarFeedOffered(): second respond(.going) → .none, and calendarFeedOffered called once
}
func testRespondPatchesCardsAndBadge() async throws { /* invited bijou + card → respond(.maybe) → card myStatus .maybe, bijouBadge 1 → 0 */ }
func testBijouChangedReloadsAndHandles404() async throws { /* event bijou.changed; fake GET 404 → store no longer has it, bijouUnavailable contains id, badge recomputed */ }
func testSuggestionEventReloads() async throws { /* event bijou_suggestion.changed → bijouSuggestions called, suggestions updated */ }
func testCreateUploadsBannerFirst() async throws { /* banner Data → uploadMedia purpose .banner then createBijou with bannerMediaId = upload id */ }
func testClosedErrorIsTyped() async throws { /* fake 409 bijou_closed → throws BijouError.closed */ }
func testLoadMorePagesWithCursor() async throws { /* page 1 nextBefore "c1" → loadBijoux(.past, more: true) sends before "c1" */ }
```

- [ ] **Step 2: Lancer les tests**

Run: `cd ios/BijeKit && swift test --filter BijouSessionTests`
Expected: FAIL.

- [ ] **Step 3: Implémenter `LiveSession+Bijoux.swift`** et les branchements dans `LiveSession.swift` (même forme que `aiMemoryChanged`).

- [ ] **Step 4: Lancer les tests**

Run: `cd ios/BijeKit && swift test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/BijeKit
git commit -m "feat(ios): Bijou session actions, suggestions and calendar feed (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 4: iPhone et Mac : onglets, colonne d'icônes, liste des Bijoux

**Files:**
- Create: `ios/Bije/Screens/MainTabView.swift` (iPhone), `ios/Bije/Screens/Bijoux/BijouxListView.swift`, `ios/Bije/Design/BijouBanner.swift` (bannière ou dégradé, pastille de date)
- Modify: `ios/Bije/Screens/RootView.swift`, `MacRootView.swift`, `ConversationListView.swift` (retirer le bouton Réglages de la barre d'outils, garder le menu Mac « Profil et réglages… »), `ios/Bije/Screens/SettingsView.swift` (utilisable dans un onglet : sans bouton « Fermer » quand il n'est pas en feuille), `ios/Bije/App/AppServices.swift` (`AppNavigator.section`, `pendingBijouId`), `ios/Bije/App/UITestHooks.swift` (`-BijeUITestBijoux`, `-BijeUITestSection <name>`, `-BijeUITestOpenBijou <id>`), `ios/Bije/Design/PreviewData.swift`, `ios/Bije/Design/Theme.swift` (`Theme.brandGradient`)
- Test: `ios/BijeUITests/BijouxTests.swift`

**Interfaces:**
- Consumes: `LiveSession.loadBijoux`, `bijouBadge`, `Store.bijoux(when:now:)`, `BijouRules.section/whenLine/goingLabel/tag/pill`.
- Produces: `enum RootSection { conversations, bijoux, settings }` ; `AppNavigator.section: RootSection`, `AppNavigator.pendingBijouId: String?` ; `struct BijouBanner(banner: BannerDTO?, startsAt: Date, height: CGFloat, showsPill: Bool)` ; `struct BijouDatePill(startsAt: Date)` ; `BijouxListView(onOpen: (String) -> Void, onCreate: () -> Void)`.

- [ ] **Step 1: Écrire le test UI qui échoue** (`-BijeUITestFixtures -BijeUITestBijoux` : trois Bijoux de `PreviewData` : « Les 30 ans de Rob » invité sans réponse samedi prochain, « Bière » demain où je participe, un passé annulé)

```swift
func testTabsAndList() {
    // tab bar has "Discussions", "Bijoux" (badge "1"), "Réglages"; tap Bijoux
    // segmented "À venir" selected; rows "Bière" then "Les 30 ans de Rob" under "Cette semaine"; "À répondre" on Rob's row
    // tap "Passés" → the cancelled one with "Annulé"; attach screenshot "bijoux-list"
    // tap "Réglages" → SettingsView title visible, no profile button left in Discussions toolbar
}
```

- [ ] **Step 2: Lancer le test**

Run: `cd ios && xcodegen generate && xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/BijouxTests/testTabsAndList`
Expected: FAIL.

- [ ] **Step 3: Implémenter.** iPhone : `RootView` montre `MainTabView` (`TabView` avec `.badge(live.bijouBadge)` sur Bijoux ; chaque onglet a sa `NavigationStack`). Mac : `MacRootView` met une colonne d'icônes fixe (56 pt, `bubble.left.and.bubble.right`, `calendar`, en bas `gearshape` qui ouvre la feuille Réglages actuelle) à gauche du `NavigationSplitView` ; la barre latérale montre la liste des conversations ou `BijouxListView`, le détail la conversation ou la fiche (tâche 5). Liste : `Picker` segmenté « À venir » / « Passés », sections, ligne = vignette 56 pt avec pastille, nom, `whenLine · goingLabel`, étiquette. `.refreshable` et `.task` appellent `loadBijoux`, la dernière ligne charge la suite. Erreur 404 de route : « Le serveur ne gère pas encore les Bijoux. ». Dégradé de marque : `LinearGradient(primary → secondary)` en diagonale (ajouté au thème, absent aujourd'hui).

- [ ] **Step 4: Lancer le test, puis les deux builds**

Run: la commande de l'étape 2, puis les builds `Bije` et `BijeMac` des Global Constraints.
Expected: PASS, `BUILD SUCCEEDED` deux fois.

- [ ] **Step 5: Capture Mac sans souris**, retoucher si besoin

Run: lancer l'app Mac construite avec `--args -BijeUITestFixtures -BijeUITestBijoux -BijeUITestSection bijoux`, `screencapture -l <windowid> /tmp/…/mac-bijoux-list.png`, regarder l'image (contraste, alignement, colonne d'icônes).

- [ ] **Step 6: Commit**

```bash
git add ios
git commit -m "feat(ios): tab bar, Mac icon rail and the Bijoux list (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 5: iPhone et Mac : fiche d'un Bijou, réponse, agenda (📅), agenda Bije

**Files:**
- Create: `ios/Bije/Screens/Bijoux/BijouView.swift`, `BijouResponseButton.swift`, `BijouPeopleSheet.swift` (liste par réponse), `ios/Bije/Screens/CalendarFeedView.swift` (ligne des Réglages et feuille d'offre, un seul composant avec `mode: .settings | .offer`), `ios/Bije/Platform/CalendarAdd.swift` (`#if os(iOS)` `EKEventEditViewController` dans un `UIViewControllerRepresentable` ; `#if os(macOS)` fichier `.ics` ouvert par `NSWorkspace`)
- Modify: `ios/Bije/Screens/SettingsView.swift` (ligne « Agenda Bije »), `ios/project.yml` (`NSCalendarsWriteOnlyAccessUsageDescription` : « Bije ajoute le Bijou à ton agenda. »), `ios/Bije/App/AppDelegate.swift` (`open(_:)` : `type == "bijou"` → `navigator.section = .bijoux`, `pendingBijouId = bijou_id` ; `type == "message"` sans `message_id` → conversation (déjà géré)), `ios/Bije/App/UITestHooks.swift`
- Test: `ios/BijeUITests/BijouxTests.swift`

**Interfaces:**
- Consumes: `LiveSession.respond/refreshBijou/cancelBijou/loadCalendarFeed/resetCalendarFeed/markCalendarFeedOffered`, `BijouRules` (lignes, droits, `calendarEvent`, `ics`, `googleSubscribeURL`, `mapsURL`), `BijouBanner`, `AppNavigator.pendingBijouId`.
- Produces: `BijouView(bijouId: String)` ; `BijouResponseButton(bijou: BijouDTO, compact: Bool)` (réutilisé par la carte, tâche 7) ; `CalendarFeedView(mode:)` ; `CalendarAdd.present(_ event: CalendarEvent)` (iOS : feuille ; Mac : ouvre le fichier).

- [ ] **Step 1: Écrire les tests UI qui échouent**

```swift
func testGuestDetail() {
    // open "Les 30 ans de Rob" (invited): "💬 Discussion Bijou" disabled with "Réponds pour rejoindre la discussion"
    // "Participer" → menu "Je participe" / "Peut-être" / "Non"; choose "Je participe"
    // offer sheet "Retrouve tes Bijoux dans ton agenda" appears once with "Plus tard"; dismiss; button now "✓ Je participe ▾"
    // "Discussion Bijou" enabled; counters "9 participent · 3 peut-être · 4 sans réponse"; screenshot "bijou-guest"
}
func testOrganizerDetail() {
    // open "Bière" (I organize): "＋ Inviter", "↗ Partager", block "Réglages du Bijou" with "🔒 Privé, sur invitation",
    // rows "✎ Modifier le Bijou", "👑 Gérer les organisateurs", bottom "Annuler le Bijou" → confirmation → "Annulé"; screenshot "bijou-organizer"
}
func testOwnerCannotDecline() { /* response menu on "Bière" has no "Non" */ }
func testNotificationOpensBijou() { /* -BijeUITestNotificationTap with a bijou payload → BijouView of that id is shown */ }
func testCalendarFeedRow() { /* Réglages → "Agenda Bije" → four buttons; "Changer de lien" asks the confirmation text */ }
```

(Les fixtures UI répondent aux appels réseau par le faux client de `UITestHooks`, comme `-BijeUITestStats`.)

- [ ] **Step 2: Lancer les tests**

Run: `… -only-testing:BijeUITests/BijouxTests`
Expected: FAIL (nouveaux tests).

- [ ] **Step 3: Implémenter** la fiche dans l'ordre du spec (bannière 200 pt, pastille à cheval ; nom ; ligne organisateurs ; 🕘 `dateLine` ; 📍 lieu en bouton `openURL(mapsURL)` ; grand bouton discussion ; ligne d'actions ; description ; compteurs touchables → `BijouPeopleSheet` ; visages et `names` ; « Réglages de la discussion » pour un membre ; pour l'organisateur : blocs gris et bouton rouge). Le bouton discussion ouvre `conversation_id` dans l'onglet Discussions (si la conversation n'est pas encore en base, attendre la prochaine sync puis ouvrir). Offre : feuille montrée quand `respond` renvoie `.offer`, `markCalendarFeedOffered()` à l'affichage. 📅 : `CalendarAdd.present`. ↗ : feuille de partage (tâche 6, en attendant un bouton sans action masqué). Fiche ouverte qui passe en 404 : alerte « Ce Bijou n'est plus disponible. » puis retour. « Ajouter à Calendrier » : `openURL(URL(string: feed.url))`.

- [ ] **Step 4: Lancer les tests et les builds**

Run: `… -only-testing:BijeUITests/BijouxTests`, puis les deux builds.
Expected: PASS ; `BUILD SUCCEEDED` deux fois.

- [ ] **Step 5: Vérifier 📅 à la main sur le simulateur** : la feuille système d'ajout montre « 💎 Les 30 ans de Rob », le lieu, la fin à +2 h. Mac : capture de la fiche sans souris (`-BijeUITestOpenBijou <id>`), et ouverture du `.ics` dans Calendrier vérifiée une fois par l'utilisateur (le dire dans la PR).

- [ ] **Step 6: Commit**

```bash
git add ios
git commit -m "feat(ios): Bijou detail, responses, add to calendar and the Bije calendar (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 6: iPhone et Mac : formulaire, choix des invités, partage

**Files:**
- Create: `ios/Bije/Screens/Bijoux/BijouComposerSheet.swift`, `ios/Bije/Screens/MemberPickerList.swift` (sélection multiple extraite de `NewConversationView`), `ios/Bije/Screens/Bijoux/BijouShareSheet.swift`
- Modify: `ios/Bije/Screens/NewConversationView.swift` (utilise `MemberPickerList`), `ComposerView.swift` (`onCreateBijou`, entrée « Bijou », `systemImage: "calendar.badge.plus"`, identifiant `composer.bijou`), `ConversationView.swift` (présente la feuille avec la conversation d'origine), `BijouxListView.swift` (« + »), `BijouView.swift` (Inviter, Partager, Modifier)
- Test: `ios/BijeUITests/BijouxTests.swift`

**Interfaces:**
- Consumes: `LiveSession.createBijou/updateBijou/invite/shareBijou`, `BijouRules.validate/message/inviteAllDefault`, `BijouSuggestionDTO`.
- Produces: `BijouComposerSheet(mode: Mode, onDone: (BijouDTO) -> Void)` où `enum Mode { create(origin: String?, suggestion: BijouSuggestionDTO?), edit(BijouDTO) }` ; `MemberPickerList(selected: Binding<Set<String>>, leading: [String], excluded: Set<String>)` (humains seulement : ni IA ni `bije_app`) ; `BijouShareSheet(bijou: BijouDTO)`.

- [ ] **Step 1: Écrire les tests UI qui échouent**

```swift
func testCreateFromComposer() {
    // in « Famille »: "+" → "Bijou"; switch "Inviter tous les membres de Famille" on by default
    // "Créer" with empty name → "Donne un nom au Bijou."; type name, keep default start → "Créer"
    // sheet closes, a card "💎 Tu as créé un Bijou" appears in « Famille »; screenshot "bijou-composer"
}
func testCreateFromSuggestionPrefills() { /* suggestion « Bière demain soir »: name and start filled, Justin and Gabou checked, invite-all switch off */ }
func testEditHidesInvitees() { /* "✎ Modifier le Bijou" → no invitee section; title shows current name */ }
func testShareSheetSwitch() { /* organizer, private → switch on; public bijou → no switch */ }
```

- [ ] **Step 2: Lancer les tests** : Expected: FAIL.

- [ ] **Step 3: Implémenter.** Formulaire = `Form` : bannière (`PhotosPicker` iPhone, `.fileImporter([.image])` Mac, comme la photo de groupe), nom (compteur), début (`DatePicker`, défaut : prochaine heure pleine + 1 h), « Ajouter une fin » qui révèle la fin, lieu, description, « Public », « Les invités peuvent inviter » (si privé), invités (`MemberPickerList`, membres de l'origine en tête, interrupteur « Inviter tous les membres de <nom> »). Erreurs sous chaque champ, après le premier « Créer ». Un `clientId` créé à l'ouverture de la feuille, réutilisé à chaque essai ; bouton désactivé pendant l'appel. Partage : liste des conversations (moi membre, hors discussion de ce Bijou), interrupteur selon `inviteAllDefault`, « Partager » → `shareBijou` puis ouvre la conversation.

- [ ] **Step 4: Lancer les tests et les builds** : Expected: PASS ; `BUILD SUCCEEDED` deux fois.

- [ ] **Step 5: Commit**

```bash
git add ios
git commit -m "feat(ios): Bijou form, invitee picker and share to a conversation (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 7: iPhone et Mac : carte, suggestion, discussion d'un Bijou

**Files:**
- Create: `ios/Bije/Design/BijouCard.swift`, `ios/Bije/Screens/Bijoux/BijouSuggestionBar.swift`
- Modify: `ios/Bije/Screens/MessageBubble.swift` (ou le fichier qui place `PollCard` : `message.bijou` → `BijouCard`), `ConversationView.swift` (barre de suggestion au-dessus du `ComposerView` ; titre d'une discussion de Bijou → fiche), `ConversationDetailsView.swift` (restrictions, « Inviter au Bijou », « Voir le Bijou », « Quitter » = réponse « Non »), `ios/BijeKit/Sources/BijeKit/Presentation/ConversationKind.swift` (cas `.bijou`, `systemImage "calendar"`, `accessibilityLabel` « discussion d'un Bijou »), `ios/BijeKit/Sources/BijeKit/Store/Queries.swift` (`canEditGroup` faux si `bijouId != nil`, `bijouId` exposé dans les détails), `ConversationListView.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/ConversationKindTests.swift`, `ios/BijeUITests/BijouxTests.swift`

**Interfaces:**
- Consumes: `BijouCardDTO`, `BijouResponseButton(compact: true)`, `LiveSession.suggestions/dismissSuggestion/respond`, `BijouRules.cardHeader/whenLine/names/preview`.
- Produces: `ConversationKind.bijou` ; `ConversationKind(kind:visibility:bijouId:)` (le paramètre `bijouId: String? = nil` en dernier) ; `BijouCard(message: MessageDTO, card: BijouCardDTO, mine: Bool)` ; `BijouSuggestionBar(suggestion:, onCreate:, onDismiss:)`.

- [ ] **Step 1: Écrire les tests qui échouent**

```swift
// ConversationKindTests
func testBijouDiscussionHasCalendarIcon() { XCTAssertEqual(ConversationKind(kind: "group", visibility: "private", bijouId: "b1").systemImage, "calendar") }
func testDetailsOfBijouDiscussionAreNotEditable() { /* Queries details for a conversation with bijouId → canEditGroup false even for an admin */ }
// BijouxTests (UI)
func testCardVisibleAndHidden() { /* « Famille » shows the visible card with "Participer" and "Ouvrir", and a hidden one with "🔒 Sur invitation"; tapping the hidden one shows "Demande à un organisateur de t'inviter"; screenshot "bijou-cards" */ }
func testSuggestionBar() { /* -BijeUITestBijoux adds a suggestion in « Famille »: bar shows "💎 Créer un Bijou ?" and "Bière demain soir · Justin, Gabou et Rom1 sont chauds"; ✕ hides it; screenshot "bijou-suggestion" */ }
func testDiscussionTitleOpensBijou() { /* list row of the bijou discussion has the calendar icon; open it, tap title → BijouView */ }
```

- [ ] **Step 2: Lancer les tests** : `swift test --filter ConversationKindTests` et `-only-testing:BijeUITests/BijouxTests`. Expected: FAIL.

- [ ] **Step 3: Implémenter.** Carte : largeur de bulle maximale, bannière 120 pt avec pastille, en-tête, nom, `whenLine · lieu`, visages (`goingPreview`) et `names`, puis `BijouResponseButton(compact:)` et « Ouvrir » (ouvre la fiche) ; annulée : « Annulé », sans boutons ; `visible == false` : bannière, nom, date, « 🔒 Sur invitation ». Barre de suggestion : visible si une suggestion porte sur cette conversation ; « Créer » ouvre `BijouComposerSheet(.create(origin:suggestion:))`.

- [ ] **Step 4: Lancer les tests et les builds** : Expected: PASS ; `BUILD SUCCEEDED` deux fois.

- [ ] **Step 5: Captures** : relire toutes les captures iPhone de `BijouxTests` (résultats `.xcresult`) et Mac (sans souris), corriger contraste, alignements, espacements ; relancer.

- [ ] **Step 6: Commit**

```bash
git add ios
git commit -m "feat(ios): Bijou card, suggestion bar and Bijou discussion rules (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 8: Web : types, API, données, synchro

**Files:**
- Modify: `web/src/lib/api/types.ts` (`Bijou`, `BijouCard`, `BijouSuggestion`, `CalendarFeed`, `BijouStatus`, `Message.kind` + `'bijou'`, `Message.bijou?`, `Conversation.bijou_id?`), `web/src/lib/api/client.ts` (méthodes, `upload(…, 'banner')`), `web/src/lib/sync/data.ts` (`Data.bijoux: Record<Uuid, Bijou>`, `Data.bijouSuggestions: BijouSuggestion[]`, fusion de `my_status`, `emptyData`, `applySnapshot` garde `bijoux`), `web/src/lib/store/cache.ts` (valeurs par défaut au chargement d'un ancien cache), `web/src/lib/api/fixtures.test.ts` (`kind` accepte `'poll'` et `'bijou'`)
- Test: `web/src/lib/sync/data.test.ts` (`describe('bijoux')`), `fixtures.test.ts`, `web/src/lib/api/client.test.ts` (si présent ; sinon dans `data.test.ts`)

**Interfaces:**
- Produces: types ci-dessus (noms des champs = JSON) ; `ApiClient` : `bijoux(when: 'upcoming'|'past', before?: string): Promise<{bijoux: Bijou[]; next: string|null}>`, `bijou(id)`, `createBijou(form: NewBijou)`, `updateBijou(id, form: BijouEdit)`, `respondBijou(id, status)`, `inviteToBijou(id, userIds)`, `shareBijou(id, conversationId, clientId, inviteMembers)`, `cancelBijou(id)`, `bijouSuggestions()`, `dismissBijouSuggestion(id)`, `calendarFeed()`, `resetCalendarFeed()`, `calendarFeedOffered()` ; `applyEvent` : `'bijou.changed'` et `'bijou_suggestion.changed'` ne touchent pas `Data` et ne sont pas dans `NEEDS_CONVERSATION` ; nouvelle fonction `setMyBijouStatus(data, bijouId, status)`.

- [ ] **Step 1: Écrire les tests qui échouent**

```ts
describe('bijoux', () => {
  it('keeps my_status when a shared update omits it', () => { /* upsert bijou_message, then a copy without my_status and counts.going 9 → my_status 'going', going 9 */ })
  it('clears my_status on an explicit null', () => { /* … my_status: null → null */ })
  it('setMyBijouStatus patches every card of that bijou', () => {})
  it('ignores bijou events without touching data', () => { /* applyEvent bijou.changed for an unknown conversation → no UnknownConversation */ })
  it('loads an old cache without bijoux', () => { /* cached Data missing bijoux → bijoux {} */ })
})
// fixtures.test.ts: bijou, bijou_message, bijou_message_hidden, bijou_suggestion, calendar_feed decode with the expected values (titre « Les 30 ans de Rob », visible true/false, url webcal://)
```

- [ ] **Step 2: Lancer** : Run: `cd web && npx vitest run src/lib/sync src/lib/api`. Expected: FAIL.
- [ ] **Step 3: Implémenter** (fusion de `my_status` à côté de celle de `my_votes` dans `upsertMessage` : `'my_status' in incoming`).
- [ ] **Step 4: Lancer** : Run: `cd web && npm test && npm run check`. Expected: PASS, 0 erreur.
- [ ] **Step 5: Commit**

```bash
git add web
git commit -m "feat(web): Bijou types, API client, data and sync events (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 9: Web : règles `bijou.ts` et actions de session

**Files:**
- Create: `web/src/lib/logic/bijou.ts`, `web/src/lib/logic/bijou.test.ts`
- Modify: `web/src/lib/session.svelte.ts` (actions, `bijouBadge` dérivé, chargement à l'ouverture, événements), `web/src/lib/logic/conversationKind.ts` (`'bijou'`)
- Test: `web/src/lib/session.test.ts` (ou le fichier de tests de session existant), `conversationKind.test.ts`

**Interfaces:**
- Consumes: tâche 8.
- Produces: `bijou.ts` exporte les mêmes règles que `BijouRules` (tâche 2), en camelCase : `validateBijou(input, now): FormError[]`, `formErrorMessage`, `whenLine(start, now, zone?)`, `dateLine`, `pill`, `goingLabel`, `names(names, total, verb: 'participate'|'isKeen')`, `section`, `isPast`, `tag`, `countsLine`, `organizersLine`, `responseButton`, `cardHeader`, `bijouPreview`, `canRespond`, `canInvite`, `isOrganizer`, `canDecline`, `inviteAllDefault`, `badgeCount`, `calendarEvent(b, origin)`, `ics(event, uid, now)`, `googleTemplateUrl`, `googleSubscribeUrl`, `mapsUrl` (Google). Fuseau : paramètre `zone` facultatif (`Intl.DateTimeFormat` avec `timeZone`), défaut celui du navigateur. Session : `loadBijoux(when, more?)`, `refreshBijou(id)`, `createBijou(form, banner?: Blob)`, `updateBijou(id, form, banner: 'keep'|'remove'|Blob)`, `respondBijou(bijou, status): Promise<CalendarFeed|null>` (non nul = proposer l'offre), `inviteToBijou`, `shareBijou`, `cancelBijou`, `reloadSuggestions`, `dismissSuggestion`, `loadCalendarFeed`, `resetCalendarFeed`, `markCalendarFeedOffered` ; état `bijouUnavailable: Set<Uuid>`. `ConversationKind` gagne `'bijou'` ; `conversationKind(kind, visibility, bijouId?)`.

- [ ] **Step 1: Écrire les tests qui échouent** : `bijou.test.ts` lit `contract/cases/bijoux.json` (`new URL('../../../../contract/cases/bijoux.json', import.meta.url)`), un `it.each` par clé avec `zone` du cas, plus les mêmes tests locaux que la tâche 2 (droits, pastille, `badgeCount`, `.ics` replié à 75 octets en UTF-8, URLs Google). Session : les mêmes scénarios que la tâche 3 (offre une seule fois, 404 → retiré et `bijouUnavailable`, 409 → `ApiError` `bijou_closed`, bannière téléversée avant la création, `client_id` stable). `conversationKind('group', 'private', 'b1') === 'bijou'`.
- [ ] **Step 2: Lancer** : Run: `cd web && npx vitest run src/lib`. Expected: FAIL.
- [ ] **Step 3: Implémenter.**
- [ ] **Step 4: Lancer** : Run: `cd web && npm test && npm run check`. Expected: PASS.
- [ ] **Step 5: Commit**

```bash
git add web
git commit -m "feat(web): Bijou rules from the shared cases and session actions (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 10: Web : colonne d'icônes, routes, liste, fiche, agenda

**Files:**
- Create: `web/src/ui/IconRail.svelte`, `web/src/ui/BijouxList.svelte`, `web/src/ui/BijouView.svelte`, `web/src/ui/BijouBanner.svelte`, `web/src/ui/BijouResponseButton.svelte`, `web/src/ui/BijouPeople.svelte`, `web/src/ui/CalendarFeed.svelte` (section des Réglages et dialogue d'offre)
- Modify: `web/src/ui/router.svelte.ts` (`{name:'bijoux'}` sur `/b`, `{name:'bijou'; id}` sur `/b/{uuid}`, commentaire d'en-tête), `router.test.ts`, `web/src/ui/Main.svelte` (colonne, panneau latéral selon la route, contenu `BijouView`), `web/src/ui/Settings.svelte` (section « Agenda Bije »), `web/public/sw.js` (`type === 'bijou'` → `/b/{bijou_id}` ; `bijou_suggestion` → `/c/{conversation_id}`), `web/src/app.css` (`--brand-gradient`)
- Test: `router.test.ts`, `web/src/ui/BijouView.test.ts` (rendu avec `@testing-library/svelte` si déjà utilisé par `Composer.test.ts`), `web/e2e/bijoux.spec.ts`

**Interfaces:**
- Consumes: tâche 9.
- Produces: `IconRail({section, badge, onSettings})` ; `BijouView({session, id})` ; `BijouResponseButton({session, bijou, compact})` ; `CalendarFeed({session, mode: 'settings'|'offer', onClose})`. Liste sur `/b` (et non `/bijoux`, qui est une route de l'API : une navigation `GET /bijoux` tomberait sur l'API).

- [ ] **Step 1: Écrire les tests qui échouent**

```ts
// router.test.ts
expect(parse('/b')).toEqual({ name: 'bijoux' })
expect(parse('/b/0f1e2d3c-4b5a-4968-8776-655443322110')).toEqual({ name: 'bijou', id: '0f1e2d3c-4b5a-4968-8776-655443322110' })
// BijouView.test.ts: guest invited → "Participer", disabled "💬 Discussion Bijou" with "Réponds pour rejoindre la discussion";
// organizer → "＋ Inviter", "↗ Partager", "Réglages du Bijou", "Annuler le Bijou"; owner's menu without "Non"
```

`web/e2e/bijoux.spec.ts` (serveur local, deux comptes comme `web.spec.ts`) : A crée un Bijou depuis l'onglet (formulaire de la tâche 11 ; d'ici là, créé par l'API dans le `beforeAll`), B ouvre `/b`, voit la pastille « 1 », ouvre la fiche, « Participer » → « Je participe », la feuille d'offre s'affiche une fois ; 📅 → le menu propose « Google Agenda » (lien contenant `action=TEMPLATE`) et le `.ics` (téléchargement nommé `bijou.ics`, contenu avec `BEGIN:VEVENT`) ; Réglages → « Agenda Bije » → « Copier le lien ». `page.screenshot` de la liste et de la fiche quand `BIJE_SHOT_DIR` est défini.

- [ ] **Step 2: Lancer** : Run: `cd web && npm test`. Expected: FAIL.
- [ ] **Step 3: Implémenter.** Colonne : 64 px, icônes discussion / agenda (badge) en haut, engrenage en bas qui met `settingsOpen = true` ; la section suit la route (`/c/…` et `/` → Discussions, `/b…` → Bijoux). Fiche dans `<section class="content">`, mise en page de la tâche 5 ; « Discussion Bijou » → `router.go('/c/' + conversation_id)` ; 📅 menu (Google, `.ics` par `Blob` + `<a download>`). Fiche en 404 : « Ce Bijou n'est plus disponible. ».
- [ ] **Step 4: Lancer** : Run: `cd web && npm test && npm run check`, puis `cd server && cargo build && cd ../web && npm run build && npm run e2e`. Expected: PASS.
- [ ] **Step 5: Captures** : `BIJE_SHOT_DIR=… npm run e2e -- bijoux`, relire les images, retoucher.
- [ ] **Step 6: Commit**

```bash
git add web
git commit -m "feat(web): icon rail, Bijoux list and detail, calendar add and Bije calendar (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 11: Web : formulaire, partage, carte, suggestion, discussion d'un Bijou

**Files:**
- Create: `web/src/ui/BijouComposer.svelte`, `web/src/ui/MemberPicker.svelte` (extrait de `NewConversation.svelte`), `web/src/ui/BijouShare.svelte`, `web/src/ui/BijouCard.svelte`, `web/src/ui/BijouSuggestionBar.svelte`
- Modify: `NewConversation.svelte` (utilise `MemberPicker`), `Composer.svelte` (prop `onBijou`, entrée « Bijou »), `Composer.test.ts`, `ConversationView.svelte` (barre, formulaire, titre → `/b/{bijou_id}`), `Bubble.svelte` (`message.bijou` → `BijouCard`), `ConversationInfo.svelte` (restrictions, « Inviter au Bijou », « Voir le Bijou », « Quitter » → réponse « Non »), `KindIcon.svelte` (icône d'agenda pour `'bijou'`), `BijouxList.svelte` (« + »), `BijouView.svelte` (Inviter, Partager, Modifier)
- Test: `Composer.test.ts`, `web/src/ui/BijouCard.test.ts`, `web/e2e/bijoux.spec.ts`

**Interfaces:**
- Consumes: tâches 9 et 10.
- Produces: `BijouComposer({session, mode: {kind:'create'; origin?: Uuid; suggestion?: BijouSuggestion} | {kind:'edit'; bijou: Bijou}, onDone, onClose})` ; `MemberPicker({users, selected, leading, excluded})` ; `BijouCard({message, card, session, mine})`.

- [ ] **Step 1: Écrire les tests qui échouent** : `Composer.test.ts` : le menu « + » contient « Bijou » et l'appelle. `BijouCard.test.ts` : carte visible (« Participer », « Ouvrir », « Justin, Gabou et 6 autres participent ») ; cachée (« 🔒 Sur invitation », clic → « Demande à un organisateur de t'inviter ») ; annulée (« Annulé », aucun bouton). e2e : A ouvre une conversation commune, « + » → « Bijou », « Créer » vide → « Donne un nom au Bijou. », remplit et crée ; la carte « 💎 Tu as créé un Bijou » apparaît chez A et chez B ; B clique « Participer » sur la carte → « ✓ Je participe ▾ » ; A partage le Bijou dans une autre conversation (interrupteur présent, allumé) ; la discussion du Bijou porte l'icône d'agenda et son titre ouvre `/b/{id}` ; captures.
- [ ] **Step 2: Lancer** : Run: `cd web && npm test`. Expected: FAIL.
- [ ] **Step 3: Implémenter** (formulaire en dialogue comme `PollComposer.svelte` ; `<input type="datetime-local">` ; `client_id` créé à l'ouverture ; la barre de suggestion lit `session.data.bijouSuggestions` filtrées par conversation).
- [ ] **Step 4: Lancer** : Run: `cd web && npm test && npm run check`, puis l'e2e. Expected: PASS.
- [ ] **Step 5: Captures** (formulaire, cartes, suggestion), retoucher.
- [ ] **Step 6: Commit**

```bash
git add web
git commit -m "feat(web): Bijou form, share, card, suggestion bar and discussion rules (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 12: Android kit : DTO, routes, base (version 15), événements, notifications

**Files:**
- Modify: `android/kit/src/main/java/com/riento/bije/kit/model/Dtos.kt` (`BijouDto`, `BijouCardDto`, `BijouSuggestionDto`, `CalendarFeedDto`, `BannerDto`, `MessageDto.bijou`, `ConversationDto.bijouId`), `model/Requests.kt`, `model/Events.kt` (`BijouChanged`, `BijouSuggestionChanged`), `net/ApiClient.kt` (`MediaPurpose.BANNER("banner", …)`, méthodes), `net/HttpApiClient.kt`, `store/Db.kt` (`VERSION = 15`, table `bijoux`, colonnes, `SCHEMA`), `store/Records.kt`, `store/Store.kt` (fusion de `myStatus`, `applyMyBijouStatus`, `saveBijoux`, `deleteBijou`, `observeBijoux(when, now)`), `store/Queries.kt` (aperçu « 💎 »), `presentation/ReadNotifications.kt` (`PushPayload` : types `bijou` et `bijou_suggestion`), `kit/src/test/.../FakeApiClient.kt`
- Test: `kit/src/test/.../BijouStoreTest.kt`, `DbMigrationTest.kt`, `ContractFixturesTest.kt`, `ReadNotificationsTest.kt` (ou le test existant de `PushPayload`)

**Interfaces:**
- Produces: mêmes noms et sens que la tâche 1, en Kotlin (`suspend`) : `ApiClient.bijoux(whenParam: String, before: String?): BijouPage`, `bijou(id)`, `createBijou(body: JsonObject)`, `updateBijou(id, body)`, `respondBijou(id, status)`, `inviteToBijou(id, userIds)`, `shareBijou(id, conversationId, clientId, inviteMembers): MessageDto`, `cancelBijou(id)`, `bijouSuggestions()`, `dismissBijouSuggestion(id)`, `calendarFeed()`, `resetCalendarFeed()`, `calendarFeedOffered()`. `BijouCardDto.myStatus: String? = MY_STATUS_ABSENT` (constante `"absent"` : clé absente ≠ `null`). `PushPayload.Bijou(bijouId, title, body)`, `PushPayload.BijouSuggestion(conversationId, title, body)`.

- [ ] **Step 1: Vérifier le numéro de base** : Run: `git show origin/develop:android/kit/src/main/java/com/riento/bije/kit/store/Db.kt | grep "VERSION ="`. Expected: `14`. Sinon prendre le suivant.
- [ ] **Step 2: Écrire les tests qui échouent** : les mêmes que la tâche 1 (fixtures, `my_status` absent gardé, `null` efface, toutes les cartes corrigées, message `bijou` sans champ décodé, requêtes à venir/passés, événements de `sync_events.json`, aperçu « 💎 Les 30 ans de Rob ») ; migration 14 → 15 (table, colonnes, curseur effacé ; `aNewFileHasTheCurrentSchema`) ; `PushPayload.parse(mapOf("type" to "bijou", "bijou_id" to "b1", "title" to "💎 Tony t'invite : Les 30 ans de Rob", "body" to "Samedi 25 oct. à 21 h"))` → `Bijou("b1", …)`.
- [ ] **Step 3: Lancer** : Run: `cd android && ./gradlew :kit:testDebugUnitTest` (ou CI). Expected: FAIL.
- [ ] **Step 4: Implémenter.**
- [ ] **Step 5: Lancer** : Expected: PASS.
- [ ] **Step 6: Commit** : `git add android && git commit -m "feat(android): Bijou DTOs, routes, local storage, events and push payloads (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"`

### Task 13: Android kit : règles `Bijou.kt` et actions de session

**Files:**
- Create: `android/kit/src/main/java/com/riento/bije/kit/presentation/Bijou.kt`, `kit/src/test/.../BijouRulesTest.kt`, `kit/src/test/.../BijouSessionTest.kt`
- Modify: `kit/.../session/LiveSession.kt` (actions, `suggestions: StateFlow`, `bijouBadge: StateFlow<Int>`, `calendarFeed`, chargement à l'ouverture, événements), `kit/.../presentation/ConversationKind.kt` (`Bijou`, `of(kind, visibility, bijouId)`)
- Test: ci-dessus, `ConversationKindTest.kt`

**Interfaces:**
- Consumes: tâche 12.
- Produces: `object BijouRules` (mêmes fonctions que la tâche 2, `now: Instant`, `zone: ZoneId`), sauf l'`.ics` (inutile sur Android) ; `calendarEvent(b, server): CalendarEvent(title, start: Instant, end: Instant, location, notes, url)` ; `mapsUrl` (Google). Session : mêmes actions que la tâche 3, `respondBijou(...)` renvoie `CalendarFeedDto?` (non nul = proposer l'offre).
- [ ] **Step 1: Écrire les tests qui échouent** : `BijouRulesTest` lit les cas (`File(System.getProperty("bije.contractFixtures"), "../cases/bijoux.json")`), une méthode par clé, plus droits, `badgeCount`, `calendarEvent` (+2 h, lien) ; `BijouSessionTest` : mêmes scénarios que la tâche 3 ; `ConversationKind.of("group", "private", "b1") == ConversationKind.Bijou`.
- [ ] **Step 2: Lancer** : Run: `cd android && ./gradlew :kit:testDebugUnitTest`. Expected: FAIL.
- [ ] **Step 3: Implémenter.**
- [ ] **Step 4: Lancer** : Expected: PASS.
- [ ] **Step 5: Commit** : `git commit -m "feat(android): Bijou rules from the shared cases and session actions (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"` (avec `git add android` avant)

### Task 14: Android app : barre d'onglets, liste, fiche, agenda

**Files:**
- Create: `android/app/src/main/java/com/riento/bije/ui/bijoux/BijouxScreen.kt`, `BijouScreen.kt`, `BijouBanner.kt`, `BijouResponseButton.kt`, `BijouPeopleSheet.kt`, `ui/settings/CalendarFeedSection.kt` (ligne, écran et feuille d'offre), `ui/bijoux/CalendarIntents.kt` (`ACTION_INSERT` et carte, enveloppés dans `runCatching` comme `FileOpener`)
- Modify: `ui/MainScreen.kt` (`Scaffold` + `NavigationBar` sur `list`, `bijoux`, `settings` ; routes `bijoux`, `bijou/{id}`), `ui/list/ConversationListScreen.kt` (retirer l'icône Réglages), `ui/theme/Theme.kt` (`BijePalette.brandGradient: Brush`, clair et sombre), `push/MessageNotifications.kt` (notification Bijou : `Target.Bijou(id)`, suggestion : conversation), `MainActivity.kt` (intent → route `bijou/{id}`)
- Test: `app/src/test/.../BijouScreenTest.kt` (Robolectric + `createComposeRule`, comme les tests d'écran existants), `MessageNotificationsTest.kt`

**Interfaces:**
- Consumes: tâche 13.
- Produces: `BijouxScreen(live, onOpen, onCreate)`, `BijouScreen(live, bijouId, onOpenConversation, onEdit, onShare, onInvite, onBack)`, `BijouResponseButton(bijou, compact, onRespond)`, `CalendarIntents.add(context, event)`, `CalendarIntents.openMap(context, location)`.

- [ ] **Step 1: Écrire les tests qui échouent** : barre d'onglets (« Discussions », « Bijoux » avec badge « 1 », « Réglages ») ; fiche invité (« Participer », discussion grisée et texte d'aide), organisateur (« ＋ Inviter », « ↗ Partager », « Réglages du Bijou », « Annuler le Bijou » avec confirmation), propriétaire sans « Non » ; `CalendarIntents.add` produit un `Intent` `ACTION_INSERT` sur `CalendarContract.Events.CONTENT_URI` avec `EXTRA_EVENT_BEGIN_TIME`, `EXTRA_EVENT_END_TIME` (+2 h), `TITLE` « 💎 … », `EVENT_LOCATION`, `DESCRIPTION` finissant par le lien ; une notification Bijou ouvre `bijou/{id}`.
- [ ] **Step 2: Lancer** : Run: `cd android && ./gradlew :app:testDebugUnitTest`. Expected: FAIL.
- [ ] **Step 3: Implémenter** (mise en page de la tâche 5 ; offre en `ModalBottomSheet` ; « Ajouter à Google Agenda » par `LocalUriHandler`).
- [ ] **Step 4: Lancer** : Run: `./gradlew :app:testDebugUnitTest :app:lintDebug`. Expected: PASS.
- [ ] **Step 5: Captures émulateur** (`./gradlew :app:installDebug`, serveur local `http://10.0.2.2:8080`, `adb exec-out screencap -p`) : liste, fiche invité, fiche organisateur ; retoucher.
- [ ] **Step 6: Commit** : `git commit -m "feat(android): navigation bar, Bijoux list and detail, calendar add and Bije calendar (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"` (avec `git add android` avant)

### Task 15: Android app : formulaire, partage, carte, suggestion, discussion d'un Bijou

**Files:**
- Create: `ui/bijoux/BijouComposer.kt`, `ui/common/MemberPicker.kt` (extrait de `NewConversationScreen`), `ui/bijoux/BijouShareSheet.kt`, `ui/conversation/BijouCard.kt`, `ui/conversation/BijouSuggestionBar.kt`
- Modify: `ui/newconversation/NewConversationScreen.kt`, `ui/conversation/Composer.kt` (`onCreateBijou`, `DropdownMenuItem` « Bijou », tag `composer.attach.bijou`), `ui/conversation/MessageBubble.kt` (`message.bijou?.let { BijouCard(...) }`), `ui/conversation/ConversationScreen.kt` (barre, formulaire, titre → fiche), `ui/details/ConversationDetailsScreen.kt` (restrictions, « Inviter au Bijou », « Voir le Bijou », « Quitter » → « Non »), `ui/list/ConversationListScreen.kt` (`ConversationKindIcon` : `Bijou -> Icons.Filled.DateRange`), `ui/MainScreen.kt` (routes `bijou/new?origin={origin}&suggestion={suggestion}`, `bijou/{id}/edit`)
- Test: `app/src/test/.../BijouCardTest.kt`, `BijouComposerTest.kt`, `ComposerTest.kt`

**Interfaces:**
- Consumes: tâches 13 et 14.
- Produces: `BijouComposer(live, mode: BijouComposerMode, onDone, onDismiss)` (`sealed interface BijouComposerMode { Create(origin, suggestion); Edit(bijou) }`), `MemberPicker(users, selected, leading, excluded, onToggle)`, `BijouCard(message, card, mine, actions)`.

- [ ] **Step 1: Écrire les tests qui échouent** : les mêmes cas que la tâche 11 (menu « + », erreur de nom vide, interrupteur « Inviter tous les membres de Famille » allumé par défaut et éteint depuis une suggestion avec les personnes cochées, carte visible / cachée / annulée, icône d'agenda de la discussion).
- [ ] **Step 2: Lancer** : Expected: FAIL.
- [ ] **Step 3: Implémenter** (dates par `DatePickerDialog` + `TimePickerDialog` Material 3 ; `clientId` gardé par `rememberSaveable`).
- [ ] **Step 4: Lancer** : Run: `./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest :app:lintDebug`. Expected: PASS.
- [ ] **Step 5: Captures émulateur** (formulaire, carte, suggestion), retoucher.
- [ ] **Step 6: Commit** : `git commit -m "feat(android): Bijou form, share, card, suggestion bar and discussion rules (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"` (avec `git add android` avant)

### Task 16: Tableau des fonctionnalités, notes de version, vérifications, PR

**Files:**
- Modify: `docs/fonctionnalites.md`, `docs/notes-de-version.md`

- [ ] **Step 1: Tableau.** Ajouter (ou compléter, si plan 1 a déjà mis la colonne Serveur) une section « Bijoux » avec une ligne par fonctionnalité visible : onglet et liste ; fiche ; créer et modifier ; carte dans une conversation ; répondre ; partager ; suggestion « Qui est chaud ? » ; discussion d'un Bijou ; 📅 ajouter à mon agenda ; agenda Bije ; notifications Bijou. Colonnes iPhone, Mac, web, Android ✅ ; note Mac pour 📅 (« fichier .ics ouvert dans Calendrier ») ; web : Réglages en modale. Espace U+00A0 avant `:` `;` `?` `!`. « Dernière mise à jour : <date> ».
- [ ] **Step 2: Notes de version** : une ligne sous `## Prochaine version` (« Bijoux : créez un événement, invitez, répondez… » ; vouvoiement non requis ici, suivre le ton du fichier).
- [ ] **Step 3: Vérifier le lien d'abonnement Google** (exigé par le spec) : ouvrir `googleSubscribeURL` avec un vrai compte Google sur ordinateur. S'il n'ajoute pas l'agenda, retirer « Ajouter à Google Agenda » des quatre clients au profit de « Copier le lien » + le texte de secours, et le noter dans la PR.
- [ ] **Step 4: Toutes les vérifications** des Global Constraints (BijeKit, deux builds, tests UI iPhone, web unitaires + e2e, Android ou CI). Expected: tout vert. Tests UI Mac : seulement avec l'accord de l'utilisateur.
- [ ] **Step 5: Relire toutes les captures** (iPhone, Mac, web, Android) une dernière fois ; les joindre à la PR.
- [ ] **Step 6: Commit, fusion de `develop`, PR** vers `develop` (description avec captures, une phrase BIJE inventée pour les Bijoux, l'issue #228, les écarts tranchés de ce plan). Ne pas fusionner.

```bash
git add docs/fonctionnalites.md docs/notes-de-version.md
git commit -m "docs: feature table and release notes for Bijoux clients (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git fetch origin && git merge origin/develop
```

## Self-review (fait en écrivant ce plan)

- **Couverture du spec** : navigation (4, 10, 14) ; onglet, segments, sections, pastille (2, 4, 9, 10, 13, 14) ; fiche invité et organisateur, compteurs, liste par réponse, lieu (5, 10, 14) ; formulaire, entrées « + » de l'onglet, du champ de saisie et de la suggestion, modification sans invités (6, 11, 15) ; carte visible, cachée, annulée, en direct (1, 7, 8, 11, 12, 15) ; répondre, offre d'agenda une fois, propriétaire sans « Non », organisateur qui perd son rôle, 409 (3, 5, 9, 13) ; discussion (icône, titre, pas de renommage, inviter, quitter) (7, 11, 15) ; suggestion (barre, ✕, création pré-remplie, notification) (3, 5, 7, 11, 12, 15) ; notifications (5, 10, 12, 14) ; agenda Bije et 📅 (2, 5, 10, 14) ; stockage local (1, 8, 12) ; tableau (16). Hors périmètre respecté : pas de partage hors de Bije, pas de liens universels.
- **Types** : `BijouRules` / `bijou.ts` / `BijouRules` Kotlin portent les mêmes noms ; `respond` renvoie l'offre sur les trois clients ; `my_status` absent ≠ `null` partout (`hasMyStatus`, `'my_status' in`, `MY_STATUS_ABSENT`).
- **Points à aligner avec plan 1** (écrits en tête) : forme de la page `GET /bijoux`, forme de `banner`, clés des notifications, clés de `bijoux.json`.

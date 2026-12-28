# Index de la documentation

Où trouver le spec, le plan, la migration et les cas partagés de chaque fonctionnalité. Une ligne par fonctionnalité, ajoutée par la PR qui la livre. Ce que fait chaque client : `fonctionnalites.md`.

Chemins : specs dans `docs/superpowers/specs/`, plans dans `docs/superpowers/plans/` (terminés : `plans/archive/`), migrations dans `server/migrations/`, cas partagés dans `contract/cases/`.

## Socle

| Sujet | Spec | Plan | Où |
|---|---|---|---|
| Design v1 | `2026-09-30-bijsender-design.md` | | |
| Serveur | | `2026-09-30-server.md` | `server/`, `server/README.md`, IA derrière le trait `AiProvider`, par l'AI SDK (`ai/`) |
| iPhone (BijeKit et app SwiftUI, XcodeGen) | | `2026-09-30-ios.md` | `ios/`, `ios/README.md`, suivis dans `docs/superpowers/followups/` |
| Déploiement (alwaysdata, `https://bije.pariente.org`) | | `2026-10-01-deploy.md` | `deploy/README.md` |
| Déploiement automatique (release GitHub, `autodeploy.sh`, Xcode Cloud) | | `2026-10-03-server-autodeploy.md` | |
| Règles multi-clients | `2026-10-03-client-parity-design.md` | `2026-10-04-client-parity.md` | |
| Mac (#16) | `2026-10-03-macos-client-design.md` | `2026-10-04-macos-client-1.md` | la cible `Bije` se construit aussi pour macOS, écarts dans `ios/Bije/Platform/`. Push et Xcode Cloud Mac faits (#54, #48) ; reste les tests UI Mac |
| Web (#68) | `2026-10-06-web-client-design.md` | `2026-10-06-web-client-1-server.md`, `…-2-web.md` | `web/`, servi par le serveur (`WEB_DIR`). Règles de BijeKit reprises : `docs/superpowers/research/2026-10-06-bijekit-logic-for-web.md` |
| Android (#33) | `2026-10-06-android-client-design.md` | `2026-10-06-android-1-foundation.md`, `…-android-2-conversation.md` | `android/` (modules `kit`, équivalent de BijeKit, et `app`), `android/README.md`, APK signé publié par GitHub Actions (`android.yml`) sur `main`, rattrapage (push FCM…) #74 |
| Contrat de l'API | `docs/superpowers/research/2026-09-30-server-api.md` | | exemples dans `contract/fixtures/` |
| API publique (OpenAPI) | | | générée depuis le code (utoipa : `#[utoipa::path]` sur les handlers, `routes!` dans `app.rs`), servie à `/openapi.json`, mise en page à `/docs/api` (`server/src/openapi/`), commitée dans `contract/openapi.json` ; tests : `contract/README.md` |
| Notes de version | | | `docs/notes-de-version.md` (règles en tête). Reprises par les releases GitHub, TestFlight (`ios/ci_scripts/ci_post_xcodebuild.sh`) et le groupe choisi par `deploy/release-group.sh` (`server/src/release_notes.rs`) |
| Backlog | | | issues GitHub (`docs/backlog.md`) |

## Fonctionnalités

| Fonctionnalité | Spec | Plan | Migration | Cas partagés | Code |
|---|---|---|---|---|---|
| Lot de backlog n° 1 (10 fonctionnalités) | | `2026-10-03-backlog-batch-1.md` | | | |
| Stats de réactions et roi de la conversation | `2026-10-03-reaction-stats-design.md` | `2026-10-04-reaction-stats.md` | | | |
| Porte filtrante devant Ollama (#18) | `2026-10-04-ollama-gate-design.md` | `2026-10-04-ollama-gate.md` | | | |
| Messages vocaux | `2026-10-12-voice-messages-design.md` | `2026-10-12-voice-messages-1-server.md`, `…-2-clients.md` | | | |
| Personnalités de l'IA (`@iavener`, `@iada`…) | `2026-10-12-ai-personas-design.md` | | `0009_ai_personas.sql` | | `server/src/ai/personas.rs` |
| Description du groupe et consignes de l'IA (#95) | `2026-10-12-group-description-ai-instructions-design.md` | `2026-10-12-group-description-ai-instructions.md` | | | |
| Aperçu des liens, liens sans `http(s)://` (#121) | `2026-10-13-link-previews-design.md` | `2026-10-13-link-previews-1-bare-links.md`, `…-2-cards.md` | | `links.json` | |
| Propriétaire, admins, rôle des nouveaux membres | `2026-10-14-group-owner-roles-design.md` | | `0012_group_owner.sql` (rattrapage : tout le monde admin) | | |
| Groupes publics et privés, messages directs (#15) | `2026-10-14-public-groups-design.md` | | `0014_group_visibility.sql` | `public_groups.json` | |
| Bouton « Groupes publics », pastille, activité | `2026-10-20-public-groups-discovery-design.md` | | `0028_public_groups_discovery.sql` | `public_groups.json` | `server/src/public_groups.rs` |
| « Qui a lu », accusés de lecture | `2026-10-14-read-by-design.md` | | | `read_by.json` | |
| Marquer comme non lue | `2026-10-14-mark-unread-design.md` | | `0017_marked_unread.sql` | | |
| Envoi de fichiers, bouton « + » | `2026-10-14-file-attachments-design.md` | | | `files.json` | |
| Vidéos, entrée « Photo ou vidéo » du bouton « + » | `2026-11-12-video-messages-design.md` | | `0040_video_messages.sql`, `0041_auto_save_videos.sql` (#358) | `videos.json`, `share.json` (#356) | `server/src/media/video.rs` (vérification du conteneur, sans décodage), `server/src/media/mp4.rs` (lecteur de boîtes commun avec les vocaux) ; envoi écrit sur disque au fil de l'eau et médias servis par plages (`MediaStore::read_range`) ; web `web/src/lib/logic/video.ts`, `web/src/ui/video.ts` |
| Agents IA par MCP (brancher son propre assistant, OAuth 2.1 intégré, serveur seul) | `2026-10-14-mcp-agents-design.md` | `2026-10-14-mcp-agents.md` | `0022_mcp_agents.sql` | | `server/src/oauth/`, `server/src/mcp/`, section 10 du contrat |
| Agents IA : limites et marque « via l'IA de … » | `2026-10-17-agent-limits-and-mark-design.md` (suite de `2026-10-14-mcp-agents-design.md`) | | `0023_agent_messages.sql` | | |
| Menus du champ de saisie (« @ » #159, « :nom » #160) | `2026-10-15-composer-autocomplete-design.md` | | | | `web/src/ui/SuggestionMenu.svelte`, `web/src/lib/logic/suggestionMenu.ts` ; Apple `SuggestionMenuState`, `SuggestionMenu` |
| Mémoire de l'IA par groupe | `2026-10-15-ai-memory-design.md` | `2026-10-15-ai-memory-1-server.md`, `…-2-clients.md` | | | |
| GIF (#13, Klipy) | `2026-10-15-gif-design.md` | `2026-10-15-gif-1-server.md`, `…-2-clients.md` | | | faux Klipy : `server/tests/common/klipy.rs` |
| Notifications web onglet fermé (Web Push, #70) | `2026-10-16-web-push-design.md` | | `0021_web_push.sql` | | `server/src/push/webpush.rs` (chiffrement et VAPID avec `ring`, clé créée au démarrage), `web/public/sw.js`, `web/src/lib/push/webPush.ts` |
| Partager vers Bije (iPhone, Mac #193, Android), conversations dans la feuille du système (iPhone, Android) | `2026-10-16-share-to-bije-design.md` | | | `share.json` | extension `ios/BijeShare/` (cible `BijeShare`, groupe d'apps `group.com.riento.bije` sur iPhone, `L4P667F5UD.com.riento.bije` sur Mac), `android/app/src/main/java/com/riento/bije/share/ShareActivity.kt` ; conversations proposées : `ios/BijeKit/Sources/BijeKit/Session/ShareSuggestions.swift`, `…/share/ShareShortcuts.kt` |
| Sondages | `2026-10-17-polls-design.md` (« Composants natifs », 2026-12-27) | | `0025_polls.sql` | `polls.json` | `server/src/polls.rs` ; `PollCard`, `PollSheets` et le formulaire sur iPhone, Mac et Android |
| Suggestion de réponse locale, expérimentale, Mac et web (#217 ; iPhone #218, Android #219) | `2026-10-17-local-reply-suggestions-design.md` | `2026-10-18-local-reply-suggestions.md` | | | |
| Réglages d'une conversation, blocage des agents (#224) | `2026-10-20-conversation-settings-redesign-design.md` | `2026-10-20-conversation-settings-1-server.md`, `…-2-clients.md` | `0026_agents_blocked.sql` | | |
| Médias, liens et fichiers, enregistrement des photos | `2026-10-20-media-links-files-design.md` | `2026-10-12-save-photos.md` | `0030_auto_save_photos.sql` | `save_photos.json` | `server/src/shared.rs` |
| Styles des autres par conversation (#32) | `2026-10-20-others-styles-per-conversation-design.md` | | `0029_others_styles_per_conversation.sql` | | |
| Bijoux, les événements (#228) | `2026-10-20-bijoux-design.md` | `2026-10-20-bijoux-1-server.md`, `…-2-clients.md` | | `app_links.json` | lien `/b/<id>` ouvert dans les apps (liens universels et vérifiés) : `server/src/app_links.rs`, `AppLink` (BijeKit et `kit`) |
| Bijou ajouté à l'agenda par 📅 (#255) | `2026-10-21-bijou-calendar-sync-design.md` | `2026-10-21-bijou-calendar-sync.md` | | `calendar_sync.json` | |
| Surnom et titre par conversation (#261) | `2026-10-21-nickname-title-design.md` | `2026-10-21-nickname-title.md` | `0032_member_nickname.sql` | `nicknames.json` | |
| Commandes « / » (#267, `/rappel` #260 alias `/remind`, raccourcis `/sondage` et `/bijou`) | `2026-10-21-slash-commands-design.md` | `2026-10-21-slash-commands.md` | `0033_reminders.sql` | `commands.json` | `server/src/commands/` (une commande = un fichier + une entrée de la liste) |
| Traduire un message (`/traduire`, `/reecrire`) | `2026-11-04-translate-command-design.md` | | `0036_message_translation.sql`, `0042_message_translations.sql` (traduction privée) | `commands.json` (`languages`, `translate_args`) | `server/src/commands/translate.rs` |
| Emoji comme photo de groupe | | | `0035_conversation_avatar_emoji.sql` | | contrat : « Group emoji » sous `PATCH /conversations/{id}` |
| Conversation avec soi-même, « Toi », et rappels perso | `2026-10-24-self-conversation-design.md` | | | `self_conversation.json` | `conversations::self_conversation`, `/rappelperso` dans `server/src/commands/remind.rs` |
| Recherche dans les messages, globale et dans une conversation (#31) | `2026-11-05-message-search-design.md` | | `0037_message_search.sql` (fonction `bije_fold`, colonne générée `messages.search_text`) | `message_search.json` | `server/src/search.rs` (route et outil MCP `search_messages`) ; logique `MessageSearch` (BijeKit, `kit`), `web/src/lib/logic/messageSearch.ts` |
| Demander à l'IA dans la recherche (suite de #31) | `2026-11-06-ask-ai-search-design.md` | | `0038_ai_ask.sql` (type `ask` du journal `ai_requests`, conversation facultative) | | `server/src/ai/ask.rs` (`POST /search/ask`) ; logique `AskAI` (BijeKit), `AskAi` et `AskAiController` (`kit`), `web/src/lib/logic/askAi.ts` |
| Bijoux d'une conversation : section de ses infos, recherche dans les discussions de ses Bijoux | `2026-11-20-conversation-bijoux-design.md` | | | | `GET /conversations/{id}/bijoux` (`server/src/bijoux/routes.rs`, `of_conversation`), `include_bijoux` de `GET /search/messages` (`search::Scope`) ; fixture `conversation_bijoux.json` |
| Toucher une réaction pose la même, appui long : « Réactions » | | | | `reaction_capsule_tap.json` | `ReactionSummary.tapRemoves` (BijeKit, kit Android), `chipTapRemoves` (`web/src/lib/logic/reactions.ts`) ; liste web `web/src/ui/ReactionsList.svelte` |
| Signaler un message, bloquer une personne, conditions d'utilisation (#3, App Store règle 1.2) | `2026-12-26-report-block-design.md` | | `0043_reports_blocks.sql` | | `server/src/moderation.rs` (routes, groupe de modération, commandes `server reports`, `delete-message`, `remove-user`, `moderation-group`) ; page des conditions (`server/legal/conditions.html`) ; logique `Blocking.swift` et `LiveSession+Moderation.swift` (BijeKit), `presentation/Blocking.kt` (`kit`) et `ui/safety/Safety.kt`, `web/src/lib/logic/blocking.ts` et `report.ts` |
| Préparation App Store : site vitrine, pages légales par serveur, plus de serveur par défaut, serveur de démonstration (#5) | `2026-12-26-app-store-prep-design.md` | | | | site `site/` (Cloudflare Pages, `chat.bije.dev`) ; `OPERATOR_NAME`, `OPERATOR_CONTACT` (`server/src/config.rs`) ; `server demo-seed` ; `InviteCode.serverURL` (BijeKit), `InviteLink` (`kit`) |
| Serveur en un clic : code d'installation, groupe de modération automatique, invitations dans l'app, page « Héberger » | `2026-12-27-one-click-server-design.md` | | `0044_invited_by.sql` | `auth_setup.json`, `invite.json`, `invite_list.json` | `GET /auth/setup`, `/invites` (serveur) ; iPhone et Mac : `InviteView.swift`, `Invites.swift`, `LiveSession+Invites.swift` ; Android : `InvitesScreen.kt`, `presentation/Invites.kt` ; web : `InviteSomeone.svelte`, `FirstAccount.svelte`, `logic/setup.ts`, `logic/invites.ts` ; `site/heberger.html` ; `deploy/railway.md` |
| Relais des notifications (#13) : relais `bije-relay`, contenu chiffré de bout en bout, envoi direct en transition | `2026-12-27-push-relay-design.md` | | `0046_push_relay.sql` | `push_seal.json` | `relay/` (`relay/README.md`, `Dockerfile.relay`), `push-core/` (envoi APNs et FCM partagé) ; serveur : `push/relay.rs`, `push/seal.rs`, `POST /devices/push-token` (`push_key`, `key_id`, `apns_sandbox`), `/.well-known/bije-relay/{nonce}` ; `tools/push_seal_vectors.py` ; apps : `ios/BijeKit/.../Push/SealedBox.swift` et extension `ios/BijeNotifications/`, `android/kit/.../push/PushSeal.kt` (Bouncy Castle) |
| Plusieurs serveurs en même temps (#4) : liste unifiée, filtres, pastille du serveur, « Mon serveur » | `2026-12-27-multi-server-design.md` | | `0045_server_admin_appearance.sql` | `server_info.json`, `server_color.json`, `server_badges.json` | serveur : `server/src/server_info.rs` (`/server/info`, `/server/icon`, `server admin`), `GET /users/me`, `GET /auth/invite/{code}` ; iOS : `ios/BijeKit/.../Accounts/` ; Android : `android/kit/.../accounts/` ; web : `web/src/ui/MyServer.svelte`, `web/src/lib/logic/serverInfo.ts` |
| L'IA du serveur : tous les fournisseurs par l'AI SDK de Vercel, internet et code pour `@ia`, accord de chaque groupe | `2026-12-28-ai-providers-design.md` | | `0047_ai_providers.sql` | `server_ai.json`, `server_ai_test.json` | `ai/` (`ai/README.md`, processus Node) ; serveur : `server/src/ai/` (`service.rs`, `bridge.rs`, `consent.rs`, `settings.rs` : `/server/ai`) ; web : `web/src/lib/logic/{serverAi,aiConsent}.ts`, `web/src/ui/ServerAi.svelte` |

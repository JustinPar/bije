# Client Android : design

Date : 2026-10-06
Statut : v1 livrée le 2026-10-06 (PR vers `develop`). Rattrapage : #74
Issue : #33. S'appuie sur `2026-10-03-client-parity-design.md` (règles de cohérence entre clients).

## 1. Intention

Une app Android native de Bije, pour que Jean (et tout ami sur Android) rejoigne les conversations. Mêmes fonctionnalités que l'iPhone, avec l'ergonomie d'Android.

Critères de réussite :
- Chaque ligne de `docs/fonctionnalites.md` a une colonne Android : ✅, « sans objet » justifié, ou ❌ avec l'issue de rattrapage.
- On s'inscrit avec un lien d'invitation, on se connecte, on lit et écrit dans ses conversations, en temps réel, et hors ligne en lecture avec envoi différé.
- L'APK s'installe par-dessus la version précédente sans perdre la session ni le cache.
- Le serveur, l'iPhone, le Mac et le web ne changent pas.

## 2. Décisions

| Sujet | Décision |
|---|---|
| Périmètre | Parité complète avec l'iPhone dès la v1, **sauf les notifications push** (section 8) |
| Langage, interface | Kotlin, Jetpack Compose, Material 3 |
| Versions | `minSdk` 26 (Android 8), `targetSdk` et `compileSdk` 36 |
| Identifiant | `com.riento.bije`, comme l'app Apple |
| Tests | Émulateur seulement (Jérémy n'a pas d'appareil Android) ; Jean teste ensuite sur un vrai téléphone |
| Distribution | APK signé, joint à une release GitHub par la CI et envoyé aux testeurs par Firebase App Distribution (section 9) |
| Serveur | Aucun changement : Android s'authentifie par l'en-tête `Authorization`, comme l'iPhone |
| Jean | Le chantier démarre sans lui ; il arrive quand un APK existe |

## 3. Architecture

Projet Gradle dans `android/`, deux modules :

- `:kit` (bibliothèque Android) : l'équivalent de `BijeKit`. Modèles et décodage du contrat, client HTTP, cache local, synchronisation, WebSocket, file d'envoi, session, logique de présentation. Aucune dépendance à Compose. Testé sur la JVM (JUnit, Robolectric pour le cache SQLite).
- `:app` : écrans Compose, navigation, appareil photo, sélecteur de photos, presse-papiers, cycle de vie.

Bibliothèques : OkHttp (HTTP et WebSocket), kotlinx.serialization (JSON), SQLite d'Android (`SQLiteOpenHelper`, le SQL de BijeKit repris tel quel), Coil 3 (images, avec l'en-tête `Authorization` pour `/media`), Navigation Compose, `androidx.emoji2:emoji2-emojipicker` (choix d'un emoji), DataStore (réglages). Pas d'injection de dépendances : un objet `AppServices` construit à la main, comme sur iOS.

Correspondance avec BijeKit, unité par unité :

| BijeKit | `:kit` |
|---|---|
| `Models/` (DTO, événements, requêtes) | `model/`, kotlinx.serialization, clés inconnues ignorées |
| `Network/` (`HTTPAPIClient`, multipart, `WebSocketClient`) | `net/` (OkHttp) |
| `Store/` (GRDB : schéma, requêtes, événements, outbox, dossiers, réactions rapides) | `store/` (SQLite, mêmes tables, requêtes observées en `Flow`) |
| `Sync/` (`SyncEngine`, `Outbox`) | `sync/` |
| `Realtime/` (connectivité, lecture, état temps réel) | `realtime/` (`ConnectivityManager`) |
| `Session/` (`SessionController`, `LiveSession`, `TokenStore`, validation, code d'invitation) | `session/` ; jeton chiffré par une clé du Keystore Android |
| `Presentation/` (Markdown, mentions, regroupement, dates, couleurs, réactions, stats, non-lus…) | `presentation/`, mêmes règles, mêmes cas de test |
| `Media/` (préparation des images) | `media/` : JPEG, côté long 2048 px, qualité 0,85 comme BijeKit, rotation EXIF appliquée |

Les règles à reprendre sont relevées dans `docs/superpowers/research/2026-10-06-bijekit-logic-for-web.md`. Pour tout point qu'il ne couvre pas, la référence est le code et les tests de BijeKit.

## 4. Cycle de vie et temps réel

- **App au premier plan** : WebSocket ouvert (ping toutes les 30 s, reconnexion avec attente croissante de 1 à 60 s, comme BijeKit), synchro sur `poke`, à l'ouverture et au retour du réseau. Présence et « écrit… » en direct.
- **App en arrière-plan** : WebSocket fermé (`ProcessLifecycleOwner`), comme l'iPhone. Les envois en attente partent au retour au premier plan ou du réseau ; pas de tâche en arrière-plan en v1.
- **Lecture** : un message n'est marqué lu que si l'app est au premier plan et la conversation affichée.

## 5. Écrans

Pile de navigation, comme l'iPhone :
- **Accueil** : connexion (nom, mot de passe), inscription (code d'invitation ou lien), changement d'URL du serveur (par défaut `https://bije.pariente.org`).
- **Liste des conversations** : non-lus, recherche (nom, membre, personne), sourdine, vue dossiers ou récence, nouvelle conversation, réglages.
- **Conversation** : en-tête (photo, nom, membres ou « en ligne »), bulles regroupées, barre « non lus », bouton pour revenir au dernier message, citation touchable, glisser vers la droite pour répondre, appui long pour le menu façon WhatsApp (réactions rapides, n'importe quel emoji, répondre, copier, modifier, supprimer), « qui a réagi », « Lu par n », historique plus ancien en remontant (`GET /conversations/{id}/messages?before=`).
- **Saisie** : texte avec suggestions de mentions (« ia » en tête), photo depuis le sélecteur Android (`PickVisualMedia`), appareil photo (`TakePicture`, permission caméra), image collée (Compose `contentReceiver`, même règle que l'iPhone : une image accompagnée de texte se colle comme du texte), « écrit… ».
- **Détails** : membres, renommer, ajouter, retirer, quitter, photo de groupe, sourdine, réactions rapides du groupe, classement et couronne, résumé IA des non-lus.
- **Réglages** : profil (nom, photo), appareils connectés et révocation, style de bulles, masquer les styles des autres, réactions rapides, « Mes stats », dossiers, serveur, déconnexion.
- **Visionneuses** : photo et avatar en plein écran.
- **Retour** : le bouton retour d'Android ferme la feuille ou le menu ouvert, puis remonte d'un écran.
- **Thème** : clair et sombre suivant le système, mêmes couleurs que l'iPhone (`ios/Bije/Design/Theme.swift`).

## 6. Hors ligne

Le cache SQLite est la seule source des écrans, comme GRDB sur l'iPhone : l'app s'ouvre sur les données locales, puis se synchronise. Les envois (texte, photo) passent par la file d'envoi avec les règles de BijeKit (`client_id` réutilisé, photo téléversée une seule fois, erreurs définitives et temporaires, « Réessayer », « Supprimer »).

## 7. Liens d'invitation

Un lien `https://bije.pariente.org/invite/{code}` ouvert sur le téléphone ouvre Bije, qui affiche l'inscription avec le code rempli. Le site publie `/.well-known/assetlinks.json` (fichier `web/public/.well-known/`, empreinte SHA-256 de la clé de signature) et le filtre d'intention porte `autoVerify` : Android ouvre ces liens dans l'app sans demander (ajout du 2026-10-06). Sans l'app, le lien ouvre le site, qui sur un téléphone renvoie vers l'app.

## 8. Notifications

Pas de notifications en v1 ; ajoutées par #74 (FCM, voir le contrat d'API, section 7b, et `android/README.md`). Le push Android demande FCM : un projet Firebase, l'envoi FCM côté serveur et un nouveau champ de jeton d'appareil. Tout cela va dans l'issue de rattrapage (section 11). La ligne « Notifications push » reste ❌ pour Android jusque-là.

## 9. Tests, CI et distribution

**Tests**
- `:kit` sur la JVM (`./gradlew :kit:testDebugUnitTest`) : décodage de chaque exemple de `contract/fixtures/` (lus par chemin relatif, pas de copie), synchro, file d'envoi, cache (Robolectric), logique de présentation avec les cas de BijeKit.
- `:app` : tests Compose sur la JVM (Robolectric) pour les écrans, plus un parcours instrumenté sur l'émulateur contre un serveur local (`http://10.0.2.2:8080`) : inscription, envoi d'un texte et d'une photo, réception depuis un second utilisateur, réaction, réponse. Le trafic en clair n'est autorisé que vers `10.0.2.2` et `localhost`, en build de debug.
- Commandes dans la section Tests du README.

**CI** (`.github/workflows/android.yml`, Ubuntu)
- PR touchant `android/` ou `contract/` : build et tests JVM, lint.
- Push sur `main` touchant `android/` : APK de release signé, versionCode = numéro d'exécution du workflow, joint à une release GitHub `android-<versionCode>`. Lancement à la main possible (`workflow_dispatch`) pour une version de test depuis `develop`.
- Signature : clé générée une fois par Claude, gardée par Jérémy hors du repo ; Justin ajoute 4 secrets (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`). Sans ces secrets, le job de release s'arrête avec un message clair. Perdre la clé oblige chacun à désinstaller l'app (cache local perdu).

**Installation** : le repo est privé, donc Jean doit y avoir accès (Justin l'invite) pour télécharger l'APK depuis la page des releases. Il autorise l'installation d'apps inconnues pour son navigateur. Les mises à jour se font de la même façon, sans désinstaller.

**Mise à jour du 2026-10-20 (#74)** : pour ne plus avoir à donner accès au repo ni à envoyer le fichier, chaque version de `main` part aussi au groupe « Bienveillance » (alias `bienveillance`) de Firebase App Distribution (projet `bije-870eb`, celui du push). Les testeurs sont invités par e-mail et installent depuis l'app « App Tester », qui signale les nouvelles versions. La release GitHub reste. Secret `FIREBASE_SERVICE_ACCOUNT` : compte de service limité au rôle « Administrateur Firebase App Distribution » ; la CLI Firebase de Google tourne par `npx` (version fixée), pas par une action tierce. Pas d'alerte de nouvelle version dans l'app (SDK App Distribution) : App Tester suffit pour l'instant.

## 10. Effet sur le serveur et les autres clients

Aucun. Un appareil Android est un appareil comme un autre (`POST /auth/login`, jeton dans l'en-tête), sans jeton APNs : le serveur ne lui envoie rien en push. Il apparaît dans la liste « Appareils » et rend la personne « en ligne » quand l'app est au premier plan.

## 11. Rattrapage

Une seule issue, #74 « Android : rattrapage (push FCM et suite de la v1) », sans label `android` (il n'existe pas ; pas de nouveau label sans accord), avec en cases à cocher : le push FCM (serveur et app), et ce qui n'a pas pu être livré dans la v1. Au plus trois issues pour ce rattrapage, comme pour le web.

## 12. Règles et docs

- `docs/fonctionnalites.md` : colonne Android remplie à la sortie de la v1.
- `2026-10-03-client-parity-design.md`, `CLAUDE.md`, `README.md` : Android passe de « à faire » à « en cours » puis livré ; organisation du repo, tests, CI.
- `docs/superpowers/specs/2026-09-30-bijsender-design.md` : Android sort de « Dehors ».
- `android/README.md` : installer l'outillage, lancer l'émulateur, pointer l'app sur un serveur local, tests, publier une version.

## 13. Découpage

Trois plans, chacun livré par une PR vers `develop` :
1. **Socle** : projet Gradle, `:kit` complet (contrat, cache, synchro, WebSocket, file d'envoi, session, logique de présentation), CI et APK signé, écrans d'accueil et liste minimale.
2. **Conversation** : tout l'écran de conversation et la saisie (section 5), hors ligne.
3. **Le reste** : détails et groupes, réglages, dossiers, styles, réactions rapides, IA, stats, visionneuses, liens d'invitation, tableau des fonctionnalités, issue de rattrapage.

## 14. Hors périmètre de la v1

- Notifications push (FCM), pastille sur l'icône.
- Tablettes et écrans pliables (l'app s'y affiche en pile, sans deux colonnes).
- Play Store.
- Tâches en arrière-plan (envoi différé app fermée).

## 15. Critères de fin de la v1

- Tests `:kit` et `:app` verts, parcours instrumenté vert sur l'émulateur ; `cargo test`, `swift test` et les tests web inchangés.
- Jérémy a vérifié l'app à la main sur l'émulateur contre la production.
- Un APK signé est publié dans une release GitHub ; Jean l'installe.
- `docs/fonctionnalites.md` à jour, issue de rattrapage ouverte.

# Bije — client iOS

## Prérequis

- Xcode 27 (SDK iOS 27, simulateur « iPhone 18 Pro »).
- `brew install xcodegen`.
- Le projet Xcode est généré : `ios/Bije.xcodeproj`, `Bije/Info.plist` et `Bije/Bije.entitlements` ne sont pas versionnés.
- Signature : équipe `L4P667F5UD`, bundle `com.riento.bije` (tests UI : `com.riento.bije.uitests`), signature automatique.

## Générer et construire

    cd ios
    xcodegen generate          # après chaque modification de project.yml ou ajout de fichier
    xcodebuild -project Bije.xcodeproj -scheme Bije \
      -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build

## App Mac

La même cible `Bije` se construit pour macOS 14 et plus (`supportedDestinations: [iOS, macOS]`). Les écarts
de plateforme sont dans `Bije/Platform/` ; le reste du code est partagé avec l'iPhone.

Avec un compte de l'équipe dans Xcode (rôle Développeur avec « Accès aux certificats, identifiants et
profils » suffit), la signature est automatique, push compris ; le Mac doit être enregistré comme appareil
de l'équipe. Sans compte de l'équipe, l'app Mac se signe en local, sans push
(`Bije-macOS-local.entitlements`, chemin absolu : le réglage s'applique aussi aux paquets) :

    cd ios && xcodegen generate
    xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=macOS' \
      CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
      CODE_SIGN_ENTITLEMENTS="$PWD/Bije/Bije-macOS-local.entitlements" -derivedDataPath /tmp/bije-macdd build
    open /tmp/bije-macdd/Build/Products/Debug/Bije.app

- Signée en local, chaque compilation a une autre signature et le trousseau refuse l'élément de la
  précédente : en Debug sur Mac, la session est gardée dans un fichier du conteneur de l'app
  (`DevFileTokenStore`). Les builds Release (signés par l'équipe) utilisent le trousseau.
- Push sur Mac comme sur l'iPhone (même clé APNs, même `APNS_BUNDLE_ID`) : seulement dans les builds
  signés par l'équipe ; TestFlight et l'App Store sont en `production`.
- Fenêtre visible : tout arrive en direct ; rien n'est marqué lu tant que Bije n'est pas au premier plan.
- Icône Mac : dérivée de celle de l'iPhone (carré arrondi, marge et ombre du format macOS), générée par
  `swift ios/scripts/make-mac-appicon.swift ios/Bije/Assets.xcassets/AppIcon.appiconset/AppIcon.png ios/Bije/Assets.xcassets/AppIcon.appiconset`
  (à relancer si l'icône iPhone change).

## URL du serveur

Aucune adresse de serveur n'est intégrée à l'app (#5, spec `docs/superpowers/specs/2026-12-26-app-store-prep-design.md`),
ni en Debug ni en Release. Sur l'écran d'accueil :

- le champ « Adresse du serveur », toujours visible, est la seule source du serveur : coller un lien d'invitation
  `https://<serveur>/invite/<code>` le remplit avec le serveur du lien, qu'on voit et qu'on peut corriger ; champ vide
  à l'inscription : serveur du lien ; un code seul ou une connexion sans adresse : erreur avant toute requête ;
- adresse canonique (`AppConfig.normalizedServerURL`) : `scheme://hôte[:port]` (`https://` par défaut, `http://` à
  écrire en entier pour un serveur local) ; refusée avec un identifiant (`user@`), un chemin autre que `/`, une
  requête ou un fragment, donc un lien piégé ne remplit pas le champ.

L'adresse est gardée après une déconnexion (méta `serverURL`, que `Store.wipeAll` épargne) : l'accueil propose la
dernière utilisée, et une installation existante garde la sienne. Avant la connexion, les liens « Confidentialité »,
« Assistance » et « Conditions » vont au site vitrine (`AppConfig.showcaseURL`) ; ensuite, aux pages du serveur.

### Tester sur un iPhone contre le serveur du Mac

L'app autorise le HTTP vers les adresses du réseau local (`NSAllowsLocalNetworking`) ; iOS demande la
permission « réseau local » au premier lancement, accepte-la.

1. Dans `server/.env` : `BIND_ADDR=0.0.0.0:8080` et `PUBLIC_URL=http://<IP du Mac>:8080`
   (`ipconfig getifaddr en0`), puis `cargo run`.
2. Branche l'iPhone, choisis-le comme destination dans Xcode, ▶.
3. À l'accueil, saisis `http://<IP du Mac>:8080` dans « Adresse du serveur » (ou colle un lien d'invitation
   qui la contient).
4. Pour les push : renseigne les variables `APNS_*` du serveur avec `APNS_SANDBOX=true` (build Xcode).

## Tests unitaires (BijeKit)

    cd ios/BijeKit && swift test

Les exemples JSON de l'API lus par ces tests sont dans `contract/fixtures/` à la racine du repo, partagés avec le serveur.

Tout ce qui est testable vit dans le paquet `BijeKit` et tourne sur le Mac, sans simulateur.

## Invitations

Il n'y a pas d'inscription ouverte. Toute personne inscrite invite depuis l'app : Réglages › « Inviter quelqu'un »
(une personne ou plusieurs, lien valable 7 jours, feuille de partage du système, invitations en cours avec « Copier »
et « Retirer » ; spec `docs/superpowers/specs/2026-12-27-one-click-server-design.md`). Un serveur plus ancien répond
404 sur `/invites` : l'entrée n'est pas proposée. L'exploitant peut aussi créer une invitation avec le CLI du serveur.

    cd server && cargo run -- invite <utilisations> <jours>    # ex. invite 1 1
    # affiche http://localhost:8080/invite/<code>

Le lien se colle dans l'écran d'accueil et donne aussi le serveur ; le code seul demande l'adresse du serveur.

## Liens d'un Bijou (liens universels)

Le lien `https://bije.pariente.org/b/<id>` (événements de l'Agenda Bije et du bouton 📅) ouvre la fiche dans l'app,
sur iPhone et sur Mac, comme une notification. Il faut deux choses :

- l'entitlement `com.apple.developer.associated-domains` = `applinks:bije.pariente.org` : `project.yml` pour
  l'iPhone, `Bije/Bije-macOS.entitlements` pour le Mac (pas `Bije-macOS-local.entitlements` : il faut un profil) ;
- le fichier `/.well-known/apple-app-site-association`, servi par le serveur (`server/src/app_links.rs`) : seuls les
  chemins en forme d'identifiant ouvrent l'app.

L'app ne prend que les liens du serveur de sa session (`AppLink` de BijeKit, cas `contract/cases/app_links.json`) :
un build Debug branché sur `localhost` laisse les liens de production au navigateur. Dans l'app, un tel lien touché
dans un message ouvre aussi la fiche (`LinkRouting`).

Une fois, avant le premier build qui porte l'entitlement : activer « Associated Domains » sur l'identifiant
`com.riento.bije` (developer.apple.com › Certificates, Identifiers & Profiles › Identifiers), ou construire une fois
dans Xcode avec un compte de l'équipe (signature automatique). Sinon la signature échoue, Xcode Cloud compris
(« Provisioning profile doesn't include the com.apple.developer.associated-domains entitlement »).

Mise en production : le serveur d'abord, puis l'app. iOS et macOS lisent le fichier (par le CDN d'Apple) quand l'app
est installée ou mise à jour ; une app installée avant que le fichier soit en ligne n'ouvre les liens qu'après sa
mise à jour suivante.

Vérifier :

- `curl -s https://bije.pariente.org/.well-known/apple-app-site-association`, puis la copie d'Apple (en retard de
  quelques heures au plus) : `curl -s https://app-site-association.cdn-apple.com/a/v1/bije.pariente.org` ;
- Calendrier › un événement 💎 › toucher le lien : Bije s'ouvre sur la fiche (iPhone et Mac) ;
- si Safari s'ouvre quand même : appui long sur le lien › « Ouvrir dans Bije ». iOS retient Safari pour le domaine
  quand on touche « bije.pariente.org » en haut à droite de l'app ouverte par un lien ; l'appui long le défait.

## Test de fumée (manuel, local uniquement)

Inscription → création d'un groupe avec ia → envoi → message affiché et confirmé par le serveur.
Il utilise une base dédiée `bijsender_smoke`, jamais la base de dev `bijsender`.

    # une fois : la base de test (et server/.env : cp server/.env.example server/.env)
    createdb bijsender_smoke

    # terminal 1 : le serveur sur la base de test, sans IA
    cd server && DATABASE_URL=postgres://localhost/bijsender_smoke AI_PROVIDER=none cargo run

    # terminal 2 : une invitation, sur la même base
    cd server && DATABASE_URL=postgres://localhost/bijsender_smoke AI_PROVIDER=none cargo run -- invite 1 1

    # terminal 3 : le test, avec le lien (ou le code seul)
    TEST_RUNNER_BIJE_UITEST_INVITE=http://localhost:8080/invite/<code> \
      xcodebuild test -project ios/Bije.xcodeproj -scheme Bije \
      -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests

Le préfixe `TEST_RUNNER_` transmet la variable au processus de test. Sans elle, le test est ignoré.
Les tests qui passent par l'accueil saisissent l'adresse du serveur : `http://localhost:8080`, ou
`TEST_RUNNER_BIJE_UITEST_SERVER=<adresse>` (un lien d'invitation complet donne la sienne).
Chaque exécution consomme une invitation et crée un utilisateur `Smoke<n>` et un groupe « Smoke <n> »
dans `bijsender_smoke` (`dropdb bijsender_smoke` pour repartir de zéro).

`SavePhotoTests` (#93) enregistre une photo depuis le menu puis depuis la visionneuse (une fois enregistrée sur
l'appareil, le menu ne la propose plus), sur le même serveur :
il faut un utilisateur dont la conversation la plus récente contient une photo, et l'accès Photos accordé
d'avance (`xcrun simctl privacy booted grant photos-add com.riento.bije`), puis
`TEST_RUNNER_BIJE_UITEST_USER=<nom> TEST_RUNNER_BIJE_UITEST_PASSWORD=<mot de passe>` et
`-only-testing:BijeUITests/SavePhotoTests`. Sans ces variables, le test est ignoré.

`PhotoZoomTests` (#151) vérifie le zoom de la visionneuse sur le même modèle : un utilisateur dont la conversation
« Capteur » (ou `TEST_RUNNER_BIJE_UITEST_PEER`) contient une photo large, puis `-only-testing:BijeUITests/PhotoZoomTests`.

`GifSendTests` (#13) envoie un GIF depuis le sélecteur, contre le faux Klipy du web (`web/e2e/fake-klipy.mjs`) :

    # terminal 1 : le faux Klipy
    node web/e2e/fake-klipy.mjs 8397

    # terminal 2 : le serveur sur la base de test, branché sur le faux Klipy
    cd server && DATABASE_URL=postgres://localhost/bijsender_smoke AI_PROVIDER=none KLIPY_API_KEY=test \
      KLIPY_API_URL=http://127.0.0.1:8397/api/v1 KLIPY_FILE_HOST=127.0.0.1 KLIPY_ALLOW_PRIVATE=true cargo run

puis une invitation (terminal 3 du test de fumée) et

    # terminal 3 : le test, avec le lien de l'invitation
    TEST_RUNNER_BIJE_UITEST_INVITE=http://localhost:8080/invite/<code> \
      xcodebuild test -project ios/Bije.xcodeproj -scheme Bije \
      -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BijeUITests/GifSendTests

Sans la variable, le test est ignoré.

`AppStoreScreenshotTests` produit les captures App Store de l'iPhone, sur les données de test (sans serveur) ; le
workflow `ios-screenshots` (à la main) les lance avec celles du Mac : `docs/app-store/README.md`, section 6.

## Tests UI Mac

Le schéma `BijeMac` (cible `BijeMacUITests`) teste ce qui est propre au Mac, sur les données de test
(sans serveur) : panneau des infos (nom, croix, Échap, après une feuille), curseur dans le champ à
l'ouverture, Maj+Retour et Tab, menu « Conversations » (⌘1 à ⌘9 par le menu), ⌃⇥ / ⌃⇧⇥, ⌘F, Échap
dans la recherche. Ils ne tournent jamais d'eux-mêmes (ni build, ni Xcode Cloud) : à lancer à la main
quand on touche à ces comportements.

    cd ios && xcodegen generate
    xcodebuild -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS' -allowProvisioningUpdates test

- Ils prennent la souris et le clavier du Mac pendant environ 1 min 30 : ne pas s'en servir pendant.
- Signature de l'équipe nécessaire (compte dans Xcode).
- XCUITest tape ⌘ + chiffre comme sur un clavier américain : sur un clavier français ce n'est pas le
  chiffre, d'où le test par le menu. Les touches se vérifient à la main.

## Plusieurs serveurs (comptes)

Spec `docs/superpowers/specs/2026-12-27-multi-server-design.md` (#4). Un compte = un serveur + mon utilisateur ; 8 au
plus, tous connectés en même temps.

- **BijeKit** : `Account`, `AccountList` (ordre, limite, doublon), `AccountsStore` (`Accounts.json` dans le groupe
  d'apps, lu par les extensions), `AccountManager` (un `SessionController` par compte, avec sa base, son jeton et sa
  `LiveSession` ; filtre de la liste ; pastille de l'icône = somme des non-lus), `ServerBadges` (image, logo, lettre ;
  couleur dérivée FNV-1a de l'adresse, cas `contract/cases/server_color.json` ; anti-doublon), `UnifiedList` (liste
  unifiée, filtres, compteurs).
- **Bases** : le compte n° 1 garde `Application Support/bije.sqlite` et son jeton `session-token` ; les autres
  `Application Support/Accounts/<id>/bije.sqlite` et `session-token-<id>`. **Migration** : à la première ouverture de
  cette version, le compte unique devient le compte n° 1 (`AccountMigration`), sans rien re-télécharger.
- **App** : `AppServices.accounts` ; un écran d'un compte reçoit sa session par `.accountScoped(id)` (conversation,
  Bijou, réglages du compte) ; liste unifiée avec filtres et pastilles (`ConversationListView`), « Sur quel serveur ? »
  (`AccountChoiceSheet`), agenda unique des Bijoux, Réglages › Comptes, « Sur cet appareil », « Mon serveur »
  (administrateur), « Ajouter un serveur », « Rejoindre » pour un lien d'invitation d'un serveur inconnu
  (`JoinServerView`).
- **Extension de partage** : un fichier `ShareTargets-<id>.json` par compte (`ShareTargets.json` pour le n° 1), liste
  unifiée avec la pastille, le compte suit la conversation choisie.

Vérification à la main : ajouter un second serveur par Réglages › Comptes › « Ajouter un serveur » (ou un lien
d'invitation touché dans un message) ; filtrer ; ouvrir une conversation de chaque compte (nom court sous le titre) ;
recevoir une notification du second compte (« Asso · Léa ») et la toucher ; se déconnecter d'un des deux.

## Extension de notification (`BijeNotifications`)

Spec `docs/superpowers/specs/2026-12-27-push-relay-design.md` (#13). Cible `BijeNotifications` de `project.yml`
(iPhone et Mac), embarquée dans l'app, même groupe d'apps et même groupe de trousseau que l'app.

- L'app crée une paire X25519 par compte (`PushKeyPair`, CryptoKit), garde la clé secrète dans le trousseau
  (`KeychainPushKeyStore`, par `key_id`) et envoie à chaque serveur `push_key`, `key_id`, `computes_badge: true` et
  `apns_sandbox` (true en Debug).
- L'extension ouvre la boîte scellée `p` (`SealedBox`, `crypto_box_seal_open` de libsodium : X25519 de CryptoKit,
  HSalsa20, XSalsa20-Poly1305 et BLAKE2b écrits dans BijeKit, vérifiés par les vecteurs
  `contract/cases/push_seal.json`), remplace le titre et le texte (préfixe « Nom court · » avec deux comptes ou plus),
  met la pastille à la somme des comptes (`BadgeLedger`, `Badge.json` du groupe d'apps, tenu par l'app à chaque
  synchronisation) ; échec : « Nouveau message sur Bije ».
- Toucher une notification ouvre la conversation dans le compte de son `server`.

Une fois, avec le compte de l'équipe : l'identifiant `com.riento.bije.notifications` doit avoir le groupe d'apps
`group.com.riento.bije` (Signing & Capabilities de la cible, comme `BijeShare`) et un profil Mac
(`-allowProvisioningUpdates`).

## Extension de partage (`BijeShare`)

Bije dans la feuille de partage d'iOS (spec `docs/superpowers/specs/2026-10-16-share-to-bije-design.md`) : cible
`BijeShare` de `project.yml`, embarquée dans l'app iPhone et dans l'app Mac (#193). Elle envoie elle-même par l'API
(`ShareSender` de BijeKit), avec le jeton de l'app (groupe de trousseau `$(AppIdentifierPrefix)com.riento.bije`) et
la liste des conversations que l'app écrit dans le groupe d'apps `group.com.riento.bije` (`ShareTargets.json`, à
l'ouverture de session et à chaque passage en arrière-plan).

Une fois, sur un Mac avec le compte de l'équipe : ouvrir le projet généré, cibles `Bije` et `BijeShare` →
Signing & Capabilities → App Groups : cocher `group.com.riento.bije` (Xcode enregistre le groupe et l'identifiant
`com.riento.bije.share`), puis lancer sur un iPhone. Xcode Cloud signe ensuite l'extension avec l'app.

Vérification à la main (iPhone ou simulateur, schéma `Bije`, puis lancer l'app une fois et la mettre en
arrière-plan pour qu'elle écrive la liste) :

- Safari → Partager → Bije : le lien est dans le champ, choisir une conversation, « Envoyer » ; le message arrive
  avec sa carte d'aperçu ;
- Photos → deux photos et une vidéo courte → Bije : trois messages, la légende sur le premier ;
- Fichiers → un PDF → Bije : un message fichier ; une vidéo de plus de 25 Mo est refusée avec son nom ;
- après une déconnexion dans l'app : « Connecte-toi dans Bije pour partager. »

Conversations proposées dans la feuille d'iOS (`ShareSuggestions`), sur un vrai iPhone (le simulateur ne les montre
pas de façon fiable) :

- envoyer quelques messages dans un groupe et dans un message direct, puis Photos → Partager : les deux finissent par
  apparaître dans la rangée du haut, avec leur photo et la pastille de Bije ; un toucher ouvre « Envoyer à… » avec la
  conversation déjà choisie ;
- rien n'apparaît : vérifier que les suggestions lors du partage ne sont pas coupées dans les réglages Siri d'iOS ;
- après un groupe quitté : plus proposé ; après la déconnexion d'un serveur : ses conversations disparaissent, celles des
  autres serveurs restent.

Pour déboguer : Product > Scheme > New Scheme… → cible `BijeShare`, « Run », puis choisir Safari ou Photos comme app
hôte.

### Sur Mac (#193)

La même extension, construite pour macOS et embarquée dans `Bije.app/Contents/PlugIns`. Ce qui change :

- groupe d'apps `L4P667F5UD.com.riento.bije` (préfixé par l'équipe, rien à enregistrer sur le portail), déclaré
  dans `Bije/Bije-macOS.entitlements` et `BijeShare/BijeShare-macOS.entitlements` ;
- la liste des conversations est aussi écrite quand Bije n'est plus l'app au premier plan ;
- jeton : trousseau « protection des données » en Release (repris de l'ancien trousseau à la première lecture), fichier
  `DevFileTokenStore` dans le conteneur du groupe en Debug (une session Debug d'avant #193 est à rouvrir une fois).

Signature : l'identifiant `com.riento.bije.share` doit avoir un profil Mac. Une fois, avec un compte de l'équipe dans
Xcode (Réglages > Comptes), construire avec `-allowProvisioningUpdates` (commande de « App Mac ») : Xcode crée le
profil. Un build signé en local embarque l'extension, mais sans groupe d'apps elle affiche « Connecte-toi dans Bije
pour partager. »

Vérifier qu'elle est connue de macOS, après avoir lancé l'app une fois :

    pluginkit -m -v -p com.apple.share-services | grep -i bije

Si Bije n'apparaît pas dans le menu « Partager » : Réglages Système > Général > Éléments de connexion et
extensions > Partage, cocher Bije.

Vérification à la main (app signée par l'équipe, connectée, puis passer à une autre app pour qu'elle écrive la
liste) :

- Safari → Partager → Bije : le lien est dans le champ, choisir une conversation, « Envoyer » (ou Retour) ; le
  message arrive avec sa carte d'aperçu ;
- Finder → un PDF, puis une image → clic droit → Partager → Bije : un message fichier, puis une photo ;
- Photos → deux photos → Partager → Bije : deux messages, la légende sur le premier ;
- Échap ferme la feuille sans rien envoyer ; après une déconnexion dans l'app : « Connecte-toi dans Bije pour
  partager. »

## Push

- Par le relais (#13), l'app dit elle-même si son jeton est du bac à sable (`apns_sandbox`, Debug). Sans relais, le
  serveur doit tourner avec `APNS_SANDBOX=true` pour une app lancée depuis Xcode, `false` pour TestFlight.
- Le simulateur ne reçoit pas de vrais push APNs : tester sur un iPhone (voir « Manual checks » du plan).

## TestFlight

### Automatique : Xcode Cloud

Chaque push sur `main` qui touche `ios/` construit l'app et l'envoie sur TestFlight, quel que soit
l'auteur du push (quota : 25 h de build par mois avec le compte développeur, ~15 min par build).

- `ci_scripts/ci_post_clone.sh` : installe XcodeGen, génère le projet, met en place les versions de
  paquets figées dans `ci_scripts/Package.resolved` (à rafraîchir après une mise à jour de GRDB ou
  Nuke : `cp ios/BijeKit/Package.resolved ios/ci_scripts/`).
- `ci_scripts/ci_post_xcodebuild.sh` : après chaque archive, iPhone (`.ipa`) ou Mac (`.pkg`), mêmes
  vérifications que `testflight.sh` (sur Mac en plus : bac à sable) ; un échec arrête le build avant
  l'envoi.
- Numéro de build : attribué par Xcode Cloud (compteur 1, 2, 3…) ; la version vient de
  `MARKETING_VERSION`. Ne plus envoyer de build de la même version avec `testflight.sh` : ses numéros
  `aammjjHHMM` sont plus grands et App Store Connect refuserait ensuite ceux de Xcode Cloud. Après un
  envoi manuel de secours, monter `MARKETING_VERSION`.

Mise en place (une fois, dans Xcode, projet généré ouvert) : Product > Xcode Cloud > Create Workflow.

1. Produit `Bije`, autoriser l'accès au repo GitHub `JustinPar/bije` (installe l'app Xcode Cloud
   sur le repo).
2. Workflow « TestFlight » :
   - Environment : Xcode « Latest Release », cocher « Clean ».
   - Start Conditions : Branch Changes, branche `main`, Files and Folders : « Any file in » `ios/`.
     Retirer toute autre condition ; cocher « Auto-cancel Builds ».
   - Actions : Archive — iOS et Archive — macOS, scheme `Bije`, Distribution Preparation : « App
     Store Connect » (nécessaire pour le groupe externe ; « TestFlight (Internal Testing Only) »
     suffit pour les testeurs internes). Mac : Build For « Any Mac ».
   - Post-Actions : TestFlight Internal Testing → groupe « Moi » et TestFlight External Testing →
     « Famille », une paire par plateforme (artefact Archive — iOS, Archive — macOS). Le premier
     build Mac d'un groupe externe passe par la vérification bêta d'Apple.
3. Lancer un premier build à la main (Start Build) pour valider, puis laisser les push faire.

### Manuel (secours)

Prérequis : Xcode connecté (Réglages > Comptes) avec un identifiant Apple de l'équipe `L4P667F5UD`
(rôle Admin ou App Manager), fiche App Store Connect pour `com.riento.bije`.

    ios/scripts/testflight.sh              # archive, vérifie, envoie
    NO_UPLOAD=1 ios/scripts/testflight.sh  # archive et vérifie seulement

Le script refuse de tourner si `ios/` a des modifications non commitées.
Le numéro de build vient de `CURRENT_PROJECT_VERSION` (par défaut l'heure UTC `aammjjHHMM`), la
version de `MARKETING_VERSION` dans `project.yml`. Le script vérifie l'app exportée :
`aps-environment=production` (l'export TestFlight réécrit le `development` des builds Xcode ; le
serveur tourne avec `APNS_SANDBOX=false`), l'absence de `BijeServerURL` (plus de serveur intégré, #5),
`ITSAppUsesNonExemptEncryption=false`.

**Bascule APNs.** Le serveur de production tourne pour l'instant avec `APNS_SANDBOX=true`. Quand le
premier build TestFlight est installé, passe-le à `false` (sinon les push ne partent pas) :

    ssh <compte>@<hôte> 'sed -i "s/^APNS_SANDBOX=.*/APNS_SANDBOX=false/" ~/bije/shared/.env && ~/bije/current/release.sh restart'

`release.sh` lit sa racine dans `BIJE_ROOT` (`~/bije` par défaut) : si `REMOTE_ROOT` est ailleurs,
mettre `BIJE_ROOT=<REMOTE_ROOT>` devant `~/bije/current/release.sh` et adapter le chemin du `.env`.
Un build lancé depuis Xcode exige à l'inverse `APNS_SANDBOX=true`.

Testeurs : groupe interne « Moi », groupe externe « Famille » (revue Beta App Review au premier build
de chaque version ; compte de revue « Apple Review » créé par invitation). Chaque proche installe
TestFlight, puis Bije, puis colle un lien de `deploy/invite.sh 1 7`.
Le lien universel `bije.pariente.org/invite/…` qui ouvrirait l'app directement est hors v1.

# Bije pour Android

App native (Kotlin, Jetpack Compose). Spec : `docs/superpowers/specs/2026-10-06-android-client-design.md` (#33).

- `kit/` : l'équivalent de `BijeKit` (modèles, client HTTP, cache SQLite, synchro, WebSocket, file d'envoi, session,
  logique de présentation). Sans interface, testé sur la JVM.
- `app/` : les écrans Compose.

## Outillage (Mac)

```sh
brew install --cask android-studio android-commandlinetools
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
export ANDROID_HOME="$HOME/Library/Android/sdk"
sdkmanager --sdk_root="$ANDROID_HOME" "platform-tools" "emulator" "platforms;android-37.0" "build-tools;37.0.0" \
  "system-images;android-36;google_apis;arm64-v8a"
echo "sdk.dir=$ANDROID_HOME" > local.properties
```

Émulateur : `avdmanager create avd -n Bije_API_36 -k "system-images;android-36;google_apis;arm64-v8a" -d pixel_8`
puis `$ANDROID_HOME/emulator/emulator -avd Bije_API_36`. Android Studio ouvre aussi le dossier `android/`.

## Lancer l'app

```sh
./gradlew :app:installDebug          # sur l'émulateur ou le téléphone branché
```

L'app n'a pas de serveur intégré (#5) : un lien d'invitation `https://<serveur>/invite/<code>` donne le serveur et
le code ; un code seul ou une connexion demandent le champ « Adresse du serveur », prérempli avec la dernière adresse
utilisée (gardée à la déconnexion). Avant la connexion, les liens Confidentialité, Assistance et Conditions vont au
site vitrine (`AppConfig.SHOWCASE_URL`), ensuite aux pages du serveur.

Serveur local : champ « Adresse du serveur », `http://10.0.2.2:8080` (l'adresse de l'ordinateur vue depuis
l'émulateur). Le trafic en clair n'est permis que vers `10.0.2.2` et `localhost`, en debug seulement.

## Plusieurs serveurs

Spec : `docs/superpowers/specs/2026-12-27-multi-server-design.md` (#4). Un compte = un serveur + un utilisateur, 8 au
plus, tous connectés en même temps.

- `kit/.../accounts/` : `Account` et `AccountRegistry` (liste persistée dans les préférences `bije.accounts`, filtre,
  dernière adresse), `AccountManager` (un `SessionController` et une `LiveSession` par compte), `ServerBadges`
  (pastille : image locale, logo, lettre ; couleur dérivée par FNV-1a, cas `contract/cases/server_color.json` ;
  anti-doublon), `UnifiedList` (fusion, filtres, compteurs), `Accounts` (compte d'une notification ou d'un lien par
  `server`, ordre de « Sur quel serveur ? »).
- Fichiers d'un compte : base `bije-<id>.sqlite`, jeton `token.<id>` (préférences `bije.session`, chiffré par le
  Keystore), clé de notification `key.<id>` (préférences `bije.push`). **Migration** : le compte unique d'avant devient
  le compte `1`, qui garde `bije.sqlite` et `token.v2` (rien n'est re-téléchargé).
- Écrans d'un compte : routes `a/<compte>/…` (`MainScreen`). La liste, les Bijoux et le partage combinent tous les
  comptes ; avec un seul compte, rien ne change à l'écran (sauf « Ajouter un serveur » dans Réglages).

## Notifications

Firebase Cloud Messaging (#74), projet Firebase `bije-870eb` : `app/google-services.json` est dans le repo (privé).
Le serveur n'envoie que des messages de données ; l'app construit les notifications (canal « Messages ») et retire
celles des messages lus, ici ou ailleurs. Un émulateur sans Google Play n'a pas de jeton : l'app marche, sans
notifications.

Relais (#13, spec `docs/superpowers/specs/2026-12-27-push-relay-design.md`) : chaque compte a sa paire X25519
(`PushKeyStore`, clé secrète chiffrée par le Keystore), envoyée à son serveur avec le jeton FCM (`push_key`, `key_id`,
`computes_badge: true`). Le message FCM porte `key_id`, `p` (boîte scellée libsodium) et `kind` ; `IncomingPush`
l'ouvre (`PushSeal` : X25519, XSalsa20-Poly1305, BLAKE2b de Bouncy Castle, en JVM pur, testé sur
`contract/cases/push_seal.json`). Avec deux comptes ou plus, le titre commence par le nom court du serveur
(« Asso · Léa ») ; une boîte qui ne s'ouvre pas donne « Nouveau message sur Bije ». Un serveur sans relais envoie
encore des notifications en clair, qui portent `server`.

## Partager vers Bije

`share/ShareActivity` reçoit `ACTION_SEND` et `ACTION_SEND_MULTIPLE` (tout type) : Bije apparaît dans « Partager »
des autres apps, pour un lien, un texte, des photos, des vidéos ou des fichiers (spec
`docs/superpowers/specs/2026-10-16-share-to-bije-design.md`). Les messages passent par la file d'envoi. Seuls les
`content://` d'une autre app sont lus (`ShareIntake.isForeign`). Essai sans autre app :

```sh
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "https://exemple.fr" \
  -n com.riento.bije/.share.ShareActivity
```

Les conversations récentes sont aussi proposées directement dans la feuille d'Android 10 et plus (`ShareShortcuts`,
`res/xml/shortcuts.xml`), publiées quand Bije quitte l'écran. Voir ce qui est publié, puis ouvrir la feuille comme si
une conversation y était touchée :

```sh
adb shell dumpsys shortcut com.riento.bije | grep "ShortcutInfo {id="
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "https://exemple.fr" \
  --es android.intent.extra.shortcut.ID <id de la conversation> -n com.riento.bije/.share.ShareActivity
```

## Tests

```sh
./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest   # JVM (Robolectric), sans émulateur
./gradlew :app:lintDebug
```

Les tests de `kit` lisent les exemples du contrat dans `../contract/fixtures` (pas de copie).

## Publier une version

La CI (`.github/workflows/android.yml`) teste chaque PR qui touche `android/` ou `contract/`. Un push sur `main` qui
touche `android/` publie un APK signé dans une release GitHub `android-<n>` (n = numéro d'exécution, qui sert aussi de
`versionCode`). On peut aussi la lancer à la main depuis l'onglet Actions (« Run workflow ») sur `develop` : la release
est alors marquée pré-version.

Une version de `main` part aussi aux testeurs par Firebase App Distribution (#74), projet Firebase `bije-870eb`,
groupe « Bienveillance » (alias `bienveillance`) : chacun reçoit un e-mail et l'app « App Tester » le prévient des versions suivantes. Une version
lancée à la main depuis `develop` reste sur GitHub. Secret du repo, ajouté par le propriétaire :
`FIREBASE_SERVICE_ACCOUNT`, la clé JSON d'un compte de service Google Cloud (`github-app-distribution`) qui n'a que le
rôle « Administrateur Firebase App Distribution ». Sans lui, le job publie la release GitHub et prévient qu'il n'a rien
envoyé. L'identifiant de l'app Firebase est écrit dans le workflow (il n'est pas secret).

Signature : la clé n'est jamais dans le repo. Quatre secrets du repo (Settings → Secrets and variables → Actions),
ajoutés par le propriétaire du repo :

| Secret | Contenu |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | le fichier `.jks` encodé en base64 |
| `ANDROID_KEYSTORE_PASSWORD` | mot de passe du fichier |
| `ANDROID_KEY_ALIAS` | `bije` |
| `ANDROID_KEY_PASSWORD` | mot de passe de la clé |

Sans eux, le job de publication échoue avec « Secrets de signature manquants ». Perdre la clé oblige chaque testeur
à désinstaller l'app (et son cache) avant d'installer une version signée par une nouvelle clé.

R8 (#289) : la version release est réduite et obscurcie (`isMinifyEnabled`, `isShrinkResources`). Règles :
`app/proguard-rules.pro` et `kit/consumer-rules.pro`. Une trace de plantage d'une release se relit avec
`app/build/outputs/mapping/release/mapping.txt` de la même build (la CI le joint à chaque release GitHub : `bije-android-<version>-mapping.txt`). Pour essayer une
release sur l'émulateur contre le serveur local, le HTTP en clair n'est permis qu'en debug : copier le temps de la
build `app/src/debug/AndroidManifest.xml` et `app/src/debug/res` dans `app/src/release/` (sans le commiter), puis
signer l'APK avec la clé de debug (`apksigner sign --ks ~/.android/debug.keystore`).

Les releases `android-*` n'ont pas d'effet sur le déploiement du serveur : `autodeploy.sh` ne regarde que les tags
`server-*`.

## Installer l'APK sur un téléphone

Testeurs (sans accès au repo) :

1. Le propriétaire ajoute l'adresse e-mail (un compte Google) au groupe « Bienveillance » (alias `bienveillance`) : console Firebase, App
   Distribution, « Testeurs et groupes ».
2. Le testeur ouvre l'e-mail d'invitation sur son téléphone, accepte, et installe l'app « App Tester » qu'on lui propose.
3. Il installe Bije depuis App Tester, en autorisant l'installation d'apps inconnues quand Android le demande.
4. Mise à jour : App Tester signale chaque nouvelle version, qui s'installe par-dessus (session et cache gardés).

Avec accès au repo : télécharger `bije-android-<n>.apk` de la dernière release `android-*`, puis installer de la même
façon.

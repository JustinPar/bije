# Partager vers Bije depuis une autre app

Date : 2026-10-16. Statut : décidé sur demande directe (« Bije should be displayed in the potential applications to
share a link or an image or a video. On iOS & android. »), livré sans plan séparé, iPhone et Android dans une même PR.

## Objectif

Bije apparaît dans la feuille de partage du système (iPhone : feuille de partage ; Android : « Partager ») pour un
lien, un texte, une ou plusieurs photos, vidéos ou fichiers. On choisit une conversation, on ajoute un mot si on veut,
« Envoyer » : c'est parti, sans quitter l'app d'où l'on partage.

Décisions :

1. **Aucun changement serveur ni d'API** : les routes existantes (`POST /media`, `POST /conversations/{id}/messages`).
2. Ce qui est partagé devient des messages qui existent déjà :
   - lien et texte → un message `text` (le serveur en fait l'aperçu, comme pour un lien tapé) ;
   - photo → un message `image`, préparée comme une photo de la photothèque (JPEG, 2048 px au plus) ; un GIF ou un
     WebP animé part tel quel (#13) ;
   - vidéo et tout autre fichier → un message `file`, tel quel, 25 Mo au plus (règles de
     `2026-10-14-file-attachments-design.md`).
   Une image que le chemin des photos refuse (illisible, GIF animé de plus de 15 Mo) part en fichier, telle quelle.
3. **Une seule conversation** par partage. Plusieurs destinataires d'un coup : hors périmètre v1.
4. **Jusqu'à 10** photos, vidéos ou fichiers d'un coup : un message chacun, dans l'ordre reçu ; le texte devient la
   légende du premier.
5. Le champ de texte est **prérempli** avec le texte et le lien partagés, et reste modifiable : on voit ce qui part.
6. iPhone : une **extension de partage** (cible `BijeShare`) qui envoie elle-même, sans ouvrir l'app. Android : une
   activité de l'app (`ShareActivity`) qui met les messages dans la file d'envoi existante (relance hors ligne
   comprise).
7. Mac : livré ensuite par #193 (section « Mac »). Web : sans objet (le site n'est pas une app installée dans le système ; sur un
   ordinateur, on glisse ou on colle déjà un fichier dans la conversation).

Hors périmètre v1 : compression des vidéos (une vidéo de plus de 25 Mo est refusée : à 1080p, c'est 15 à 30 secondes)
et lecture dans la bulle, plusieurs conversations à la fois, envoi en arrière-plan quand l'iPhone n'a pas de réseau
au moment du partage. Les conversations proposées directement dans la feuille du système, d'abord hors périmètre, sont
livrées depuis le 27 décembre 2026 (section « Conversations dans la feuille du système »).

## Ce que voient les utilisateurs

### La feuille « Envoyer à… »

La même sur les deux plateformes :

- en haut : « Annuler » (iPhone) ou ✕ (Android), le titre « Envoyer à… », le bouton « Envoyer » (iPhone : en bas,
  « Envoyer à Léa » sur toute la largeur, dès qu'une conversation est choisie, au-dessus du clavier ; iOS masque la
  barre du haut pendant une recherche, #273) ;
- l'aperçu de ce qui est partagé : vignette de chaque photo ; pour une vidéo ou un fichier, une carte (icône, nom,
  « MOV · 12 Mo ») ;
- le champ « Ajouter un message » (« Légende » quand il y a une photo, une vidéo ou un fichier), prérempli ;
- le champ « Rechercher » : le nom de la conversation, sans tenir compte des majuscules ni des accents
  (`ConversationSearch.matches`) ;
- la liste des conversations, les plus récentes d'abord : avatar, `#` ou cadenas devant un groupe (#15), nom. Un
  toucher en choisit une (coche) ; un second toucher la retire.

« Envoyer » est actif quand une conversation est choisie, qu'il y a quelque chose à envoyer et qu'aucun refus ne
s'affiche. Pendant l'envoi, un indicateur remplace le bouton et la feuille ne se ferme pas.

- **iPhone** : une fois tout envoyé, la feuille se ferme. En cas d'échec, le message d'erreur s'affiche sous l'aperçu
  et « Envoyer » reprend là où l'envoi s'est arrêté (ce qui est parti ne repart pas). Après un échec, la
  conversation choisie et le texte ne se modifient plus : la suite part au même endroit, ou « Annuler ».
- **Android** : les messages entrent dans la file d'envoi, « Envoyé à <nom> » s'affiche et la feuille se ferme ; la
  file envoie ensuite comme pour un message tapé (hors ligne : au retour du réseau).

### Refus avant l'envoi

Le premier qui s'applique s'affiche sous l'aperçu, « Envoyer » reste inactif :

1. pas de session : « Connecte-toi dans Bije pour partager. » (Android : bouton « Ouvrir Bije ») ;
2. plus de 10 éléments : « 10 photos, vidéos ou fichiers au plus. » ;
3. une vidéo ou un fichier de plus de 25 Mo : « « IMG_0042.MOV » est trop gros : 25 Mo au plus. » ; vide :
   « « notes.txt » est vide. » (le premier élément concerné, dans l'ordre) ;
4. un texte (ou une légende) de plus de 4 000 caractères : « Ce texte est trop long : 4 000 caractères au plus. »
   (caractères Unicode, comptés comme le serveur).

Rien à envoyer (texte vide et aucun élément) : « Envoyer » inactif, sans message. Aucune conversation :
« Aucune conversation. Ouvre Bije pour en commencer une. » Un élément illisible (refusé, ou que l'app d'origine ne
donne pas) ne part pas, et une note le dit sous l'aperçu : « Un élément n'a pas pu être lu : il ne part pas. »
(« 2 éléments n'ont pas pu être lus : ils ne partent pas. »).

### Règles communes (cas partagés : `contract/cases/share.json`)

**Texte prérempli** (`ShareText.initial(texts, urls)`) :

- chaque texte est nettoyé (espaces et sauts de ligne autour) ; les vides et les doublons exacts sont ignorés ;
- chaque lien est nettoyé ; il est ignoré s'il est vide, déjà donné, ou déjà contenu dans un texte gardé ;
- le tout est joint par un saut de ligne, les textes d'abord.

Android donne le texte de `EXTRA_TEXT` (un lien partagé par Chrome y arrive) ; l'iPhone donne les textes et les
liens web reçus. L'objet (`EXTRA_SUBJECT`, souvent le titre de la page) est ignoré : la carte d'aperçu le montre.

**Sorte d'élément** (`ShareKind.of(mime)`, type sans paramètres, en minuscules) : `photo` pour `image/jpeg`,
`image/png`, `image/gif`, `image/webp`, `image/heic` et `image/heif` ; `video` pour tout `video/…` ; `file` sinon
(`image/svg+xml`, `application/pdf`…). Seule la photo suit le chemin des photos ; la vidéo ne se distingue du
fichier que par son icône.

**Messages envoyés** (`SharePlan`) : le texte du champ, nettoyé, puis :

- aucun élément : rien si le texte est vide, sinon un message `text` ;
- sinon : un message par élément, dans l'ordre ; le premier a le texte pour légende, les suivants aucune.

## iPhone

### Cible `BijeShare` (`ios/project.yml`)

Extension `com.apple.share-services`, embarquée dans l'app iPhone (et depuis #193 dans l'app Mac, section « Mac »), bundle `com.riento.bije.share`, dépend de `BijeKit` seul. Interface SwiftUI dans un
`UIHostingController` (`ShareViewController`, `NSExtensionPrincipalClass`), sans storyboard.

Règle d'activation (dictionnaire, pas `TRUEPREDICATE`, refusé par l'App Store) : 1 lien web, du texte, et jusqu'à
10 images, 10 vidéos, 10 fichiers.

Lecture de ce qui est partagé (`NSExtensionItem`) : `attributedContentText` compte comme un texte ; pour chaque
pièce jointe, dans l'ordre : image (copiée par `loadFileRepresentation`, sinon lue par `loadDataRepresentation` si elle n'a pas de fichier ;
garde son format d'origine), vidéo
(`loadFileRepresentation`, copiée dans le dossier temporaire de l'extension), lien web (`URL` qui n'est pas un
fichier), texte, sinon fichier (`loadFileRepresentation` du premier type). Le nom vient de `suggestedName` (avec
l'extension du fichier reçu), le type MIME de l'`UTType`.

### Ce que l'extension partage avec l'app

L'extension tourne dans son propre processus et ne voit ni la base locale ni les réglages de l'app.

- **Session** : le jeton reste dans le trousseau. L'extension déclare le groupe de trousseau
  `$(AppIdentifierPrefix)com.riento.bije`, celui où l'app range déjà le jeton (son identifiant d'app, groupe par
  défaut sans `keychain-access-groups`) : rien à migrer. `KeychainTokenStore(accessGroup:)` lit dans ce groupe ; le
  nom du groupe vient de l'`Info.plist` de l'extension (`BijeKeychainGroup`).
- **Liste des conversations** : l'app écrit `ShareTargets.json` dans le conteneur du groupe d'apps
  `group.com.riento.bije` : URL du serveur, mon id, et pour chaque conversation (ordre de la liste) son id, sa sorte,
  son nom et son avatar. Pas de message, pas de jeton. Écrit à l'ouverture de la session et à chaque passage de l'app
  en arrière-plan, effacé à la déconnexion (fichier protégé jusqu'au premier déverrouillage). La liste de l'extension
  est donc celle de la dernière fois où Bije a quitté l'écran.
- **Avatars** : `GET /media/{id}/thumb` avec le jeton, comme l'app.

### Envoi

`ShareSender` (BijeKit) suit `SharePlan` avec `HTTPAPIClient` : photo préparée par `ImagePreparer` (ou envoyée telle
quelle si animée et acceptée par `AnimatedImageSniffer`), sinon `uploadFile` ; puis `sendMessage` avec un `client_id`
neuf. Un message à la fois, dans l'ordre ; il retient combien sont partis, pour reprendre après un échec. Le message
en cours garde son `client_id` et son média envoyé d'une tentative à l'autre : s'il était arrivé mais que la réponse
s'est perdue, le serveur le reconnaît (pas de doublon) et rien n'est téléversé deux fois. L'app
reçoit ensuite ces messages par la synchronisation, comme ceux d'un autre appareil.

Mémoire : une extension de partage a environ 120 Mo. Une seule pièce jointe est en mémoire à la fois (photo
décodée en vignette par ImageIO, fichier de 25 Mo au plus, refusé d'après sa taille avant d'être lu).

### Signature (une fois, sur un Mac avec le compte de l'équipe)

Le groupe d'apps et le nouvel identifiant `com.riento.bije.share` doivent exister sur le portail Apple : ouvrir le
projet dans Xcode, cibles `Bije` et `BijeShare` → « Signing & Capabilities » → « App Groups » : cocher
`group.com.riento.bije` (Xcode l'enregistre), puis lancer sur un iPhone. Xcode Cloud signe ensuite tout seul.

## Mac (#193)

La même cible `BijeShare`, construite aussi pour macOS (`supportedDestinations: [iOS, macOS]`), embarquée dans
l'app Mac (`Contents/PlugIns`). Même feuille « Envoyer à… », avec sa propre barre (« Annuler », titre, « Envoyer » ;
Échap et Retour) et un champ « Rechercher » en tête de la liste : la feuille du Mac n'a pas de barre d'outils.
L'hôte est un `NSViewController` qui contient la vue SwiftUI (`NSHostingView`).

- **Groupe d'apps** : `L4P667F5UD.com.riento.bije` (préfixé par l'équipe : valable dès macOS 14, sans
  enregistrement sur le portail), déclaré par `Bije-macOS.entitlements` et `BijeShare-macOS.entitlements`.
  `ShareTargets.containerURL` le lit dans les droits du processus : sans ce droit (build signé sans l'équipe), pas
  de conteneur, et macOS ne demande jamais d'accès à l'utilisateur.
- **Liste des conversations** : écrite comme sur l'iPhone, et aussi quand Bije n'est plus l'app au premier plan
  (`applicationDidResignActive`) : sur Mac, la fenêtre reste souvent visible derrière l'app d'où l'on partage.
- **Session** : en Release, le jeton passe dans le trousseau « protection des données » (celui de l'iPhone), seul
  trousseau du Mac où un groupe d'accès permet à l'extension de le lire ; l'app y reprend, à sa première lecture,
  le jeton gardé par les builds précédents dans l'ancien trousseau. En Debug, le fichier de `DevFileTokenStore` est
  dans le conteneur du groupe, où l'extension le lit aussi.
- **Signature** : l'identifiant `com.riento.bije.share` doit avoir un profil Mac (signature automatique avec un
  compte de l'équipe dans Xcode). Un build signé en local (sans équipe) embarque l'extension, mais elle affiche
  « Connecte-toi dans Bije pour partager. » (pas de groupe d'apps).

## Android

- `ShareActivity` (exportée, `ACTION_SEND` et `ACTION_SEND_MULTIPLE`, type `*/*`), thème de l'app, hors des apps
  récentes. Elle lit `EXTRA_TEXT` et `EXTRA_STREAM` (un ou plusieurs `Uri`), nom et taille par `OpenableColumns`,
  type par le `ContentResolver` (sinon celui de l'intent).
- **Sécurité** : seuls les `Uri` `content://` d'une autre app sont lus. Un `file://`, ou un `Uri` du `FileProvider`
  de Bije (`com.riento.bije.files`), est ignoré : une app malveillante pourrait sinon faire lire à Bije ses propres
  fichiers privés et les envoyer.
- La liste vient de la base locale (`observeConversationList`), comme l'écran principal.
- Envoi : chaque élément est lu, préparé (`SharedMessage.attachment` : photo, GIF animé ou fichier) et mis dans la
  file d'envoi (`LiveSession.queueShared`), un à la fois et dans l'ordre, puis la file part (`sendQueued`). La lecture
  se fait avant que l'activité se ferme : l'accès aux `Uri` reçus ne dure pas au-delà.
- Sans session : le refus 1 et « Ouvrir Bije » (`MainActivity`).

## Conversations dans la feuille du système

Décidé sur demande directe (« pouvoir partager directement dans des groupes depuis le sharing center d'iOS »). La
feuille du système propose aussi des conversations de Bije, groupes et messages directs, à côté des apps : « Famille »
avec sa photo et la pastille de Bije. Un toucher ouvre « Envoyer à… » avec cette conversation déjà choisie et en tête
de la liste ; il reste à toucher « Envoyer » (rien ne part tout seul), et on peut encore en choisir une autre.

Règles communes (cas partagés `suggested` et `placeholders`) :

- une conversation proposée qui n'existe plus pour moi : la feuille s'ouvre sans choix, comme depuis l'icône de Bije ;
- image : la photo de la conversation, sinon ses initiales, l'emoji du groupe ou le symbole « groupe » ;
- le système ne reçoit que l'identifiant, le nom et l'image de la conversation, jamais un message, et tout reste sur
  l'appareil ;
- une conversation quittée ou supprimée, ou un message direct avec une personne bloquée (#3), n'est plus proposée ; à
  la déconnexion d'un compte, plus aucune des siennes ;
- plusieurs serveurs (`2026-12-27-multi-server-design.md`) : les conversations de tous les comptes sont proposées
  ensemble. Un compte par serveur, donc l'identifiant de la conversation suffit à retrouver le sien. La feuille du
  système ne montre pas la pastille du serveur ; « Envoyer à… » la montre avant l'envoi.

C'est le système qui choisit lesquelles il montre, et dans quel ordre : Bije ne peut pas l'imposer.

**iPhone** (`ShareSuggestions`, BijeKit) : iOS apprend les conversations par les messages envoyés. À chaque message
accepté par le serveur, l'app (`LiveSession.onSent`) ou l'extension donne une `INInteraction` avec un
`INSendMessageIntent` (nom, `conversationIdentifier`, image de 360 px). Une conversation n'apparaît donc qu'après un
message envoyé depuis cet iPhone avec cette version, et l'historique ne compte pas. `IntentsSupported` dans
l'`Info.plist` de l'extension ; elle lit le choix dans `extensionContext.intent`. Aucun droit Siri. Oubli :
`INInteraction.delete(with:)` quand l'app réécrit la liste d'un compte (`ShareTargets.json`), à la déconnexion de ce
compte, et par l'extension quand la conversation touchée n'existe plus ; `deleteAll()` quand il ne reste aucun compte.

**Android** (`ShareShortcuts`, « Direct Share », Android 10 et plus) : un raccourci dynamique par conversation, relié à
`ShareActivity` par `res/xml/shortcuts.xml`. Les 8 plus récentes, tous comptes confondus, sont publiées quand Bije quitte l'écran ; un message
envoyé remonte la sienne (`pushDynamicShortcut`). `ShareActivity` lit le choix dans `EXTRA_SHORTCUT_ID`. Un appui long
sur l'icône de Bije montre aussi ces conversations et les ouvre. Android 8 et 9 : seulement cet appui long (leur
feuille demanderait la bibliothèque `androidx.sharetarget`).

**Mac** : sans objet, macOS ne donne pas d'intention aux extensions de partage (`NSExtensionContext.intent` n'existe
que sur iOS). **Web** : sans objet. **Serveur** : rien ne change.

## Tests

- Cas partagés `contract/cases/share.json` (texte prérempli, sorte d'élément, messages et refus, conversation proposée
  et son image), lus par
  `BijeKitTests/ShareTests.swift` et `kit/…/presentation/ShareTest.kt`.
- iPhone (BijeKit) : `ShareTargets` (écriture, lecture, effacement), `ShareSender` contre le faux `APIClient`
  (ordre, légende sur le premier, photo animée telle quelle, reprise après un échec). L'extension elle-même se
  vérifie à la main sur un iPhone (Safari : un lien ; Photos : deux photos et une vidéo ; Fichiers : un PDF).
- Android (kit) : `SharedMessage.attachment` (photo, GIF animé, fichier, image illisible en fichier), `queueShared` (ordre dans
  la file). App : `ShareIntake` (lecture de l'intent, `Uri` refusés) sous Robolectric.
- Conversations dans la feuille du système : ce que Bije publie et retire est testé (`ShareTests.swift`,
  `ShareShortcutsTest.kt`) ; ce que le système en montre se vérifie à la main, sur un vrai téléphone (les README
  d'`ios/` et d'`android/`).

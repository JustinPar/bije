# Vidéos dans les conversations, entrée « Photo ou vidéo » du bouton « + »

Date : 2026-11-12. Statut : décidé sur demande directe (« Allow to upload videos. Can be mixed as a button with
images, something like "media" »), serveur et quatre clients dans une même PR.

## Objectif

Envoyer une vidéo et la regarder dans la conversation, comme une photo : une image d'aperçu dans la bulle, un ▶︎, la
durée, et la lecture d'un toucher. Aujourd'hui une vidéo ne part que par « Fichier » (25 Mo au plus, sans aperçu ni
lecture, ouverte comme un document).

Décisions :

1. Un nouveau type de message **`video`**, à côté de `image`, `voice` et `file`. L'API ne change que par ajout : une
   app qui ne connaît pas `video` affiche une bulle vide (ou la légende), comme pour les vocaux et les fichiers avant
   leur mise à jour.
2. Pas de ffmpeg sur alwaysdata (`deploy/README.md`) : **le serveur ne décode ni ne réencode rien**. Il vérifie le
   conteneur (MP4 ou QuickTime, piste vidéo H.264 ou HEVC), en lit la durée et la taille d'affichage, et stocke le
   fichier tel quel. L'image d'aperçu (« poster ») est **fabriquée par l'app** et envoyée avec la vidéo.
3. **Les apps iPhone, Mac et Android compressent** avant l'envoi : H.264 + AAC dans un MP4, côté le plus long
   1280 px au plus (jamais agrandi), environ 2 Mbit/s pour l'image et 128 kbit/s pour le son, `moov` en tête quand
   l'outil le permet. Une minute pèse alors environ 16 Mo. **Le web envoie le fichier tel quel** (pas d'outil de
   compression fiable dans un navigateur) : un MP4 ou un MOV seulement.
4. Limites : **5 minutes** (305 000 ms, marge d'arrondi, comme les vocaux) et **100 Mo** (100 000 000 octets) par
   vidéo, une seule constante par code (`MAX_VIDEO_MS`, `MAX_VIDEO_BYTES`). 5 minutes compressées font environ
   80 Mo. Le quota disque d'alwaysdata est partagé (14,65 Go au 6/10, alerte `DISK_ALERT_GB`) : les vidéos sont le
   premier poste qui le remplira, à surveiller.
5. Le serveur **n'a plus la vidéo entière en mémoire** : l'envoi est écrit sur disque au fil de l'eau, et
   `GET /media/{id}` lit seulement la plage demandée (`Range`), pour tous les médias. Indispensable pour la lecture en
   continu (AVPlayer, ExoPlayer et `<video>` demandent le fichier par morceaux).
6. Le bouton « + » mélange photos et vidéos : l'entrée photo du menu devient « photo ou vidéo » (voir le tableau).
   « Fichier » envoie toujours une vidéo telle quelle, en fichier, comme une image.

Hors périmètre : conservation limitée dans le temps, plusieurs vidéos d'un coup depuis le « + », lecture en boucle sans
le son façon GIF, vidéos envoyées par « Fichier » (elles restent des fichiers). Les quatre suites ouvertes d'abord
(#355 à #358) sont livrées dans la même PR : voir « Suites » en fin de document.

## Ce que voient les utilisateurs

### Le bouton « + »

| Client | Avant | Après |
|---|---|---|
| iPhone | « Prendre une photo », « Choisir dans la photothèque », … | « Appareil photo » (photo ou vidéo, au choix dans l'appareil photo du système), « Photos et vidéos » (la photothèque, photos et vidéos), … |
| Mac | « Choisir une image… », « Choisir dans la photothèque », … | « Choisir une photo ou une vidéo… », « Photos et vidéos », … |
| Web | « Photo… », … | « Photo ou vidéo… » (`accept="image/*,video/mp4,video/quicktime,.heic,.heif,.mov,.mp4,.m4v"`), … |
| Android | « Prendre une photo », « Choisir dans la photothèque », … | « Prendre une photo », « Filmer une vidéo », « Photos et vidéos » (sélecteur du système, images et vidéos), … |

Le reste du menu ne bouge pas (GIF, fichier, sondage, Bijou, « Coller l'image » sur Mac). Libellé d'accessibilité du
bouton : « Joindre une photo, une vidéo ou un fichier ». Le web et le Mac acceptent aussi une vidéo glissée (ou
collée, sur le web) : un MP4 ou un MOV part en vidéo, tout autre type vidéo attend comme un fichier.

### Avant l'envoi

- La vidéo choisie attend au-dessus du champ, comme une photo : sa première image, la durée en bas à gauche
  (« 0:42 »), ✕ pour la retirer. Un seul élément attend à la fois (photo, vidéo ou fichier) : choisir l'un remplace
  l'autre. Le texte tapé devient la légende.
- iPhone, Mac, Android : la compression commence dès le choix. Pendant ce temps, un indicateur d'activité et
  « Préparation… » couvrent l'aperçu, et « Envoyer » est désactivé. Retirer la vidéo annule la compression.
- Refus, tout de suite (avant la compression) :
  - plus de 5 minutes : « Cette vidéo est trop longue : 5 minutes au plus. »
  - illisible par l'app : « Impossible de lire cette vidéo. »
- Refus après la compression (ou tout de suite sur le web) : plus de 100 Mo : « Cette vidéo est trop lourde : 100 Mo
  au plus. » Web, type autre que MP4 ou MOV : « Seuls les MP4 et les MOV peuvent être envoyés comme vidéo. Envoie-la
  comme fichier. »
- Échec de la compression : « Impossible de préparer cette vidéo. »

### L'envoi

Par la file d'envoi existante (relance hors ligne, `client_id`). La bulle apparaît tout de suite avec l'aperçu local
et un indicateur d'activité à la place du ▶︎, jusqu'à la confirmation du serveur. Pas de pourcentage en v1.

### La bulle

L'image d'aperçu, aux proportions de la vidéo (`width`/`height`, mêmes bornes de taille que les photos ; 16:9 si
elles valent 0), coins arrondis comme une photo. Au centre un ▶︎ blanc sur un disque sombre translucide ; en bas à
gauche la durée (« 1:05 ») sur une pastille sombre. Sans aperçu (`poster: false`) : un fond gris foncé avec le ▶︎ et
la durée. La légende, s'il y en a une, s'affiche dessous comme celle d'une photo. Menu habituel : répondre, réagir,
modifier la légende, supprimer.

### La lecture

Toucher la bulle ouvre la vidéo en plein écran, en lecture tout de suite, avec les commandes du système (lecture,
pause, avance, son, plein écran, AirPlay et image dans l'image quand le système les offre), et ✕ ou glisser vers le
bas pour fermer. La vidéo est lue en continu depuis `GET /media/{id}` (requêtes `Range`), sans attendre le
téléchargement complet.

- iPhone et Mac : `AVPlayerViewController` (iPhone) / `AVPlayerView` (Mac) via `VideoPlayer` ou un pont, sur un
  `AVURLAsset` qui porte l'en-tête `Authorization` (option `AVURLAssetHTTPHeaderFieldsKey`).
- Web : un `<video controls autoplay>` dans la visionneuse plein écran existante des photos (le cookie de session
  suffit), `poster` = `/media/{id}/thumb`.
- Android : un écran plein écran avec ExoPlayer (`media3-exoplayer`, déjà là) et `PlayerView` (`media3-ui`), source
  `DefaultHttpDataSource` avec l'en-tête `Authorization`.

Échec de la lecture : « Impossible de lire la vidéo. »

Enregistrer la vidéo : dans la visionneuse, le même bouton que pour une photo (iPhone : « Enregistrer dans
Photos » après téléchargement ; Mac et web : téléchargement sous `video.mp4` ; Android : « Téléchargements »). Si un
client n'a pas ce bouton pour les photos, il ne l'ajoute pas pour les vidéos.

### Ailleurs

- Aperçu dans la liste, citation d'une réponse, notification locale, recherche : « 🎬 Vidéo (0:42) », ou
  « 🎬 légende » quand il y a une légende (comme « 📷 légende » pour une photo).
- Notification push (serveur) : « 🎬 Vidéo (0:42) ».
- `@ia` et le résumé des non-lus : « [vidéo 0:42] légende ». L'IA ne voit pas la vidéo.
- Réglages de la conversation, onglet « Médias » : les vidéos y sont, entre les photos, avec leur aperçu, un petit
  ▶︎ et la durée ; un toucher ouvre le lecteur. Elles ne sont plus dans « Fichiers » (sauf celles envoyées par
  « Fichier »).
- Statistiques de réactions (message vedette) : « 🎬 Vidéo » ou « 🎬 légende ».

## Règles communes (cas partagés : `contract/cases/videos.json`)

- **Durée** : `m:ss`, arrondie à la seconde la plus proche, moitié vers le haut : `s = (ms + 500) / 1000` en entiers
  (règle des vocaux). 0 → « 0:00 », 999 → « 0:01 », 59 499 → « 0:59 », 59 500 → « 1:00 », 305 000 → « 5:05 ».
- **Aperçu** (liste, citation, recherche, notification locale) : légende vide (après `trim`) → « 🎬 Vidéo (m:ss) »,
  sinon « 🎬 » + espace + la légende réduite comme celle d'une photo.
- **Taille cible de la compression** : la taille d'affichage (rotation appliquée) ramenée pour que le côté le plus
  long fasse au plus 1280, proportions gardées, chaque côté arrondi au pair inférieur (H.264), jamais agrandie, au
  moins 2. `w' = floor(w × 1280 / max(w, h))`, idem pour `h`, puis `- (x mod 2)`. 1920×1080 → 1280×720, 1080×1920 →
  720×1280, 3840×2160 → 1280×720, 640×480 → 640×480, 1281×721 → 1280×720, 1279×719 → 1278×718, 1000×1 → 1000×2.
- **Durée acceptée** : `ms ≤ 305 000`.

## Serveur

### Envoi de la vidéo

`POST /media` (multipart, route existante) avec `purpose=video` :

- partie `file` : la vidéo, au plus 100 000 000 octets (au-delà `413 media_too_large`, « video exceeds 100 MB ») ;
- partie `poster` (facultative) : l'image d'aperçu (JPEG, PNG ou WebP, 20 Mio au plus), traitée comme une photo de
  message (`process_image`, `Purpose::Message`, sortie `full` : JPEG, côté ≤ 2048, métadonnées retirées). Illisible :
  `400 media_invalid`.
- vérification (lecteur de boîtes ISO/IEC 14496-12, le même que pour les vocaux, mis en commun dans
  `server/src/media/mp4.rs`) : boîte `ftyp` en premier, une `mdat`, une `moov` (16 Mo au plus) avec une piste dont
  le `hdlr` vaut `vide` et dont la première entrée `stsd` est `avc1`, `avc3`, `hvc1` ou `hev1`. Durée : celle de la
  piste (`mdhd`), sinon du film (`mvhd`), sinon la somme des fragments (`moof`), comme pour les vocaux. Taille
  d'affichage : `width`/`height` de `tkhd` (virgule fixe 16.16, partie entière) ; si la matrice tourne d'un quart de
  tour (`a = d = 0`), largeur et hauteur sont échangées. Sinon `400 media_invalid` (« only MP4 or QuickTime videos in
  H.264 or HEVC are accepted »). Durée nulle : `400 media_invalid`. Au-delà de 305 000 ms : `400 video_too_long`
  (nouveau code, « videos last at most 5 minutes »).
- stockage : la vidéo telle quelle sous `ab/cd/<uuid>.mp4`, type **toujours `video/mp4`** (un MOV H.264 est lu par
  tous les navigateurs sous ce type, pas sous `video/quicktime` avec `nosniff`) ; l'aperçu sous `ab/cd/<uuid>_thumb.jpg`,
  ou, sans aperçu, `thumb_path` = la même clé que la vidéo (comme un vocal).
- `media.duration_ms`, `width`, `height` renseignés ; `file_name` nul.

Réponse `201` : `{"id","width","height","size","mime":"video/mp4","duration_ms","file_name":null}`.

L'envoi est écrit dans un fichier temporaire au fil de l'eau (dossier `.tmp` des médias), lu ensuite pour la
vérification sans charger la vidéo en mémoire (seule `moov` est lue), puis déplacé à sa place. Les autres types
(photo, vocal, fichier, 25 Mo au plus) sont lus en mémoire comme avant. La limite de corps de la route passe à
101 Mo ; les autres types gardent leurs limites, vérifiées une fois le type connu. `purpose` peut toujours arriver
après `file`.

### Migration `0040_video_messages.sql` (ajouts seulement)

- contrainte `messages.kind` étendue à `'video'` ;
- index partiel `messages_shared_idx` recréé avec `kind IN ('image', 'video', 'file')` ;
- fonction SQL `message_video(kind, media_id)` qui construit l'objet `video` de `MessageDto`.

Les requêtes qui reconnaissaient un vocal à `duration_ms IS NOT NULL` (un vocal pas encore utilisé, l'expiration
des vocaux `VOICE_AUDIO_RETENTION_DAYS`) vérifient aussi `mime = 'audio/mp4'` : une vidéo n'est ni un vocal ni
effacée par l'expiration des vocaux.

### Message

`POST /conversations/{id}/messages` avec `kind = "video"` : `media_id` obligatoire, une vidéo (`purpose=video`)
envoyée par l'auteur ; `body` = légende facultative (4 000 caractères au plus), modifiable par `PATCH` comme celle
d'une photo. Sinon `400 bad_request` (« media_id must be a video you uploaded »). Une vidéo ne sert qu'à un message
`video` : ni photo, ni avatar, ni vocal, ni fichier.

`MessageDto` gagne `video`, `null` pour les autres types et pour une vidéo supprimée (un serveur plus ancien
n'envoie pas la clé, lue `null`) :

```json
"video": { "duration_ms": 42000, "width": 720, "height": 1280, "size": 8421337, "mime": "video/mp4", "poster": true }
```

`width`/`height` : taille d'affichage (0 si inconnue). `poster` : une image d'aperçu existe, servie par
`GET /media/{id}/thumb`.

### Lecture

`GET /media/{id}` : mêmes droits que pour une photo, `Content-Type: video/mp4`, pas de `Content-Disposition` (lu sur
place). `GET /media/{id}/thumb` : l'aperçu en `image/jpeg` ; sans aperçu, `404 not_found`.

Tous les médias sont désormais servis par morceaux : la longueur est lue sur le disque, et seule la plage demandée
est lue et envoyée en flux (`206` avec `Content-Range`) ; sans `Range`, le fichier entier en flux (`200`).

### Le reste

- Notification : « 🎬 Vidéo (0:42) ».
- Contexte de l'IA : « [vidéo 0:42] légende ». Une légende de vidéo ne déclenche pas `@ia`, comme celle d'une photo.
- `/traduire` : traduit la légende, comme pour une photo.
- Onglet « Médias » (`GET /conversations/{id}/shared?tab=media`) : messages `image` et `video`.
- Suppression du message : `media_id` remis à `null`, donc `video: null`. Suppression du compte : les vidéos envoyées
  et jamais jointes sont effacées avec les photos (requête existante).

## Clients

Tous : menu « + » du tableau, vidéo en attente au-dessus du champ, envoi par la file d'envoi existante (le fichier
compressé et l'aperçu copiés dans le stockage de l'app avant d'y entrer), bulle vidéo, lecteur plein écran, aperçu
« 🎬 … », vidéos dans l'onglet « Médias », règles de `contract/cases/videos.json` testées. Base locale (iPhone, Mac,
Android) : colonne(s) de la vidéo ajoutées par une migration, curseur de synchronisation remis à zéro pour relire les
messages déjà reçus (comme pour les fichiers). Envoi : `purpose=video` en premier, puis `poster` (JPEG, image à
0,5 s, ou la première si la vidéo est plus courte, rotation appliquée, côté le plus long ≤ 1280), puis `file`.

- **iPhone et Mac** (`ios/`) : `PhotosPicker` `matching: .any(of: [.images, .videos])` (le `Transferable` d'une vidéo
  est un fichier copié dans le conteneur de l'app) ; appareil photo : `UIImagePickerController` avec
  `mediaTypes = [UTType.image, UTType.movie]` ; Mac : `fileImporter` `[.image, .movie]` pour « Choisir une photo ou
  une vidéo… ». Compression par `AVAssetReader`/`AVAssetWriter` (H.264, `AVVideoAverageBitRateKey` 2 000 000, AAC
  128 000, `shouldOptimizeForNetworkUse = true`), aperçu par `AVAssetImageGenerator` (`appliesPreferredTrackTransform`).
  Logique pure (taille cible, durée, aperçu, décodage) dans BijeKit.
- **Web** (`web/`) : le même `<input type="file">` que les photos, filtre élargi ; une vidéo : type MP4/MOV (par le
  type ou l'extension `.mp4`, `.m4v`, `.mov`), taille ≤ 100 Mo ; durée, taille et aperçu lus par un `<video>` caché et
  un `<canvas>` (si le navigateur ne sait pas la décoder, par exemple du HEVC sous Firefox : envoyée sans aperçu,
  durée inconnue tolérée, le serveur fait foi).
- **Android** (`android/`) : `PickVisualMedia(ImageAndVideo)`, `CaptureVideo` vers un fichier du `FileProvider`
  pour « Filmer une vidéo » ; compression par `media3-transformer` (H.264 720p, 2 Mbit/s), aperçu par
  `MediaMetadataRetriever.getScaledFrameAtTime` ; lecture `media3-exoplayer` + `media3-ui`. Logique pure dans `kit`.

## Tests

- Serveur : vidéos d'essai fabriquées par ffmpeg et commitées sous `server/tests/fixtures/` (H.264 paysage, H.264
  portrait par matrice de rotation, HEVC, fragmentée, sans piste vidéo, trop longue par l'en-tête). Unitaires du
  lecteur MP4 (durée, taille, rotation, codec, refus). Intégration : envoi avec et sans aperçu, aperçu illisible,
  type refusé, trop longue, trop lourde, message `video` (média d'un autre refusé, photo refusée comme vidéo, vidéo
  refusée comme photo, vocal, fichier et avatar), légende modifiable, `Range` (206, 416, flux entier), `/thumb` 404
  sans aperçu, notification, contexte de l'IA, onglet « Médias », expiration des vocaux qui épargne les vidéos,
  contrat (`contract/fixtures/video_message.json`).
- Clients : décodage de `video`, cas partagés `videos.json`, aperçu de la liste, et chacun ses tests habituels
  (Vitest et Playwright pour le web, JVM pour Android, `swift test` pour BijeKit).

## Suites livrées dans la même PR (#355 à #358)

Décidé le 2026-11-12 sur demande directe (« Fais directement les autres issues : 355 / 356 / 357 & 358 dans cette
même PR »).

### Progression de l'envoi (#355)

Pendant `POST /media` d'une vidéo, la bulle en attente montre un anneau qui se remplit à la place de l'indicateur
d'activité, et le pourcentage dans la pastille de durée (« 42 % »). Une fois tout envoyé, en attendant la réponse du
serveur puis le message, l'indicateur d'activité revient. Calcul : `floor(envoyés × 100 / total)`, borné à 0–100, 0
si le total est inconnu (cas `upload_progress`). Vidéos seulement (une photo ou un fichier part assez vite). Une
relance hors ligne repart de 0 %.

- iPhone et Mac : `URLSessionTaskDelegate.urlSession(_:task:didSendBodyData:…)` sur l'envoi depuis le fichier.
- Web : `XMLHttpRequest` pour `POST /media` d'une vidéo (`upload.onprogress`) ; `fetch` ne donne pas la progression.
- Android : un `RequestBody` qui compte les octets écrits.

La progression vit en mémoire (pas dans la base) : une app relancée montre l'indicateur d'activité jusqu'au prochain
octet envoyé.

### Partager vers Bije en vidéo (#356)

Une vidéo partagée depuis une autre app (MP4, MOV, M4V : `video/mp4`, `video/quicktime`, `video/x-m4v`) part en
message `video`, préparée comme depuis le « + » (compression, aperçu, 5 min au plus, 100 Mo au plus après
compression). Elle n'est plus limitée à 25 Mo avant compression. Un autre type de vidéo (WebM, AVI…) part en fichier,
25 Mo au plus, comme avant. Refus pendant la préparation, dans la feuille de partage : « « IMG_0042.MOV » est trop
longue : 5 minutes au plus. », « « IMG_0042.MOV » est trop lourde : 100 Mo au plus. » (après compression),
« Impossible de préparer « IMG_0042.MOV ». » ; une vidéo vide est refusée tout de suite (« « … » est vide. »). Cas partagés : `contract/cases/share.json`
(`kinds`, `plans`).

- iPhone et Mac : l'extension `BijeShare` utilise `VideoPreparer` de BijeKit (lecture et écriture au fil de l'eau,
  la mémoire limitée d'une extension suffit), puis envoie elle-même, comme les autres pièces.
- Android : `ShareActivity` prépare la vidéo comme le composer, puis la met dans la file d'envoi.

### Points à corriger relevés à la relecture (#357)

- Android : glisser vers le bas ferme le lecteur, comme sur iPhone (la zone des commandes de `PlayerView` garde ses
  touchers).
- Partout : le texte après « Enregistrer » dans l'onglet « Médias » compte les vidéos (cas `saved_texts`) : que des
  photos « 3 photos enregistrées », que des vidéos « 2 vidéos enregistrées », un mélange « 3 médias enregistrés » ; en
  cas d'échec partiel « 2 sur 3 enregistrées » (que des photos ou que des vidéos) ou « 2 sur 3 enregistrés » (mélange).
- iPhone : une vidéo HDR (HLG, Dolby Vision) est convertie en SDR BT.709 à la lecture (`AVVideoColorPropertiesKey` dans
  les réglages de sortie du lecteur), pour ne plus avoir des couleurs délavées.
- Mac : enregistrer une vidéo vers le dossier choisi ne bloque plus l'interface (copie hors du fil principal).
- iPhone : un Live Photo choisi dans « Photos et vidéos » reste une photo.

Les vérifications sur appareil de #357 (lecture en continu, rotation, couleurs, compression Android) restent à faire
sur un vrai téléphone : cette PR ne peut pas les remplacer.

### Enregistrement automatique des vidéos reçues (#358)

Un réglage du compte de plus, sous « Enregistrer les photos reçues » : **« Enregistrer aussi les vidéos (en Wi-Fi) »**,
désactivé par défaut, sur iPhone et Android seulement (même raison que pour les photos). Règle (cas `auto_save`) :

- le choix de la conversation, sinon celui du compte pour les photos (`auto_save_photos`), doit dire oui ;
- **et** le réglage vidéos du compte (`auto_save_videos`) est activé ;
- **et** l'appareil est sur un réseau non facturé à l'usage (Wi-Fi) au moment où la vidéo arrive par la
  synchronisation ; sinon elle n'est pas enregistrée (pas de file d'attente) et « Enregistrer » reste offert ;
- puis les mêmes conditions que pour une photo : pas de moi, non supprimée, avec média, pas déjà enregistrée.

Le choix par conversation (« Toujours », « Jamais ») vaut pour les photos et les vidéos. iPhone : dans Photos ;
Android : `Movies/Bije`. Une vidéo enregistrée est marquée « Déjà enregistrée » comme une photo.

API (ajout) : `SettingsDto.auto_save_videos: bool` (défaut `false`), `PATCH /settings` accepte `auto_save_videos`,
migration `0041_auto_save_videos.sql`. Supprimer son compte remet le réglage par défaut.


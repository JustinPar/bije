# GIF : recherche Klipy et GIF animés

Issue : #13 (proposée par Rob). Tous les clients dans le même lot : serveur, iPhone et Mac, web, Android.

## But

Deux usages, livrés ensemble :

1. **GIF de réaction** : une entrée « GIF » dans le menu « + » du champ de saisie ouvre un sélecteur avec recherche,
   comme sur WhatsApp ou Slack. Le fournisseur est Klipy.
2. **Ses propres GIF** : un GIF ou un WebP animé envoyé depuis la photothèque, un fichier, un copier-coller ou un
   glisser-déposer reste animé au lieu d'être converti en JPEG fixe.

Un GIF est un **message `image`** comme une photo : légende, réponse, réactions, transfert et suppression ne changent
pas. Seul le fichier stocké change.

## Décisions

- **Fournisseur : Klipy**, avec la clé de test (100 appels par heure). L'API Tenor est fermée depuis le 30 juin 2026.
  Klipy est appelé derrière une interface interne au serveur, pour pouvoir passer à un autre fournisseur sans toucher
  aux apps. La clé de production, gratuite et sans limite d'appels, se demande sur le Partner Panel de Klipy : on la
  demandera dès que le sélecteur sera en prod (il faut joindre une vidéo de l'intégration et respecter l'attribution,
  voir « Sélecteur de GIF »).
- **Aucun filtre de contenu** (`content_filter=off`), voulu par l'admin. Conséquence App Store : voir « App Store ».
- **Format** : les GIF de Klipy sont pris en **WebP animé** (environ 10 fois plus léger que le `.gif`). Les GIF et
  WebP envoyés par les utilisateurs sont gardés tels quels. Pas de conversion vidéo (MP4) : il aurait fallu ffmpeg sur
  le serveur et un lecteur vidéo par client.
- **Tout passe par le serveur de Bije** : recherche, aperçus et téléchargement. Klipy ne voit ni l'utilisateur, ni son
  appareil, ni son adresse IP, ni la conversation.

## Serveur

### Fichiers animés (`POST /media`, `purpose=message`)

Le serveur reconnaît le format par les octets, comme aujourd'hui.

- **JPEG et PNG** : rien ne change.
- **GIF ou WebP** :
  - **animé** (au moins 2 images) : vérifié, puis stocké **tel quel**. Les métadonnées sont retirées sans
    réencoder les images : blocs `EXIF` et `XMP ` d'un WebP, commentaires et extensions d'application (sauf la boucle
    `NETSCAPE2.0`/`ANIMEXTS1.0`) d'un GIF ;
  - **fixe** : décodé et réencodé en JPEG, comme une photo.
- **Vérification d'un fichier animé** : 15 Mo au plus (413 `media_too_large`), 1 024 px de côté au plus, 500 images au
  plus, et au plus 400 millions de pixels au total (largeur × hauteur × images). Toutes les images sont décodées : un
  fichier qui ne se décode pas jusqu'au bout est refusé. Hors limites ou illisible : 400 `media_invalid`, avec un
  message qui le dit (« animated image too large »).
- **Vignette** : la première image, en JPEG, côté le plus long 400 px, comme pour une photo.
- **Base** : `media.mime` vaut `image/gif` ou `image/webp`. Une nouvelle colonne `media.animated BOOLEAN NOT NULL
  DEFAULT false` (migration suivante, `0019_…` ou le numéro libre à la fusion).
- **Réponse 201** : `{"id","width","height","size","mime":"image/gif"|"image/webp","duration_ms":null,"file_name":null}`.
- `avatar` : un GIF ou un WebP, animé ou non, devient un JPEG fixe (première image). Pas d'avatar animé.
- `GET /media/{id}` sert le fichier avec son vrai `Content-Type` ; `/thumb` sert la vignette JPEG.
- La crate `image` gagne les fonctionnalités `gif` et `webp`, et rien d'autre.

### `MessageDto.image` (ajout)

Pour un message `image` : `"image": {"mime": string, "width": int, "height": int, "animated": bool}`. Sinon, et une
fois le message supprimé : `null`. Il est construit par une fonction SQL `message_image(kind, media_id)`, sur le modèle
de `message_file`. Une app plus ancienne ignore ce champ et montre la première image fixe : rien ne casse.

### Textes d'aperçu

Pour un message `image` animé, l'aperçu dit **« GIF »** au lieu de « 📷 Photo » (push APNs et FCM, notification Mac,
liste des conversations, citation). La légende reste ignorée, comme pour une photo.

### Recherche Klipy

Configuration : `KLIPY_API_KEY` (absente : les routes ci-dessous répondent 503 `gifs_unavailable`). Les appels à Klipy
partent de `https://api.klipy.com/api/v1/{clé}/gifs/…`, avec `content_filter=off`, `locale=fr`, `per_page=24`, et sans
`customer_id`. Ils passent par un client HTTP avec un délai de 5 s.

Routes (authentifiées, comme le reste) :

- `GET /gifs/trending?page=N`, `GET /gifs/search?q=…&page=N` → 200
  `{"items":[{"id": string, "title": string, "width": int, "height": int}], "has_next": bool}`.
  - `id` est l'identifiant Klipy (`slug`), `width` et `height` ceux de l'aperçu.
  - `q` est rogné, puis limité à 1 à 100 caractères (400 `bad_request` sinon).
  - `page` va de 1 à 20 (défaut 1).
- `GET /gifs/preview/{id}` → l'aperçu animé, servi par le serveur : la plus petite variante WebP de Klipy (`xs`, à
  défaut `sm`), 2 Mo au plus. `Cache-Control: private, max-age=3600`. Seuls les `id` vus dans une réponse de recherche
  ou de tendances encore en cache sont acceptés (404 `not_found` sinon) : le serveur ne sert jamais une adresse qu'il
  n'a pas obtenue de Klipy.
- `POST /media` avec `purpose=gif` et une partie texte `gif_id` (pas de partie `file`) : le serveur télécharge la
  variante WebP `md` de cet `id`, ou `sm` si `md` dépasse 8 Mo. Il la vérifie comme un fichier animé, la stocke et
  répond comme pour un GIF envoyé. L'`id` doit venir d'une recherche encore en cache, sinon il est relu par l'API
  `items` de Klipy (un appel). Le média ne sert qu'un message `image`, comme une photo.

Les téléchargements de fichiers chez Klipy n'acceptent que des URL `https://static.klipy.com/…` (ou l'hôte des fichiers
vu dans les réponses de l'API), lues par le client anti-SSRF des aperçus de liens.

Cache en mémoire (par processus) :

| Quoi | Durée |
|---|---|
| tendances (par page) | 10 min |
| recherche (par texte replié en minuscules, et par page) | 1 h |
| aperçus (octets) | 1 h, 50 Mo au plus en tout, les plus anciens sortent d'abord |

Limites :
- Klipy répond 429, ou quota dépassé : 503 `gifs_unavailable`, et le cache reste servi.
- Par utilisateur : 60 recherches par minute (429 `rate_limited`), contre les boucles d'une app.

Après l'envoi d'un GIF de Klipy, le serveur appelle l'API `share` de Klipy (sans `customer_id`, avec le texte de la
recherche si elle est connue). Cet appel compte dans le quota ; s'il échoue, rien ne change pour l'utilisateur.

Le serveur ne journalise ni le texte des recherches ni les `id` : seulement leur nombre et les erreurs.

## Apps

### Sélecteur de GIF

- **Entrée** : « GIF » dans le menu « + » du champ de saisie, à côté de Photo et Fichier, dans les conversations
  privées et les groupes. Pas en modification d'un message. Toujours visible : une erreur 503 s'affiche dans la feuille.
- **Feuille** (panneau sur Mac et web) : un champ dont le texte d'invite est « Rechercher sur KLIPY », une grille de 2
  colonnes (3 sur Mac et web) qui défile et charge la page suivante en bas. Sans texte : les tendances. La recherche part
  après 400 ms sans frappe, et une requête en cours est annulée par la suivante.
- **Attribution Klipy** (guide d'attribution de Klipy, condition pour obtenir la clé de production) :
  - obligatoire : le texte d'invite du champ nomme KLIPY, **en majuscules** ;
  - recommandé, retenu : le logo officiel « Powered by KLIPY » à côté du champ de recherche, visible tant que la feuille
    est ouverte. Fichiers fournis par Klipy, dans `docs/brand/klipy/` : `powered-by-klipy-black.svg` (thème clair),
    `powered-by-klipy-white.svg` (thème sombre), `powered-by-klipy-gray.svg`. Chaque client en embarque une copie
    (asset Xcode, `web/src/assets/`, drawable Android), libellé d'accessibilité « Propulsé par KLIPY » ;
  - recommandé, non retenu : un filigrane KLIPY sur le GIF envoyé dans la conversation.
- Les aperçus sont lus sur `/gifs/preview/{id}` avec le jeton, comme les médias, et s'animent dans la grille.
- **Toucher un GIF l'envoie aussitôt** et ferme la feuille. La réponse en cours (« Réponse à… ») s'applique au GIF ; le
  texte du champ reste. Pas de légende depuis le sélecteur.
- Envoi : la bulle apparaît tout de suite, en attente, avec l'aperçu. `POST /media` `purpose=gif`, puis
  `POST /conversations/{id}/messages` `kind=image`, avec les mêmes reprises et le même état « échec » qu'une photo.
- Erreurs dans la feuille : « Recherche de GIF indisponible pour le moment » (503, réseau), « Aucun GIF trouvé ».

### Ses propres GIF

Photothèque, fichier, coller et glisser-déposer : un GIF ou un WebP **animé** part tel quel, en `purpose=message`, au
lieu d'être converti en JPEG. S'il dépasse 15 Mo, l'app l'annonce avant l'envoi : « Ce GIF est trop lourd (15 Mo au
plus) ». Une image fixe garde le chemin actuel (conversion JPEG, HEIC compris).

### Affichage

- **Bulle** : un message `image` dont `image.animated` est vrai joue en boucle, sans son ni bouton, avec un badge
  « GIF » dans un coin. La taille de la bulle vient de `image.width` et `image.height`. La vignette JPEG s'affiche le
  temps du téléchargement.
- **Au plus 3 GIF animés à la fois** : ceux qui sont à l'écran, les plus récents d'abord. Les autres montrent leur
  première image jusqu'à ce qu'une place se libère.
- **« Réduire les animations »** (iOS et macOS : `accessibilityReduceMotion` ; web : `prefers-reduced-motion` ;
  Android : échelle d'animation à 0) ne fige pas les GIF : les bulles et le sélecteur les jouent quand même
  (décision du 16 octobre 2026, après essai en prod : un GIF figé ne se reconnaît plus). La limite de 3 reste.
- **Visionneuse** : joue le GIF en boucle, avec le zoom actuel. « Enregistrer » garde le fichier d'origine (GIF ou
  WebP).
- **Liste, citation, notification locale** : « GIF ».
- Moteurs : ImageIO (`CGImageSource`, GIF et WebP) sur iPhone et Mac ; `<img>` sur le web ; Coil (`AnimatedImageDecoder`
  à partir d'Android 9, `GifDecoder` avant) sur Android. Sur Android 8, un WebP animé reste fixe : accepté.

## Vie privée

- Klipy voit le texte cherché et l'adresse du serveur, jamais l'utilisateur. Le GIF envoyé est copié chez nous : il
  suit les règles des photos (accès par l'appartenance à la conversation, suppression avec le message et le compte).
- `web/public/confidentialite.html` : un paragraphe sur la recherche de GIF (ce qui part chez Klipy, ce qui n'y part
  pas) et sur l'absence de filtre de contenu.

## App Store

Sans filtre, la recherche peut montrer du contenu pour adultes. Avant la prochaine soumission :
- refaire le questionnaire de classification d'âge (probablement 17+ ou 18+) ;
- relire la règle 1.2 (contenu venant de tiers), qui rejoint #87 (signaler et bloquer).

Noté dans `docs/app-store/fiche.md`.

## Tests

- **Serveur** :
  - GIF et WebP animés acceptés et gardés tels quels ;
  - fichiers fixes convertis en JPEG ;
  - limites (taille, côté, images, pixels) ;
  - fichier tronqué ou piégé refusé ;
  - vignette = première image ;
  - avatar animé aplati ;
  - `MessageDto.image` (photo, GIF, message supprimé) ;
  - « GIF » dans les pushs ;
  - routes Klipy contre un faux Klipy local : tendances, recherche, pages, cache, 429 → 503, absence de clé, `id`
    inconnu, `purpose=gif`, hôte de fichier refusé ;
  - limite par utilisateur.
- **Contrat** : `contract/fixtures/gif_message.json`, `gif_search.json`, `upload_gif.json`, lus par les tests de chaque
  client.
- **Clients** :
  - tests unitaires : décodage de `image`, aperçu « GIF », recherche différée et annulée, choix de la voie d'envoi
    (animé tel quel, fixe en JPEG) ;
  - un parcours de bout en bout (web e2e, test UI iPhone) qui ouvre le sélecteur et envoie un GIF contre le faux Klipy.
- `docs/fonctionnalites.md` : une ligne « GIF ».
- Contrat écrit (`2026-09-30-server-api.md`) : `POST /media`, `MessageDto.image`, routes `/gifs/*`, `gifs_unavailable`.

## Hors périmètre

GIF dans les réactions ; stickers et clips de Klipy ; GIF récents ou favoris ; avatars animés ; vidéos MP4.

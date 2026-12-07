# Envoi de fichiers, bouton « + » du champ de saisie

Date : 2026-10-14. Statut : décidé sur demande directe (« Allow file uploading. Replace the button image by a
"plus" that allows to either add files or images »), livré sans plan séparé, serveur et quatre clients dans une même PR.

## Objectif

Envoyer n'importe quel fichier (PDF, document, tableur, archive…) dans une conversation, et le récupérer de l'autre côté.
Le bouton photo à gauche du champ de saisie devient un bouton **« + »** qui ouvre un menu : photo (comme avant) ou fichier.

Décisions :

1. Un nouveau type de message `file`, à côté de `image` et `voice`. Une photo choisie par « Photo » reste un message
   `image` (réduite, JPEG). Une image choisie par « Fichier » part en `file`, telle quelle (qualité d'origine).
2. Taille maximale : **25 Mo** (25 000 000 octets). Le serveur garde tout en mémoire le temps d'un envoi ou d'un
   téléchargement, et le quota disque d'alwaysdata est partagé (environ 6 Go libres au 2026-10-06) : on reste prudent.
   Une seule constante par code (`MAX_FILE_BYTES`) pour la changer plus tard.
3. Tous les types sont acceptés. Le serveur ne lit pas le contenu et le sert toujours en pièce jointe
   (`Content-Disposition: attachment`), jamais affiché par le navigateur sur l'origine de l'API.
4. Un fichier choisi attend au-dessus du champ, comme une photo choisie : nom, taille, ✕ pour le retirer. Il part avec
   « Envoyer » ; le texte tapé devient sa légende (modifiable ensuite, comme celle d'une photo).

Hors périmètre v1 : aperçu du contenu dans la bulle (miniature d'un PDF, lecture d'une vidéo), plusieurs fichiers
d'un coup, barre de progression de l'envoi, conservation limitée dans le temps (les fichiers restent, comme les photos).

## Ce que voient les utilisateurs

### Le bouton « + »

À gauche du champ, à la place de l'icône photo, un « + ». Il ouvre un menu :

| Client | Entrées |
|---|---|
| iPhone | « Prendre une photo » (si appareil photo), « Choisir dans la photothèque », « Choisir un fichier » |
| Mac | « Choisir une image… », « Choisir dans la photothèque », « Joindre un fichier… », « Coller l'image » |
| Web | « Photo… », « Fichier… » |
| Android | « Prendre une photo » (si appareil photo), « Choisir dans la photothèque », « Choisir un fichier » |

Libellé d'accessibilité du bouton : « Joindre une photo ou un fichier ». Le bouton reste désactivé pendant la
modification d'un message, comme avant.

Le web et le Mac acceptent aussi un fichier glissé dans la conversation (ou collé, sur le web) : une image part en
photo comme avant, tout autre fichier attend au-dessus du champ comme un fichier choisi.

### Avant l'envoi

- Un fichier de plus de 25 Mo est refusé tout de suite : « Ce fichier est trop gros : 25 Mo au plus. »
- Un fichier vide (0 octet) est refusé : « Ce fichier est vide. »
- Un seul élément attend à la fois : choisir un fichier remplace la photo en attente, et inversement.

### La bulle

Une carte : icône de document, nom du fichier (sur deux lignes au plus, coupé au milieu), puis une ligne
« PDF · 1,2 Mo » (type, taille). La légende, s'il y en a une, s'affiche dessous comme un texte. La bulle a le menu
habituel (répondre, réagir, modifier la légende, supprimer).

Toucher la carte ouvre le fichier :

- iPhone et Mac : téléchargé dans le cache de l'app puis ouvert dans Coup d'œil (Quick Look), d'où on peut
  l'enregistrer ou le partager.
- Web : le navigateur le télécharge sous son nom.
- Android : téléchargé dans le cache de l'app puis ouvert par une app capable de le lire (choix du système) ; sans app
  capable, il est enregistré dans « Téléchargements ».

Pendant le téléchargement, un indicateur d'activité remplace l'icône. En cas d'échec : « Impossible d'ouvrir le fichier. »

### Ailleurs

- Aperçu dans la liste, citation d'une réponse, notification : « 📎 rapport.pdf ».
- `@ia` et le résumé des non-lus : « [fichier rapport.pdf] légende ». L'IA ne lit pas le contenu du fichier.

### Règles d'affichage communes (cas partagés : `contract/cases/files.json`)

Taille, en unités décimales (comme le Finder, iOS et Android), arrondis au plus proche, moitié vers le haut, en
entiers (pas de flottants, pour que les quatre clients donnent le même texte) :

- `n < 1000` : « n o » (« 820 o ») ;
- sinon `ko = (n + 500) / 1000` ; si `ko < 1000` : « ko Ko » (« 1 Ko », « 12 Ko », « 999 Ko ») ;
- sinon `dixièmes = (n + 50 000) / 100 000` ; si `dixièmes < 100` : « 1,2 Mo » (une décimale, virgule) ;
- sinon `mo = (n + 500 000) / 1 000 000` : « 10 Mo », « 25 Mo ».

Ainsi 999 500 octets donnent « 1,0 Mo » et 9 950 000 « 10 Mo ».

Type : ce qui suit le dernier point du nom, en majuscules (« PDF », « DOCX », « GZ » pour `archive.tar.gz`), si
c'est 1 à 5 lettres ou chiffres ASCII et que ce point n'est ni le premier ni le dernier caractère du nom ; sinon
« Fichier » (`notes`, `.bashrc`, `page.webarchive`).

## Serveur

### Envoi du fichier

`POST /media` (multipart, route existante) avec `purpose=file` :

- partie `file` : le fichier, tel quel, entre 1 octet et 25 000 000 ; au-delà `413 media_too_large`, vide
  `400 media_invalid` ;
- partie texte `file_name` (facultative) : le nom affiché ; à défaut, le `filename` de la partie `file`, à défaut
  « fichier ». Le nom est nettoyé : dernier élément d'un chemin (après `/` ou `\`), caractères de contrôle retirés,
  espaces autour retirés, 200 caractères au plus ;
- type : le `Content-Type` de la partie `file` s'il a la forme `type/sous-type` (minuscules, sans paramètres,
  127 caractères au plus), sinon `application/octet-stream`.

Le fichier est stocké sans transformation sous `ab/cd/<uuid>.bin` ; pas de miniature (`thumb_path` = la même clé,
comme un vocal). Réponse `201` : `{"id","width":0,"height":0,"size","mime","duration_ms":null,"file_name"}`. `file_name`
est `null` pour une photo et un vocal.

La limite de corps de la route passe à 26 Mo (25 Mo + l'enveloppe multipart). Les photos gardent leur limite de
20 Mio et les vocaux de 5 Mio, vérifiées une fois le type connu.

### Migration `0015_file_messages.sql` (ajouts seulement)

- `media.file_name TEXT NULL` : renseigné pour un fichier, et seulement pour lui ;
- contrainte `messages.kind` étendue à `'file'` ;
- fonction SQL `message_file(kind, media_id)` qui construit l'objet `file` de `MessageDto`, comme `message_voice`.

Un serveur revenu en arrière ignore la colonne et la fonction ; les apps qui ne connaissent pas `file` affichent une
bulle vide (ou la légende), comme les vocaux avant leur mise à jour.

### Message

`POST /conversations/{id}/messages` avec `kind = "file"` : `media_id` obligatoire, un fichier (`purpose=file`) envoyé
par l'auteur ; `body` = légende facultative (4 000 caractères au plus), modifiable par `PATCH` comme celle d'une photo.
Sinon `400 bad_request`. Une photo ou un vocal ne peut pas servir de fichier, et un fichier ne peut servir ni de photo,
ni d'avatar, ni de vocal.

`MessageDto` gagne `file` :

```json
"file": { "name": "rapport.pdf", "size": 1234567, "mime": "application/pdf" }
```

`null` pour les autres types et pour un fichier supprimé. Un serveur plus ancien n'envoie pas la clé (lue `null`).

### Téléchargement

`GET /media/{id}` (et `/thumb`, qui sert le même fichier) : mêmes droits que pour une photo (le fichier est joint à un
message d'une conversation dont on est membre, ou on l'a envoyé). En plus des en-têtes habituels (`nosniff`,
`Content-Security-Policy: sandbox`, `Range`), un fichier porte
`Content-Disposition: attachment; filename="<nom ASCII>"; filename*=UTF-8''<nom encodé>`.

### Le reste

- Notification : « 📎 rapport.pdf » (180 caractères au plus, comme un texte).
- Contexte de l'IA : « [fichier rapport.pdf] légende ».
- Une légende de fichier ne déclenche pas `@ia`, comme celle d'une photo ; un `@nom` y compte pour la notification
  (il passe la sourdine), comme dans une légende de photo.
- Suppression du message : `media_id` remis à `null` (règle existante), donc `file: null`. Suppression du compte :
  les fichiers envoyés et jamais joints sont effacés avec les photos (requête existante, sans changement).

## Clients

Tous : bouton « + » et son menu, fichier en attente au-dessus du champ, envoi par la file d'envoi existante (relance
hors ligne, `client_id`), bulle fichier, ouverture, aperçu « 📎 nom », règles de `contract/cases/files.json` testées.
Base locale (iPhone, Mac, Android) : colonnes du fichier ajoutées par une migration, curseur de synchronisation remis
à zéro pour relire les messages déjà reçus (comme pour les vocaux).

- **iPhone et Mac** (`ios/`) : `fileImporter` (tous types) ; le fichier est copié dans le conteneur de l'app avant
  d'entrer dans la file d'envoi (l'accès au fichier d'origine ne dure pas) ; ouverture par `quickLookPreview`.
- **Web** (`web/`) : un second `<input type="file">` sans filtre ; téléchargement par un lien `download` vers
  `/media/{id}` (le cookie de session suffit).
- **Android** (`android/`) : `ActivityResultContracts.OpenDocument` (`*/*`) ; copie dans le stockage de l'app avant
  l'envoi ; ouverture par `ACTION_VIEW` via un `FileProvider`.

## Tests

- Serveur : envoi d'un fichier (nom, type, taille, nom nettoyé, nom par `file_name` ou par `filename`), fichier vide,
  trop gros (413), message `file` (média d'un autre refusé, photo refusée comme fichier, fichier refusé comme photo et
  comme avatar), légende modifiable, `Content-Disposition`, suppression, notification, contexte de l'IA, contrat.
- Clients : décodage de `file`, cas partagés `files.json`, aperçu, et chacun ses tests habituels (Vitest et
  Playwright pour le web, JVM pour Android, `swift test` pour BijeKit).

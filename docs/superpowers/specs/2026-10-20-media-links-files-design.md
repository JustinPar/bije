# Médias, liens et fichiers d'une conversation ; enregistrer les photos

Date : 2026-10-20. Statut : décidé sur demande directe, livré sans plan séparé, serveur et quatre clients dans une même
PR. Demande :

> Quand on va dans les settings d'un chat, on devrait pouvoir voir 3 onglets avec medias / liens / fichiers. On doit
> pouvoir les sélectionner et les enregistrer. Si ça a déjà été enregistré ce serait pas mal qu'il y ait une mini icône
> sur la photo montrant que ça a été déjà downloadé. Trouve aussi un moyen rapide avec un geste pour enregistrer les
> photos (slide vers la gauche) quand elles arrivent dans le chat. Crée un défaut au niveau du user pour par défaut
> que les photos ne s'enregistrent pas automatiquement (un toggle que tu peux enable mais défaut disable). Puis un
> setting pour chaque user sur chaque chat qui peut prendre le dessus. Et quoiqu'il arrive la commande pour
> enregistrer (sauf si default sur cette photo dans cette conv est enregistrement auto).

Suite de « Enregistrer une photo » (#93, plan `docs/superpowers/plans/archive/2026-10-12-save-photos.md`) : le nom du fichier,
les octets enregistrés et l'enregistrement lui-même (Photos, galerie, fenêtre du Mac, téléchargement du navigateur) ne
changent pas.

## Décisions

1. **Une route serveur pour les trois onglets**, `GET /conversations/{id}/shared?tab=media|links|files`. Les apps ne
   gardent qu'une partie de l'historique (50 derniers messages par conversation dans l'instantané, l'iPhone n'a même
   pas de route d'historique) : filtrer en local montrerait une liste fausse. Le plus récent d'abord, page de 50,
   messages supprimés exclus. Médias = messages `image` (photos et GIF) ; Fichiers = messages `file` (les vidéos
   partagées en fichier y sont) ; Liens = messages `text` qui contiennent un lien selon les règles communes
   (`contract/cases/links.json`, code exclu, liens sans `http(s)://` compris).
2. **« Déjà enregistrée » est propre à l'appareil.** Une photo enregistrée sur l'iPhone n'est pas sur le Mac : la
   pastille dit la vérité de l'appareil qu'on tient. Rien côté serveur : une table locale (iPhone, Mac, Android) ou le
   stockage du navigateur (web), par compte, effacée à la déconnexion. Une photo est marquée quand son enregistrement
   réussit (menu, visionneuse, geste, onglet Médias, enregistrement automatique). Le web marque au clic sur le
   téléchargement (le navigateur ne dit pas si on l'a annulé). Un fichier enregistré depuis l'onglet Fichiers est
   marqué aussi.
3. **Glisser vers la gauche une photo reçue l'enregistre.** Le geste était « Qui a lu » sur toutes les bulles. Il le
   reste, sauf sur une photo (ou un GIF) envoyée par quelqu'un d'autre et pas encore enregistrée sur l'appareil : là,
   l'icône dévoilée est la flèche de téléchargement et le geste enregistre. Sur mes propres photos, « Qui a lu » reste
   le plus utile (qui a vu ma photo) ; sur une photo déjà enregistrée, le geste redevient « Qui a lu ». « Qui a lu »
   reste toujours dans le menu. iPhone et Android seulement : le Mac et le web n'ont pas ce geste (#25).
4. **Enregistrement automatique : réglage du compte, désactivé par défaut, et choix par conversation qui prend le
   dessus.** `auto_save_photos` dans `GET/PATCH /settings` ; `PUT /conversations/{id}/auto-save-photos` avec
   `true`, `false` ou `null` (« comme le réglage du compte »). Règle : le choix de la conversation s'il existe, sinon
   celui du compte. Le choix par conversation est **privé** : contrairement à `muted_until`, il n'est pas dans
   `MemberDto` (personne ne doit apprendre que je garde ses photos) ; il revient dans mes réglages
   (`auto_save_photos_overrides`) et voyage par `settings.changed`.
5. **Ce qui s'enregistre tout seul** : une photo (pas un GIF ni un WebP animé) envoyée par quelqu'un d'autre, non
   supprimée, quand l'appareil la reçoit par la synchronisation (pas l'historique d'avant : ni l'instantané d'une
   connexion, ni les pages plus anciennes, ni les onglets), si la règle dit oui et qu'elle n'est pas déjà enregistrée
   sur l'appareil. Une app restée fermée une semaine enregistre en revenant les photos reçues entre-temps.
6. **Seuls les téléphones enregistrent tout seuls** (iPhone : Photos ; Android : galerie, `Pictures/Bije`). Sur le
   Mac, remplir la photothèque ou un dossier sans rien demander surprendrait (et ferait doublon avec iCloud) ; un
   navigateur ne peut pas écrire sur le disque sans demander. Les deux réglages ne s'affichent donc que sur iPhone et
   Android ; ils restent ceux du compte (un deuxième téléphone suit les mêmes).
7. **La commande « Enregistrer » est toujours là, sauf sur une photo déjà enregistrée sur l'appareil** (ce qui couvre
   la photo enregistrée automatiquement). C'est la lecture retenue du « sauf si … enregistrement auto » : on cache la
   commande quand la photo est réellement enregistrée, pas seulement quand l'enregistrement automatique est actif
   (une photo arrivée avant d'activer le réglage, ou dont l'enregistrement a échoué, garde la commande). Le menu du
   message n'a alors plus « Enregistrer la photo » ; la visionneuse garde son bouton (on peut toujours enregistrer à
   nouveau, par exemple après avoir effacé la photo de la galerie).
8. **Liens : « Copier »** à la place d'« Enregistrer » : un lien ne s'enregistre pas comme un fichier ; la sélection
   copie les adresses, une par ligne.

Hors périmètre : vidéos dans « Médias » (elles restent des fichiers, sans miniature), recherche dans les onglets,
« Afficher dans la conversation » depuis un onglet, compteurs par onglet, enregistrement automatique des fichiers.

## Ce que voient les utilisateurs

### Infos de la conversation

Une ligne **« Médias, liens et fichiers »** (iPhone, Mac, Android : ligne qui ouvre une page ; web : bouton qui ouvre
une sous-page du panneau). La page a trois onglets, **Médias**, **Liens**, **Fichiers**, et charge la suite en
descendant.

- **Médias** : grille carrée de vignettes (`/media/{id}/thumb`), 3 colonnes sur téléphone, 4 sur Mac et web. Badge
  « GIF » en bas à gauche d'un GIF (comme dans la bulle), pastille « déjà enregistrée » en haut à droite. Toucher une
  vignette ouvre la visionneuse habituelle.
- **Liens** : une ligne par message : image de la carte d'aperçu (sinon une icône de lien), titre de la carte (sinon le
  nom du site), adresse du lien, « Auteur · date ». Le lien montré est celui de la carte d'aperçu, sinon le premier
  lien du texte. Toucher ouvre le lien.
- **Fichiers** : une ligne par fichier : icône, nom, « PDF · 1,2 Mo », « Auteur · date », pastille « déjà
  enregistré ». Toucher ouvre le fichier comme dans la bulle (Coup d'œil, app du système, téléchargement du
  navigateur).
- Vide : « Aucun média », « Aucun lien », « Aucun fichier ». Hors ligne ou erreur : message et « Réessayer ».

**Sélection** : bouton « Sélectionner » en haut ; chaque élément touché est coché (coche en bas à droite des
vignettes, case en tête de ligne) ; une barre en bas dit « n sélectionné(s) » et propose **« Enregistrer »** (Médias,
Fichiers) ou **« Copier »** (Liens) ; « Annuler » sort de la sélection.

Enregistrer plusieurs éléments :

| Client | Photos et GIF | Fichiers |
|---|---|---|
| iPhone | bibliothèque Photos, l'un après l'autre (une seule demande de permission) | « Enregistrer dans Fichiers » du système (exporter) |
| Mac | un dossier choisi une fois (`NSOpenPanel`), noms `Bije-AAAA-MM-JJ-HHMMSS.jpg` (suffixe `-2`, `-3` à la même seconde) | même dossier, nom d'origine |
| Android | galerie, `Pictures/Bije` | `Téléchargements` |
| Web | un téléchargement par élément (le navigateur peut demander d'autoriser plusieurs téléchargements) | idem |

Retour : « 3 photos enregistrées » (bandeau sur iPhone, Toast sur Android, texte de la barre sur web et Mac) ; un
échec partiel le dit : « 2 sur 3 enregistrées ».

### La pastille « déjà enregistrée »

Petite flèche de téléchargement blanche dans un rond sombre translucide, en haut à droite de la photo : dans la bulle
(photo et GIF), dans la grille Médias, et à la fin de la ligne d'un fichier dans l'onglet Fichiers. Accessibilité :
« Déjà enregistrée ». Pas de pastille sur la visionneuse.

### Le geste (iPhone, Android)

Comme « Répondre » et « Qui a lu » (mêmes seuils, même retour haptique) : en glissant vers la gauche une photo reçue
pas encore enregistrée, la flèche de téléchargement apparaît à droite ; relâcher au-delà du seuil enregistre (bandeau
ou Toast « Photo enregistrée », puis la pastille). Action d'accessibilité « Enregistrer la photo » sur la bulle.

### Réglages (iPhone, Android)

- Réglages → **« Enregistrer les photos reçues »**, interrupteur désactivé par défaut. Aide : « Les photos que les
  autres t'envoient vont dans Photos (la galerie sur Android) dès qu'elles arrivent. Pas les GIF. Chaque conversation
  peut faire autrement, dans ses infos. »
- Infos de la conversation → **« Enregistrer les photos reçues »** : « Par défaut (Non) » ou « Par défaut (Oui) »
  selon le compte, « Toujours », « Jamais ».
- iPhone : activer l'un ou l'autre demande la permission d'ajouter à Photos ; refusée, le réglage reste (il vaut pour
  le compte) et l'app dit « Autorise Bije à ajouter des photos dans Réglages. ». L'enregistrement automatique ne
  demande jamais la permission lui-même : sans elle, il ne fait rien.
- Android 9 et avant : même chose avec la permission de stockage.

## Règles communes (testées dans chaque client)

Cas partagés : `contract/cases/save_photos.json`.

- `auto_save` : le choix de la conversation, sinon celui du compte ; puis message `image`, non supprimé, avec média,
  pas animé (`image` absent = photo), pas de moi, pas déjà enregistré.
- `save_offer.menu` : message `image`, non supprimé, avec média, pas déjà enregistré.
- `save_offer.swipe_left` : `save` quand le menu l'offre et que la photo n'est pas de moi, sinon `readers`
  (« Qui a lu », pour un message qui l'accepte déjà).

## API (ajouts)

- `SettingsDto.auto_save_photos: bool` (défaut `false`) et `SettingsDto.auto_save_photos_overrides:
  [{conversation_id, auto_save_photos}]` ; `PATCH /settings` accepte `auto_save_photos`.
- `PUT /conversations/{id}/auto-save-photos` `{"auto_save_photos": bool|null}` → 204, `settings.changed` privé si le
  choix change. Quitter la conversation l'oublie ; supprimer son compte remet tout par défaut.
- `GET /conversations/{id}/shared?tab=media|links|files&before=<seq>&limit=<n>` → `{"messages":[MessageDto], "next_before": int|null}`,
  le plus récent d'abord. Les apps continuent avec `next_before` (null : rien de plus ancien), pas avec le nombre de
  messages : une page de Liens lit au plus quelques milliers de messages et peut revenir courte, voire vide.

Détail : `docs/superpowers/research/2026-09-30-server-api.md`. Migration `0030_auto_save_photos.sql`. Exemples :
`contract/fixtures/settings.json`, `contract/fixtures/shared_page.json`.

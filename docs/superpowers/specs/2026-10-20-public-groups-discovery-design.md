# Trouver les groupes publics : bouton, pastille et activité

Suite de `2026-10-14-public-groups-design.md` (#15). Demande du 2026-10-20 : « Ce n'est pas intuitif pour rejoindre
des canaux publics. Ajoute un bouton à côté de la création d'un canal. Avec une petite pastille de couleur quand il
y a des nouveaux canaux depuis la dernière fois que l'utilisateur est venu consulter ça. Donne une estimation aussi
avec le nombre moyen de messages par mois et la date du dernier message. Idéalement avec un petit graphe d'activité
sur les 2 derniers mois. »

## Constat

Sur iPhone, Mac et Android, la liste des groupes publics ne s'ouvre que depuis « Nouvelle conversation », une ligne
parmi d'autres : personne ne la trouve. Le web a un bouton à part, au-dessus de la liste, loin du crayon. Et la liste
ne dit pas si un groupe vit encore : on rejoint à l'aveugle.

## Règles

### Bouton « Groupes publics »

- Sur chaque client, un bouton icône **à côté du bouton « Nouvelle conversation »** (le crayon), dans la même barre :
  pictogramme de groupe de personnes, libellé d'accessibilité et info-bulle « Groupes publics ». Il ouvre la liste des
  groupes publics, comme avant.
- Web : il remplace le bouton texte « Groupes publics » au-dessus de la liste (un seul chemin, à la même place que sur
  les autres clients).
- La ligne « Rejoindre un groupe public » de « Nouvelle conversation » reste (second chemin, utile à qui cherche à
  créer un groupe qui existe déjà).

### Pastille des nouveaux groupes

- Un groupe est **nouveau** pour moi si je n'en suis pas membre et qu'il est devenu public (créé public, ou rendu
  public) après ma dernière visite de la liste. Sans visite enregistrée, tout groupe public dont je ne suis pas membre
  est nouveau : la pastille fait découvrir le bouton.
- Une pastille de couleur (rouge, comme une notification) sur le bouton dès qu'au moins un groupe est nouveau. Pas de
  nombre : c'est une invitation, pas un compteur de non-lus. Les lecteurs d'écran disent « Groupes publics, nouveaux
  groupes ».
- Dans la liste, chaque groupe nouveau porte une étiquette « Nouveau » et passe en tête ; les autres suivent par nom.
- **Visite** : ouvrir la liste, une fois qu'elle s'est chargée, enregistre la visite sur le serveur (même compte
  sur tous les appareils). La pastille s'éteint aussitôt ; les étiquettes « Nouveau » restent affichées jusqu'à la
  fermeture de la liste, puis disparaissent à la visite suivante. Une liste qui ne se charge pas n'enregistre rien.
- **Mise à jour** : chaque client lit l'état de la pastille au démarrage, puis à chaque événement
  `public_groups.changed` : un groupe devient public ou privé (pour tout le monde), ou ma visite est enregistrée
  depuis un autre de mes appareils (pour moi seul). Pas de push.
- Serveur trop ancien (pas de `is_new`) : jamais de pastille ni d'étiquette ; l'enregistrement de la visite échoue
  en silence.

### Activité de chaque groupe

Calculée par le serveur à chaque lecture de la liste, sur les messages visibles : ni lignes `system` (« X a rejoint
la conversation »…), ni messages supprimés. Les messages de l'IA comptent : ils font vivre le groupe.

- **Graphe** : nombre de messages de chacune des 8 dernières semaines (environ 2 mois), la plus ancienne d'abord ; la
  dernière semaine finit maintenant. Des barres verticales, hauteur proportionnelle au maximum des 8 ; une semaine non
  vide garde au moins 15 % de la hauteur, pour qu'un message isolé se voie à côté d'une semaine à 100 ; une semaine
  vide est un trait au ras de la ligne de base. Le graphe est décoratif pour les lecteurs d'écran (le texte dit
  l'essentiel).
- **Messages par mois** : total des 8 semaines ramené à 30 jours, arrondi. Un groupe plus jeune que 8 semaines est
  divisé par son âge (au moins 7 jours, pour qu'un groupe d'un jour avec 3 messages n'en annonce pas 90). Un seul
  message en 8 semaines donne donc 1.
- **Dernier message** : date du dernier message visible, quel que soit son âge.

Textes, identiques sur chaque client (cas de test partagés : `contract/cases/public_groups.json`) :

- Activité : « ≈ 1 message par mois », « ≈ 12 messages par mois » ; « Aucun message depuis 2 mois » quand il y a un
  dernier message mais rien sur les 8 semaines ; « Aucun message pour l'instant » sans aucun message (et sans graphe).
- Dernier message, au fuseau de l'appareil, par jour calendaire : « dernier message aujourd'hui », « … hier »,
  « … il y a 3 jours » (2 à 6 jours), puis « … le 3 juillet », et « … le 3 juillet 2025 » une autre année. Noms des
  mois écrits en toutes lettres, en français.

Une ligne de la liste :

```
[photo]  Voisins  [Nouveau]                          [Rejoindre]
         Entraide et apéros de l'immeuble
         12 membres · dernier message hier
         ▁▃▂▅▇▄▆▅  ≈ 30 messages par mois
```

## API (ajouts seulement)

- Migration `0028_public_groups_discovery.sql` : index `messages (conversation_id, created_at)` pour l'activité, `conversations.public_since` (quand le groupe est devenu public,
  NULL s'il est privé ; les groupes déjà publics prennent leur date de création) et `users.public_groups_seen_at`
  (dernière visite, NULL sinon).
- `PublicConversationDto` gagne `is_new: bool`, `last_message_at: ts|null`, `messages_per_month: int` et
  `activity: [int]` (8 nombres).
- `GET /conversations/public` : les groupes nouveaux d'abord, puis par nom (avant : par nom seulement).
- `GET /conversations/public` renvoie aussi `listed_at`, l'heure à laquelle la liste a été lue.
- `PUT /conversations/public/seen`, corps facultatif `{"listed_at": …}` (celui de la liste vue) → 204 : enregistre ma
  visite à cette heure-là, pas à l'heure de l'appel. Un groupe devenu public entre la lecture de la liste et
  l'enregistrement de la visite n'était pas dans la liste vue : il reste nouveau et garde la pastille. Sans corps :
  maintenant (comme avant). Une heure future compte pour maintenant ; la visite ne recule jamais. Si la visite a
  rendu un groupe non nouveau, événement `public_groups.changed` pour moi seul (mes autres appareils éteignent la
  pastille).
- Événement `public_groups.changed`, charge `{}` : pour tout le monde quand un groupe est créé public ou change de
  visibilité ; pour moi seul après une visite qui éteint la pastille. Un client plus ancien l'ignore.

## Clients

- iPhone et Mac : bouton dans la barre d'outils de la liste, à côté du crayon ; la liste s'ouvre en feuille.
- Android : bouton dans la barre du haut de la liste, à côté du crayon.
- Web : bouton dans l'en-tête de la barre latérale, à côté du crayon.
- L'état de la pastille n'est pas gardé sur l'appareil : il est relu au démarrage (pas de pastille hors ligne).

## Hors périmètre

- Une pastille sur « Rejoindre un groupe public » dans « Nouvelle conversation ».
- Un nombre de groupes nouveaux, une notification push d'un groupe public.
- Activité par jour ou sur plus de 2 mois, membres actifs, aperçu des messages avant d'entrer.

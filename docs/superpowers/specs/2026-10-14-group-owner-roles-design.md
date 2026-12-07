# Groupes : propriétaire, admins et rôle des nouveaux membres

Demande du 2026-10-14, livrée sans issue. Aujourd'hui un groupe a des `admin` et des `member` : le créateur est
admin, les autres membres ; personne ne peut nommer d'admin ; quand le dernier admin part, le plus ancien humain
le devient.

## Besoin

1. Tout membre humain peut devenir admin, nommé par un admin (le propriétaire est admin).
2. Un seul **propriétaire** par groupe, qu'on ne peut jamais retirer.
3. Le propriétaire peut transmettre la propriété à un autre membre.
4. Le propriétaire ne peut pas quitter le groupe sans avoir nommé un autre propriétaire.
5. Un réglage du groupe fixe le rôle des prochaines personnes ajoutées : **admin** (par défaut) ou **membre**.
6. Rattrapage : dans tous les groupes existants, tout le monde devient admin.

## Règles

### Rôles

- Rôles d'un membre : `admin` ou `member`, comme aujourd'hui. Le propriétaire est un admin désigné par
  `conversations.owner_user_id` ; il garde le rôle `admin`. Ainsi une app plus ancienne le voit admin et continue
  de fonctionner.
- **Les IA restent membres** : un compte `bot` n'est jamais admin ni propriétaire (400 `bad_request`).
- **Admins** : ajouter des membres, retirer un membre (sauf le propriétaire), nommer admin, retirer le rôle d'admin
  (sauf au propriétaire, et un admin peut se le retirer à lui-même), modifier le groupe (nom, photo, description,
  consignes de l'IA, réactions rapides, rôle des nouveaux membres). N'importe quel admin peut retirer le rôle d'un
  autre admin : c'est le pendant de la nomination.
- **Propriétaire** : tout ce que fait un admin, plus transmettre la propriété et rendre le groupe public ou privé
  (spec `2026-10-14-public-groups-design.md`, depuis le 2026-10-15). Il ne peut être ni retiré (403 `forbidden`) ni
  rétrogradé (403 `forbidden`).
- **Conversations à deux** : inchangées (deux `member`, pas de propriétaire, pas de réglage).

### Transmettre la propriété

- Le propriétaire choisit un autre membre humain du groupe. Celui-ci devient propriétaire, et admin s'il ne
  l'était pas. L'ancien propriétaire reste admin.
- Ligne `system`, jamais notifiée : « Alice a transmis la propriété du groupe à Bob ».

### Quitter le groupe

- Le propriétaire ne peut quitter le groupe tant qu'un autre humain y est (403 `forbidden`) : il transmet d'abord
  la propriété. Les apps enchaînent les deux : « Quitter le groupe » ouvre le choix du nouveau propriétaire, puis
  transmet et quitte.
- Seul humain restant : il quitte librement, le groupe n'a plus de propriétaire (il ne reste que des IA).
- **Suppression du compte du propriétaire** : elle ne peut pas être bloquée. La propriété passe d'elle-même à l'admin
  humain le plus ancien, à défaut au membre humain le plus ancien (qui devient admin). Ligne `system` : « Bob est
  maintenant propriétaire du groupe ».

### Nommer ou retirer un admin

- Lignes `system`, jamais notifiées : « Alice a nommé Bob admin », « Alice a retiré le rôle d'admin à Bob »,
  « Alice n'est plus admin » (quand elle se le retire). Aucun changement effectif : rien n'est posté.

### Rôle des nouveaux membres

- Réglage du groupe `new_member_role` : `admin` (par défaut) ou `member`. Modifiable par les admins, visible par
  les membres dans Infos.
- Il s'applique aux personnes ajoutées ensuite, y compris à la création du groupe (le groupe naît avec `admin`).
  Le créateur est propriétaire. Les IA ajoutées restent membres.
- Changer le réglage ne touche pas les membres déjà présents et ne poste aucune ligne.

### Rattrapage (migration `0012_group_owner.sql`)

1. Propriétaire de chaque groupe : l'admin humain le plus ancien (en pratique le créateur, ou le membre promu à son
   départ), à défaut le membre humain le plus ancien. Groupe sans humain : pas de propriétaire.
2. Tous les membres humains des groupes deviennent admin. Les IA restent membres.
3. `new_member_role = 'admin'` pour tous les groupes.

Aucune ligne `system` n'est postée par le rattrapage.

## API (ajouts seulement)

- `ConversationDto` gagne :
  - `owner_user_id: uuid|null` : le propriétaire ; `null` pour une conversation à deux ou un groupe sans humain ;
  - `new_member_role: "admin"|"member"|null` : `null` pour une conversation à deux.
  Un serveur plus ancien omet les deux : les apps lisent `null` et gardent l'ancien comportement (pas de badge
  propriétaire, pas de réglage, départ libre).
- `PATCH /conversations/{id}` accepte `new_member_role` (`"admin"` ou `"member"`, sinon 400). Admins.
- `PATCH /conversations/{id}/members/{user_id}` `{"role": "admin"|"member"}` → 204. Admins. Cible : membre humain
  (404 `not_found` sinon membre, 400 pour une IA), pas le propriétaire (403 `forbidden`). Émet `member.updated` et
  la ligne `system` ; même rôle : 204 sans rien.
- `PUT /conversations/{id}/owner` `{"user_id": uuid}` → 204. Propriétaire seulement (403 `forbidden`). Cible :
  autre membre humain (404 `not_found`, 400 pour une IA ; soi-même : 204 sans rien). Émet `member.updated` si la
  cible devient admin, `conversation.updated` (`owner_user_id`) et la ligne `system`.
- `DELETE /conversations/{id}/members/{user_id}` : 403 `forbidden` pour retirer le propriétaire, ou pour le
  propriétaire qui part alors qu'un autre humain reste. Le propriétaire qui part seul humain : `conversation.updated`
  avec `owner_user_id: null`. La règle « le plus ancien humain devient admin quand il n'y a plus d'admin » devient la
  succession du propriétaire (suppression de compte).
- `POST /conversations` (groupe) et `POST /conversations/{id}/members` : les humains reçoivent `new_member_role`.
- Contrat écrit (`docs/superpowers/research/2026-09-30-server-api.md`) et exemples (`contract/fixtures/`) à jour.

## Clients

- **iPhone, Mac, Android** :
  - Infos du groupe : badge « Propriétaire » ou « Admin » à côté du nom.
  - Sur un membre (admin connecté) : « Nommer admin », « Retirer le rôle d'admin », « Retirer du groupe » ; sur le
    propriétaire, aucune de ces actions. Propriétaire connecté : « Nommer propriétaire », avec confirmation
    (« Bob deviendra propriétaire du groupe. Tu resteras admin. »).
  - Réglage « Rôle des nouveaux membres » (Admin / Membre) pour les admins, affiché aux autres. Caché si le serveur
    ne l'envoie pas.
  - « Quitter le groupe » du propriétaire avec d'autres humains : choix du nouveau propriétaire parmi eux, puis
    transmission et départ.
- **Web** : le panneau « Infos du groupe » (jusqu'ici description et consignes seulement) gagne la section
  « Membres » : badges, menu ⋯ (ou clic droit) avec les mêmes actions que les apps, retrait d'un membre,
  réglage « Rôle des nouveaux membres » (liste déroulante), « Quitter le groupe » avec le choix du nouveau
  propriétaire. Ajouter un membre, renommer et la photo restent dans le rattrapage web, #70.

## Hors périmètre

- Plusieurs propriétaires.
- Rôles plus fins (modérateur, droits par action).
- Liens d'invitation propres à un groupe.

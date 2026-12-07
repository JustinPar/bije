# Groupes publics, groupes privés et messages directs

Issue : #15 (« Conversations publiques à rejoindre »). Demande du 2026-10-14 : des fonctions façon Slack, avec
canaux publics, canaux privés et messages directs, et le type de chaque conversation visible dans la liste.

## Besoin

1. Trois sortes de conversations, comme sur Slack :
   - **message direct** : à deux, ce qui existe (`kind = direct`) ;
   - **groupe privé** : on y entre seulement si un admin nous ajoute, ce qui existe (`kind = group`) ;
   - **groupe public** : tout le monde sur le serveur le voit dans une liste et peut le rejoindre seul.
2. Dans la liste des conversations, on voit d'un coup d'œil de quelle sorte est chacune.

## Vocabulaire

L'app parle déjà de « groupe » partout (Infos du groupe, photo de groupe, description du groupe). On garde ce mot
plutôt que « canal » : **groupe public**, **groupe privé**, **message direct**. L'esprit Slack passe par les
pictogrammes : un cadenas devant un groupe privé (le `#` devant un groupe public a été retiré le 2026-10-18).

## Règles

- **Visibilité** : `private` (défaut) ou `public`. Seuls les groupes peuvent être publics ; un message direct est
  toujours `private`. Les groupes qui existent déjà restent privés.
- **Création** : qui crée un groupe choisit sa visibilité (privé par défaut). Un groupe public peut être créé sans
  autre membre : les autres le rejoindront.
- **Changement** : seul le **propriétaire** du groupe (spec `2026-10-14-group-owner-roles-design.md`) le passe de
  privé à public et inversement (demande du 2026-10-15 ; avant, tout admin le pouvait). Un admin qui n'est pas
  propriétaire voit la visibilité sans pouvoir la changer, comme un membre ; l'aide ajoute « Seul le propriétaire du
  groupe peut changer sa visibilité. ». Chaque changement effectif poste une ligne `system`, jamais notifiée :
  « Alice a rendu le groupe public » / « Alice a rendu le groupe privé ». Un enregistrement sans changement ne poste
  rien. Les membres restent quand un groupe redevient privé.
- **Liste des groupes publics** : tout utilisateur connecté voit tous les groupes publics du serveur, par nom :
  titre, photo, description, nombre de membres (humains) et s'il en est déjà membre. Il ne voit ni les messages
  ni la liste des membres avant d'entrer.
- **Rejoindre** : n'importe qui rejoint un groupe public, avec le « Rôle des nouveaux membres » du groupe
  (spec `2026-10-14-group-owner-roles-design.md`). Mêmes effets qu'un ajout par un admin :
  ligne « X a rejoint la conversation », rien de non lu pour le nouveau, les 50 derniers messages arrivent avec la
  conversation. Déjà membre : rien ne se passe. Un groupe privé, un message direct ou un id inconnu répondent
  404, pour ne rien révéler.
- **Groupe sans propriétaire** : un groupe public dont tous les humains sont partis n'a plus de propriétaire ; qui
  le rejoint en devient propriétaire et admin (la règle de succession des rôles), sinon personne ne pourrait plus le
  gérer. Deux arrivées simultanées ne font qu'un propriétaire.
- **Historique** : on lit tout l'historique en entrant. Rendre public un groupe privé expose donc son passé ; le
  texte d'aide de la visibilité le dit.
- **Ajouter quelqu'un** reste réservé aux admins, public ou pas. **Quitter** ne change pas.
- **Photo** : la photo d'un groupe public est visible de tous (elle s'affiche dans la liste à rejoindre).
- **IA, push, sourdine, dossiers, stats** : rien ne change. Le résumé, `@ia` et les notifications ne concernent
  que les membres.

## API (ajouts seulement)

- Migration additive `0014_group_visibility.sql` : colonne `conversations.visibility`
  (`'private'` par défaut, contrainte : un message direct est privé).
- `ConversationDto` gagne `visibility: "private"|"public"`. Un serveur plus ancien ne l'envoie pas : les clients
  lisent alors `private`.
- `POST /conversations` accepte `visibility` (groupes). Valeur inconnue, ou `public` pour un message direct : 400.
- `PATCH /conversations/{id}` accepte `visibility` (propriétaire du groupe). Un autre admin qui demande un
  changement : 403 `forbidden`, rien de la requête n'est appliqué ; renvoyer la valeur actuelle n'est pas un
  changement et passe.
- `GET /conversations/public` → `{"conversations":[PublicConversationDto]}`, triés par nom.
  `PublicConversationDto` : `{"id","title","avatar_media_id","description","member_count","is_member"}`.
- `POST /conversations/{id}/join` → 200 `ConversationWithMembers` (même forme que la création), y compris quand
  on était déjà membre. 404 `not_found` si ce n'est pas un groupe public.
- `GET /media/{id}` : nouvelle règle d'accès, « photo d'un groupe public ».

## Clients

Liste des conversations, sur chaque client :

- groupe public : rien devant le nom (le `#` des débuts alourdissait la liste, retiré le 2026-10-18) ;
- groupe privé : un cadenas devant le nom ;
- message direct : rien devant le nom, l'avatar de la personne suffit (convention Slack). Les lecteurs d'écran
  disent « groupe public », « groupe privé » ou « message direct ».

Par client :

- **iPhone et Mac** : « Nouvelle conversation » gagne un interrupteur « Groupe public » en mode groupe (avec une
  phrase d'aide) et une ligne « Rejoindre un groupe public » qui ouvre la liste des groupes publics (« Rejoindre »
  ou « Ouvrir » si on est déjà membre). Infos du groupe : la visibilité est affichée, le propriétaire la change.
- **Android** : la même chose dans ses écrans « Nouvelle conversation » et « Infos ».
- **Web** : pictogrammes dans la liste, bouton « Groupes publics » au-dessus de la liste (parcourir et
  rejoindre), et visibilité modifiable par le propriétaire dans le panneau d'infos du groupe. Créer un groupe, public ou
  non, reste dans #70 (le web ne crée pas encore de groupe).
- La liste des groupes publics se charge à l'ouverture, en ligne (elle n'est pas gardée sur l'appareil). Si elle
  ne se charge pas (réseau, ou serveur trop ancien) : « Impossible de charger les groupes publics. » et
  « Réessayer ».
- Un serveur trop ancien ignore `visibility` : l'app le voit à la réponse (pas de `visibility`, ou pas celle
  demandée) et affiche « Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour. »

## Hors périmètre

- Lire un groupe public avant de le rejoindre (aperçu des messages).
- Groupes publics dans la recherche de la liste (#31).
- Messages directs à plusieurs (Slack « group DM ») : un groupe privé en tient lieu.
- Inviter quelqu'un dans un groupe public sans être admin.

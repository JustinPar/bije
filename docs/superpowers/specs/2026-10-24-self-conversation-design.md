# Conversation avec soi-même (« Toi ») et rappels perso

Décidé avec Paul le 2026-10-24 (suite de #285, PR #320). Comme « Toi » sur WhatsApp : une conversation où l'on est seul,
pour se laisser des notes, et où arrivent les rappels de `/rappelperso`.

## Ce que voit l'utilisateur

- Une conversation **« Toi »**, avec sa propre photo, dans la liste comme les autres (non-lus, épingle, silence,
  archivage…).
- On peut y écrire comme ailleurs : textes, photos, fichiers, vocaux, réactions. Pas d'IA (comme toute conversation
  directe), pas de « en train d'écrire », pas de « Qui a lu », pas d'accusés de lecture.
- On l'ouvre depuis **Nouvelle conversation** : une ligne « Toi », sous-titre « Notes et rappels perso », en tête de la
  liste des personnes. Si elle existe déjà, elle s'ouvre.
- `/rappelperso <quand> <texte>` : rien n'apparaît à la définition (inchangé) ; à l'échéance, **Bije App écrit dans
  « Toi »** :

  ```
  ⏰ Rappel : <texte>
  Programmé dans <conversation>
  ```

  La deuxième ligne manque quand le rappel a été programmé dans « Toi ». `<conversation>` est le titre du groupe, ou le
  nom de l'autre personne pour une conversation directe. « Toi » est créée à ce moment si elle n'existait pas.
- La notification est celle d'un message ordinaire (auteur : Bije App), qui ouvre « Toi ». Plus de bandeau
  « rappel » dans l'app ni de notification à part : le message suffit.
- « Mes rappels » (Réglages) est inchangé.

## Serveur

- `POST /conversations` `{"kind":"direct","member_ids":[<moi>]}` crée la conversation avec soi-même (une seule
  ligne de `members`, `direct_key` = `<moi>:<moi>`), ou rend l'existante (200), comme une conversation directe.
  Avant : 400 « cannot start a direct conversation with yourself ».
- Rien de nouveau dans `ConversationDto` : `kind` reste `direct`. Une conversation directe dont l'utilisateur est le
  seul membre est « Toi » (une conversation directe ne se quitte pas, un compte supprimé reste membre : pas d'autre
  cas).
- `/rappelperso` à l'échéance : le serveur trouve ou crée « Toi » de l'auteur, puis Bije App y poste le message
  (`client_id` `remind-<id>`, comme les autres rappels), avec la notification normale. L'événement privé
  `reminder.fired` n'est plus émis (ajouté par #320, jamais sorti : les apps ignorent un événement absent).
- Rien d'autre ne change : une conversation directe n'a ni IA, ni admins, ni réglages de groupe.

## Apps (iPhone, Mac, web, Android)

- Titre « Toi » et avatar de l'utilisateur pour une conversation directe sans autre membre (liste, en-tête,
  recherche, feuille de partage, choix de conversation des Bijoux et du transfert).
- Ligne « Toi » en tête de Nouvelle conversation (`POST /conversations` avec son propre id).
- En-tête de « Toi » : pas de présence, pas de « en train d'écrire ».
- Le bandeau « rappel » (`reminder.fired`) disparaît.
- Une app d'avant affiche « Conversation » avec l'avatar par défaut : lisible, sans plantage.

## Cas de test

- Serveur : création et reprise de « Toi », un seul membre ; `/rappelperso` poste dans « Toi » (créée au besoin) avec
  la ligne « Programmé dans … », sans rien dans la conversation d'origine.
- Apps : titre et avatar de « Toi » (logique pure, testée), ligne de Nouvelle conversation.

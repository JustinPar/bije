# Marquer une conversation comme non lue

Date : 2026-10-14. Statut : décidé sur demande directe (« Quand on slide vers la droite une conversation (sur la home
avec toutes les conv), permet de marquer comme non lu, comme sur WhatsApp »), livré sans plan séparé, serveur et
quatre clients dans une même PR.

## Objectif

Comme sur WhatsApp : dans la liste des conversations, glisser une conversation vers la droite propose « Non lu ».
Elle reste alors signalée comme non lue (une pastille sans chiffre) jusqu'à ce qu'on l'ouvre. Sur une conversation
qui a des messages non lus, le même geste propose « Lu ».

## Décisions

1. **Une marque à part, pas un recul de la position de lecture.** Reculer `last_read_seq` aurait été plus court
   (les clients savent déjà afficher « 1 non lu »), mais les autres membres verraient leurs messages repasser de « lu »
   à « non lu » (accusés de lecture). WhatsApp ne le fait pas. On ajoute donc `members.marked_unread` (booléen),
   à moi seul ; `last_read_seq` ne bouge pas.
2. **Effacée par toute lecture.** Chaque `PUT /conversations/{id}/read` efface la marque, même quand la position ne
   bouge pas. Aucune route pour l'effacer sans lire : « Lu » envoie `PUT …/read` jusqu'au dernier message.
3. **Ouvrir la conversation efface la marque**, selon la règle de lecture habituelle (descendu au dernier message).
   Seule compte la marque présente **à l'ouverture** : une marque posée pendant que la conversation est affichée
   (depuis la liste du Mac ou du web, ou depuis un autre appareil) reste jusqu'à la prochaine ouverture, ou jusqu'à ce
   qu'un nouveau message y soit lu. Sans cela, le Mac laissé ouvert sur une conversation effacerait aussitôt la marque
   posée depuis l'iPhone.
4. **Pastille de l'app : 1 par conversation marquée** sans rien à lire, comme WhatsApp ; jamais en plus de ses
   messages non lus. Même règle au serveur (push) et dans les clients qui calculent un total.
5. **Conversation sans message** : l'iPhone et le Mac n'y proposent pas « Non lu » (l'écran n'efface la marque qu'en
   affichant un dernier message) ; le web et Android le proposent et effacent la marque à l'ouverture avec `seq` 0.
6. Comme `muted_until`, la marque voyage dans `MemberDto`, donc chez tous les membres ; aucun client ne l'affiche pour
   les autres. Acceptable : c'est un réglage personnel sans contenu.

## Ce que voient les utilisateurs

| Client | Geste ou menu | Affichage |
|---|---|---|
| iPhone | glisser vers la droite : « Non lu » ou « Lu » ; aussi dans le menu d'un appui long | pastille sans chiffre, heure en couleur |
| Mac | menu contextuel : « Marquer comme non lu » ou « Marquer comme lu » (glisser à deux doigts aussi) | idem |
| Web | clic droit sur la ligne, ou bouton « ⋯ » au survol (pas de geste sur ordinateur) | idem, compte dans le titre de l'onglet |
| Android | glisser vers la droite : « Non lu » ou « Lu » ; aussi dans le menu de l'appui long et en action TalkBack | idem |

## API (ajouts)

- `MemberDto.marked_unread: bool` (absent d'un serveur plus ancien : faux).
- `PUT /conversations/{id}/unread`, sans corps, 204 ; `member.updated` seulement si la marque change.
- `PUT /conversations/{id}/read` efface aussi la marque (`member.updated`, après `read.updated` quand les deux ont lieu).
- Pastille : somme des `last_seq - last_read_seq`, plus 1 par conversation marquée sans rien à lire.

Détail : `docs/superpowers/research/2026-09-30-server-api.md`. Migration `0017_marked_unread.sql`.

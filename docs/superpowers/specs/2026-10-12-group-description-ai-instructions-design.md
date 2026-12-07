# Description du groupe et consignes de l'IA

Issue : #95. Décisions prises avec Jérémy le 2026-10-12.

## Besoin

Dans un groupe, l'admin renseigne :

1. une **description** (à quoi sert le groupe, règles, contexte) ;
2. des **consignes pour `@ia`** (ton, rôle, sujets à privilégier…), propres au groupe.

## Règles

- **Groupes seulement.** Une conversation à deux n'a ni description ni consignes (400 `bad_request`, comme le renommage).
- **Modification** : admins du groupe (403 `not_admin` sinon). **Lecture** : tous les membres, dans les infos du groupe.
- **Champs facultatifs**, vides par défaut. Le texte est nettoyé des espaces au début et à la fin ; un texte vide (ou `null`) supprime le champ.
- **Longueurs maximales** (comptées en caractères Unicode, comme le titre) : description **500**, consignes **1 000**. Au-delà : 400 `bad_request`, rien n'est appliqué. Les clients affichent un compteur et bloquent l'enregistrement.
  - Calcul : `num_ctx` = 16 384 tokens. Pire cas actuel d'une mention : 40 messages × 1 000 caractères, consignes de base, réponse de 800 tokens, soit ~15 100 tokens à 3 caractères par token. Les 1 500 caractères ajoutés font ~500 tokens et tiennent dans la marge (~1 200). Constantes serveur, ajustables.
- **Annonce** : chaque changement effectif (nouvelle valeur différente de l'ancienne) poste une ligne `system`, jamais notifiée :
  - « Alice a modifié la description du groupe » / « Alice a supprimé la description du groupe » ;
  - « Alice a modifié les consignes de l'IA » / « Alice a supprimé les consignes de l'IA ».
  Un enregistrement sans changement ne poste rien.
- **IA** :
  - réponses de `@ia` : la description et les consignes s'ajoutent **après** les consignes de base du prompt système, sans les remplacer (la règle de longueur reste) ;
  - le **résumé privé des non-lus n'utilise ni l'une ni l'autre** (il reste neutre).

## API (ajouts seulement)

- `ConversationDto` gagne `description: string|null` et `ai_instructions: string|null`.
- `PATCH /conversations/{id}` accepte `description` et `ai_instructions` : absent = inchangé, `null` ou texte vide = supprimé, texte = remplacé.
- Migration additive `0008_group_about.sql`.

## Clients

- **iPhone et Mac** : dans Infos, sections « Description » et « Consignes de l'IA » (groupes). L'admin a une ligne « Modifier la description et les consignes » qui ouvre une feuille avec les deux champs multilignes, leurs compteurs, une phrase d'aide sous chacun et « Enregistrer ». La phrase « @ia les lit avant chaque réponse… » n'apparaît que dans cette feuille, pas dans Infos.
- **Android** : même chose dans l'écran Infos.
- **Web** : le web n'a pas encore d'infos de groupe (#70). On ajoute un **panneau minimal** ouvert en cliquant sur l'en-tête d'un groupe : description et consignes, modifiables par l'admin. Membres, renommage et photo restent dans #70.
- Un serveur trop ancien ignore les champs : l'app le détecte à la réponse et affiche « Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour. »

## Hors périmètre

- Consignes dans les conversations à deux (l'IA n'y participe pas).
- Historique des versions des consignes.
- Consignes appliquées au résumé.

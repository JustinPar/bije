# Menus de saisie : mentions au clavier et émojis « :nom »

Issues : #159 (mentions au clavier, Mac et web), #160 (menu d'émojis, tous les clients).
Modèle : Slack. Pas de plan séparé.

## Règles communes aux deux menus

Le champ de saisie ouvre un menu au-dessus de lui quand on tape un « déclencheur » à la fin du texte : `@` pour une
mention, `:` pour un émoji. Comme pour les mentions aujourd'hui, on regarde la fin du texte (SwiftUI ne donne pas la
position du curseur) : c'est là que l'on tape.

- **Une ligne est toujours sélectionnée** quand le menu est ouvert : la première à l'ouverture et à chaque frappe qui
  change la liste.
- Mac et web : flèche bas et flèche haut déplacent la sélection, en boucle. **Tab** ou **Entrée** complète la ligne
  sélectionnée (Entrée n'envoie pas le message tant que le menu est ouvert ; Maj + Entrée garde son sens). **Échap**
  ferme le menu pour ce déclencheur : il reste fermé jusqu'à un nouveau déclencheur. Survoler une ligne à la souris la
  sélectionne, cliquer la complète.
- iPhone et Android : on touche une ligne. La première ligne est mise en évidence, comme ce que Tab prendrait.
- Une composition en cours (accent, méthode de saisie) garde ses touches, comme aujourd'hui.

## Mentions (#159)

Rien ne change dans la recherche (`MentionComposer`, `mentions.ts`) : seule la sélection au clavier est ajoutée, sur
Mac et web. Sans objet sur iPhone et Android (pas de clavier physique).

Depuis #148, la liste sans lettre tapée montre les personnes, puis une ligne « ✨ IA (n) » qui replie les IA (spec
`2026-10-12-ai-personas-design.md`). Cette ligne est une ligne comme les autres pour la sélection : Tab ou Entrée (ou
un clic) la déplie ou la replie au lieu de compléter, et elle reste sélectionnée. Ids des lignes pour la sélection :
`@<nom>` pour une personne ou une IA, `ia-fold` pour la ligne « IA (n) » (`MentionComposer.rows`, `mentionRows`).
Au-delà de 5 lignes, la liste défile et garde la ligne sélectionnée visible.

## Émojis (#160)

### Déclencheur

Le texte se termine par `:` suivi de la requête. Le `:` est au début du texte ou suit un blanc (espace, saut de
ligne). La requête fait 1 à 30 caractères : le premier est une lettre ou un chiffre (Unicode), les suivants des
lettres, des chiffres, `_`, `+` ou `-`. Donc `:)`, `:-)`, `:+1` et `10:30` restent du texte, et un deuxième `:` ou une
espace ferme le menu. Le menu s'ouvre dans les conversations privées comme dans les groupes, et aussi en modification
d'un message.

### Données

- `emoji.json`, embarqué dans chaque app : une copie par client, toutes identiques, produites par
  `node tools/emoji/build.mjs` depuis `emoji-picker-element-data` (dépendance du web, licence Apache-2.0 ; données
  emojibase et CLDR). Copies : `web/src/lib/logic/emoji.json`, `ios/BijeKit/Sources/BijeKit/Resources/emoji.json`,
  `android/kit/src/main/resources/emoji.json`. Le test du web vérifie que les trois copies sont identiques.
- Une entrée par émoji, dans l'ordre Unicode (l'ordre du fichier), sans les couleurs de peau ni les composants,
  Unicode 15.0 au plus, seulement les émojis qui ont un code Slack (1 870) :
  `{ "e": "😂", "n": ["joy"], "k": ["visage riant aux larmes", "rire", …] }`. `n` : codes Slack (jeu `iamcal`) ;
  `k` : le nom français (premier élément) puis les mots-clés français.

### Recherche et classement

`fold` : minuscules, sans accents (décomposition puis retrait des marques), `œ` → `oe`, `æ` → `ae`. Requête et noms
passent par `fold`. Chaque émoji prend son meilleur score :

| Score | Correspondance |
|---|---|
| 0 | un code égal à la requête |
| 1 | un code qui commence par la requête |
| 2 | un mot d'un code (séparé par `_` ou `-`) qui commence par la requête |
| 3 | le nom français qui commence par la requête |
| 4 | un mot-clé français égal à la requête |
| 5 | un mot du nom ou d'un mot-clé français (séparé par espace, `-`, `'` ou `’`) qui commence par la requête |

Pas de score : l'émoji n'est pas proposé. Tri, dans l'ordre :

1. le score ;
2. le nombre de fois où j'ai choisi cet émoji dans ce menu, décroissant ;
3. les réactions rapides par défaut d'abord (👍 ❤️ 😂 😮 😢 🙏, la liste déjà codée dans chaque client) ;
4. au score 3 seulement, le nom français le plus court d'abord (« feu » 🔥 avant « feuille » 🌿) ;
5. l'ordre du fichier.

Au plus 8 lignes (Mac et web) ; les téléphones en montrent 3, pour garder la conversation visible au-dessus du clavier. Les émojis se comparent sans `U+FE0F` (compteurs, réactions par défaut).

Les choix sont comptés par appareil (`localStorage`, `UserDefaults`, `SharedPreferences`), clé = l'émoji sans
`U+FE0F`, pas sur le serveur. Aucun classement de popularité n'existe dans ces données : on ne l'invente pas.

### Ligne et complétion

Une ligne affiche l'émoji et `:code:`. Le code affiché est le premier code qui atteint le meilleur score de l'émoji
(`:t` montre `:thumbsup:`, pas `:+1:`) ; pour une correspondance en français, le premier code. Choisir remplace
`:requête` par l'émoji (tel que dans le fichier) suivi d'une espace, et compte le choix.

### Cas partagés

`contract/cases/emoji.json`, lu par les tests de chaque client comme `links.json` :

- `queries` : pour un texte, la requête attendue (`null` : pas de menu) ;
- `search` : pour une requête et des compteurs d'usage (`usage`, facultatif), les premiers émojis attendus dans
  l'ordre et le code affiché pour le premier.

Implémentation de référence ayant produit les cas : le script Python d'origine n'est pas gardé ; les règles ci-dessus
font foi.

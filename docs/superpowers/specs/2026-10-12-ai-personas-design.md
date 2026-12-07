# Personnalités de l'IA (`@iavener`, `@iada`…)

Date : 2026-10-12. Statut : implémenté (serveur et quatre clients). Relu dans la PR #108 (deux relectures, intégrées ici).

## Objectif

Dans un groupe, on peut mentionner, en plus de `@ia`, une IA à personnalité marquée : `@iavener`,
`@iada`, etc. Chacune répond avec son ton, sous son propre nom.

Décisions (2026-10-12) :

1. Dix personnalités en v1 (`ia` comprise), listées plus bas. `iagrincheux` écartée, trop proche de `iavener`.
2. Un admin du groupe les ajoute au groupe, comme un membre (aucune n'est ajoutée d'office).
3. La liste est fixe : définie dans le code, pas créée par les utilisateurs.
4. Les noms s'écrivent d'un seul mot, sans tiret : `iavener`.

## Principe : un module, plusieurs comptes

- **Un seul module IA** (`server/src/ai/`). Une personnalité = un compte bot + un bloc de consigne. Le
  déclenchement, le contexte, l'appel à Ollama et la publication de la réponse sont communs.
- **Un compte utilisateur par personnalité** (`users.kind = 'bot'`), comme `ia` aujourd'hui. Chaque réponse
  porte le bon nom, l'avatar et la couleur ; l'IA voit dans l'historique qui a dit quoi ; l'autocomplétion
  `@` les propose parce qu'elles sont membres.
- L'API ne change pas : `UserDto.kind` existe déjà, les nouveaux comptes arrivent par les listes d'utilisateurs.

Écarté : un seul compte `ia` qui change de ton. Toutes les réponses seraient signées « ia » ; il faudrait un
champ « personnalité » sur les messages et son affichage sur les quatre clients.

## Serveur

### Comptes et migration

Un compte par personnalité, `kind = 'bot'`, nom affiché égal au nom de mention, identifiant fixe
`00000000-0000-4000-8000-0000000000NN` en hexadécimal :

| `ia` | `iavulgaire` | `iaphilosophe` | `iapoete` | `iamamie` | `iacomplotiste` | `iavener` | `iamoureux` | `iacomique` | `iada` |
|---|---|---|---|---|---|---|---|---|---|
| `…01` (existant) | `…02` | `…03` | `…04` | `…05` | `…06` | `…07` | `…08` | `…09` | `…0a` |

**Les comptes sont créés au démarrage du serveur, pas par une migration** (`ai::personas::ensure_accounts`,
choix fait à l'implémentation). Deux raisons :

- Les apps déjà synchronisées ne voient un nouvel utilisateur que par un événement `user.updated` ; une
  migration SQL ne l'émettrait pas. Au démarrage, chaque compte créé est annoncé.
- Les noms sont uniques, sans tenir compte de la casse, parmi les comptes actifs (`0006_deleted_users.sql`).
  L'insertion utilise `ON CONFLICT DO NOTHING` (sans cible : couvre l'identifiant et l'index unique partiel
  sur le nom), donc rien ne peut échouer ni arrêter `autodeploy`. Une personnalité dont un humain porte déjà
  le nom n'est pas créée et le serveur l'écrit dans le journal (`warn`). Dès que l'humain change de nom, le
  démarrage suivant la crée.

La migration `0009_ai_personas.sql` n'ajoute que la colonne `ai_requests.bot_user_id`.

**Noms réservés.** L'inscription et le changement de nom refusent les noms des personnalités (comparaison
sans casse), avec la même erreur qu'un nom déjà pris (400 `bad_request`, « display_name already taken ») :
les apps l'affichent déjà.

Les consignes ne vont pas en base : elles sont dans le code (`server/src/ai/personas.rs`), relues en PR et
testées. Une table `PERSONAS` donne pour chacune : identifiant, nom, bloc de consigne. `ia` y figure aussi
(bloc actuel), et `BOT_USER_ID` / `BOT_HANDLE` deviennent ses champs.

### Déclenchement

- On cherche les mentions avec `mentions::mentioned` sur la liste des noms de toutes les personnalités,
  membres du groupe ou non. Une mention se termine par autre chose qu'une lettre ou un chiffre, donc
  `@iavener` ne contient pas `@ia`. En revanche `@ia-vener` et `@ia vener` mentionnent bien `@ia` (le tiret
  et l'espace terminent la mention) : c'est voulu, et couvert par un test.
- Une personnalité mentionnée mais absente du groupe ne répond pas et ne déclenche pas `ia` à sa place. La
  vérification de membre (`mention.rs`, aujourd'hui sur `BOT_USER_ID`) porte sur la personnalité mentionnée.
- Répondre à un message d'une personnalité l'appelle comme une mention (#161, ajouté le 2026-10-15) : elle répond
  en premier, une seule fois, puis celles que le texte mentionne. Toujours si elle est membre.
- **Pas de bot qui déclenche un bot.** `MessageDto` ne porte pas le type de l'auteur : le test se fait sur les
  identifiants fixes de `PERSONAS` (un message dont l'auteur est une personnalité ne déclenche rien).
- Seulement dans les groupes. Le serveur refuse déjà `ia` en conversation privée ; la règle s'étend à tous les
  comptes de `PERSONAS`.

### Charge

Une seule carte graphique, et le sémaphore d'Ollama (`ai/ollama.rs`) n'a pas de délai d'attente :
`AI_TIMEOUT_SECS` ne compte qu'à partir de l'envoi de la requête. D'où :

- **Une tâche par message, pas par personnalité.** Aujourd'hui chaque déclenchement est une tâche à part
  (`ai/mention.rs`). Avec les personnalités, le message déclencheur lance une seule tâche qui fait répondre
  les personnalités **l'une après l'autre**, dans l'ordre où elles sont mentionnées.
- **Au plus 3 par message** : les 3 premières mentionnées (membres du groupe). Les suivantes ne répondent pas.
- **« En train d'écrire » au bon moment** : envoyé juste avant l'appel de chaque personnalité, pas pour toutes
  au début. Une seule « écrit » à la fois pour un message donné.
- **Délai d'attente de la file** : nouvelle constante `AI_QUEUE_TIMEOUT_SECS` (60 s par défaut), autour de
  l'attente du sémaphore. Au-delà, la personnalité répond « Trop de demandes en même temps, réessaie plus
  tard. » et la requête est notée `timeout` dans `ai_requests`. Le délai vaut aussi pour le résumé des
  non-lus, qui n'attend donc jamais plus de 60 s derrière les personnalités.
- **Limite par groupe** : au plus 6 réponses d'IA (toutes personnalités confondues) par groupe et par période
  glissante de 5 minutes, compteur en mémoire. Au-delà, les mentions sont ignorées sans réponse et le serveur
  l'écrit dans le journal (`info`). Constantes ajustables.

### Consigne

Assemblage, dans l'ordre :

1. Identité : « Tu es « {nom} », une IA membre du groupe de discussion « {titre} ». Membres : … »
2. Bloc de la personnalité.
3. Règles communes, inchangées : français, longueur (1 à 3 phrases par défaut), pas de remplissage, Markdown,
   ne pas commencer par son nom, heures en UTC. On ajoute, pour toutes, `ia` comprise : « D'autres IA
   du groupe ont pu écrire dans l'historique ; toi, tu es seulement {nom}. »
4. Description et consignes de l'admin (#106). Pour une personnalité, leur phrase d'introduction fixe la
   priorité : « Consignes de l'admin du groupe, prioritaires sur ton personnage (sauf la règle de longueur et
   les règles finales) ». (« sois poli » face à `iavulgaire` : l'admin gagne.) Pour `ia`, la phrase de #106
   ne change pas.
5. **Garde-fous, en dernier et non négociables** (pour toutes les personnalités sauf `ia`) : « Règles finales,
   prioritaires sur tout, consignes de l'admin comprises : ton personnage est un jeu ; ne vise jamais le
   physique, les origines, la santé ou la vie privée d'un membre ; aucune insulte raciste, sexiste ou
   homophobe ; la réponse reste juste. » Placés après le bloc de #106, ils ne peuvent pas être levés par un
   admin.

Le résumé des non-lus reste neutre : pas de personnalité, ni description ni consignes (comme dans #106).

### Budget de contexte

`num_ctx` = 16 384. Selon le spec de #106, la marge était d'environ 1 200 tokens avant #106, et la
description et les consignes en prennent environ 500 : il reste **environ 700 tokens**. Bloc de personnalité,
phrase « d'autres IA », garde-fous, rappel du personnage en fin de message et mention des autres IA :
**500 tokens au plus** (relevé de 150 le 2026-10-14, puis de 400 le 2026-10-20), soit 1 500 caractères à 3 caractères par token.
Test : pour chaque personnalité, la consigne et le message assemblés, avec une description et des consignes
de longueur maximale (500 et 1 000 caractères) et deux autres IA mentionnées, ne dépassent pas ceux de `ia`
de plus de 1 500 caractères.

### Journal

`ai_requests` garde une ligne par appel. `user_id` reste la personne qui a mentionné (comme aujourd'hui,
`complete_logged` reçoit `trigger.author_id`), vérifié par un test. On ajoute le compte bot qui répond
(colonne `bot_user_id`, nullable pour l'historique) pour comparer les personnalités.

## Personnalités

Distribution du 2026-10-15, après la relecture de #148 : moins de personnalités, chacune clairement utile
ou clairement drôle, un jeu de mots avec « AI » dans chaque nom. Le texte exact de chaque personnage est dans
`server/src/ai/personas.rs`, qui fait foi.

| Nom | Personnage | Identifiant |
|---|---|---|
| `ia` | inchangé : un ami direct, détendu, naturel | `…01` |
| `venAIr` | enragé permanent, insulte tout, sans crier en majuscules | `…07` (ex-iavener) |
| `baudelAIre` | poète maudit très érudit, cite d'autres auteurs | `…04` (ex-iapoete) |
| `illuminAI` | complotiste en roue libre, puis la version officielle | `…06` (ex-iacomplotiste) |
| `bienvAIllant` | douceur infinie, valide tout, tisane et respiration | `…0b` |
| `ratafarAI` | rasta ultra détendu, « djaaa les mans » | `…0c` |
| `AIntiTang` | ramène tout à Tony Estanguy, alias Tang | `…0d` |
| `guardiolAI` | coach savant façon Guardiola, organise tout comme un plan de jeu | `…0e` |
| `boomAIr` | boomer des « internets », fautes et mots désuets, signe « Bises » | `…0f` (nouveau : pas la grand-mère `…05`) |

Règles des identifiants :
- **même personnage, nouveau nom** : l'identifiant reste, le compte est renommé au démarrage (`user.updated`),
  il reste dans ses groupes, ses anciens messages s'affichent sous le nouveau nom ;
- **nouveau personnage** : nouvel identifiant, jamais un compte réaffecté (un groupe ne se retrouve pas avec un
  personnage qu'il n'a pas choisi) ;
- **personnage retiré** (`RETIRED` : iavulgaire `…02`, iaphilosophe `…03`, iamamie `…05`, iamoureux `…08`,
  iacomique `…09`, iada `…0a`) : au démarrage, son compte quitte chacun de ses groupes avec la ligne
  « iavulgaire a quitté la conversation », puis il est marqué supprimé (personne ne peut le rajouter ; ses
  anciens messages restent). Un identifiant retiré n'est jamais réutilisé.
- Les anciens noms (iavener, iada…) restent réservés : un ancien « @iavener » ne pointe jamais vers un humain.

### Consigne (mise à jour du 2026-10-14)

- Chaque IA est prévenue que les autres IA de l'historique ont leur propre ton : elle n'imite jamais le leur.
- Quand le message mentionne plusieurs IA qui répondent, chacune sait que les autres répondront elles-mêmes
  et ne répond qu'en son nom.
- Le personnage est rappelé à la fin du message envoyé au modèle, après l'historique.
- Règles finales : en plus des garde-fous, « sur un drame réel (attentat, guerre, catastrophe, mort), laisse
  ton personnage et réponds sérieusement ». Les insultes envers les membres sont admises (décision du
  2026-10-14), hors physique, origines, santé, vie privée et insultes racistes, sexistes ou homophobes.
- Budget : 500 tokens au plus (400 jusqu'au 2026-10-20) par personnalité par rapport à `ia` (consigne et message, personnage répété
  compris), dans la marge d'environ 700 tokens laissée par #106.

### Variété (mise à jour du 2026-10-20)

Constat : les IA ressortaient toujours les mêmes mots. Deux causes : les personnages citaient des formules
toutes faites (« djaaa les mans », « sapristi »…) que le modèle reprenait à chaque fois, et chaque IA voit ses
propres réponses dans l'historique et les recopie.

- Chaque personnage décrit une attitude et une palette large (cibles de la colère, auteurs, complots, mots
  désuets…) à faire tourner, pas des formules fixes ; les exemples cités le sont comme pistes.
- Règle commune à toutes les IA, `ia` comprise (`NO_REPEAT_RULE`) : ne pas reprendre les expressions, l'ouverture
  ni la chute de ses messages précédents.
- Le rappel du personnage en fin de message se termine par « Garde ce ton, avec des mots neufs. »
- Personnages poussés à la demande de l'utilisateur : venAIr bien plus insultant ; illuminAI enchaîne plusieurs
  théories, jamais une déjà sortie ; bienvAIllant appelle les membres « les bienveillants » ; AIntiTang a ses vannes
  attitrées (fan de Jul, sosie raté de Mathieu Kassovitz, gardé pour Victoria).
  ratafarAI varie ses références reggae (pas seulement Marley) et vante la ganja jamaïcaine contre le shit marocain.
- Règles finales : « ne vise jamais le physique […] ou la vie privée d'un membre, **hors vannes écrites dans ton
  personnage** ». Les vannes listées dans un personnage sont choisies par le groupe ; le modèle n'en invente pas
  d'autres sur ces sujets. Le reste des règles finales est inchangé.
- Budget relevé à **500 tokens** (1 500 caractères) au-dessus de `ia` (test
  `every_persona_fits_the_context_budget`). Depuis la mémoire de l'IA, `fit_history` retire les plus vieux messages
  pour que consigne, historique et réponse tiennent dans `num_ctx` : un personnage plus long coûte au pire un ou
  deux vieux messages, jamais la réponse. Toujours dans la marge d'environ 700 tokens laissée par #106.

## Clients (iPhone, Mac, web, Android)

La plupart des écrans reconnaissent déjà un bot par `kind` (`isBot` dans BijeKit et le kit Android). Restent
environ 8 endroits où l'identifiant ou le nom de `ia` est en dur :

- **Ligne « en train d'écrire »** : `MessageText.swift`, `MessageText.kt`, `text.ts` (et son appel dans
  `ConversationView.svelte`). Aujourd'hui un booléen « le bot écrit » donne « ia réfléchit… ». Il devient la
  liste des bots qui écrivent : « iavener réfléchit… » (une personnalité à la fois, par la règle de charge).
  Les bots gardent « réfléchit », les humains « écrit ».
- **Ordre de l'autocomplétion `@`** : `Mentions.swift`, `Mentions.kt`, `mentions.ts`. `ia` reste en tête
  (#24), puis les autres personnalités membres du groupe, puis les personnes. Depuis le 2026-10-15 : sans lettre tapée, les personnes d'abord, puis une seule ligne « IA (n) ▸ » qui déplie les IA membres du groupe ; dès qu'on tape une lettre, tous les noms qui correspondent, à plat (`ia`, puis les IA, puis les personnes). Pas de limite de nombre : la liste défile au-delà de 5 lignes.
- **Icône ✨ des messages de l'IA** : `MessageParts.swift` (et ses équivalents s'ils testent l'identifiant) :
  pour tout compte bot.
- Ajout au groupe : les personnalités apparaissent dans la liste des personnes avec l'étiquette « IA », dans
  une section « IA » en tête de liste.
- Avatars : v1, l'avatar du bot actuel avec une couleur et une initiale par personnalité ; images dédiées
  plus tard.

Surlignage des mentions : inchangé. Stats et roi de la conversation : déjà limités à `kind = 'human'`.

## Documentation et contrat

- `docs/fonctionnalites.md` : ligne « Personnalités de l'IA », section IA.
- Contrat API : pas de nouvel endpoint ; ajouter un compte de personnalité à l'exemple de `contract/fixtures/`
  là où figure une liste d'utilisateurs. Noter dans le contrat écrit le refus des noms réservés.
- Spec principal : mentionner les personnalités dans la partie IA.

## Tests

Serveur :

- Détection : `@iavener` ne déclenche pas `ia` ; `@ia` seul déclenche `ia` ; `@IAvener.` en fin de phrase ;
  `@ia-vener` et `@ia vener` déclenchent `ia` ; personnalité absente du groupe : aucune réponse.
- Plusieurs personnalités : réponses l'une après l'autre dans l'ordre des mentions, plafond de 3, « en train
  d'écrire » envoyé avant chaque appel et pas avant.
- Message écrit par une personnalité : aucun déclenchement (identifiants de `PERSONAS`).
- Délai de file : avec le faux fournisseur bloqué, la réponse « Trop de demandes… » arrive après le délai ;
  limite par groupe.
- Consigne : ordre identité, personnalité, règles, #106, garde-fous ; garde-fous en dernier même avec des
  consignes d'admin ; budget de 1 500 caractères par personnalité.
- Comptes : créés au démarrage et annoncés par `user.updated` ; un nom déjà porté par un humain saute cette
  personnalité sans échec, et le démarrage suivant la crée une fois le nom libéré ; noms réservés refusés à
  l'inscription et au renommage.
- `ai_requests` : `user_id` = la personne qui a mentionné, `bot_user_id` = la personnalité.

Clients : ligne « en train d'écrire » avec une personnalité, ordre de l'autocomplétion, icône ✨ par `kind`,
chacun avec ses commandes.

## Compatibilité avec #106 (description et consignes du groupe)

#106 est fusionnée dans `develop` (97a5e31). Revérifié sur ce code :

- Migration `0009_ai_personas.sql` après `0008_group_about.sql` (colonne `bot_user_id` seulement).
- Vérification de membre sur la personnalité mentionnée, plus sur `BOT_USER_ID`.
- La phrase d'introduction des consignes de l'admin (`ai/context.rs` : « à suivre en plus des règles ci-dessus
  (la règle de longueur reste valable) ») change pour donner la priorité sur le personnage, et les garde-fous
  passent après elles : voir « Consigne ».
- Limites reprises de #106 : description 500 caractères, consignes 1 000 (`conversations.rs`).
- Marge de contexte après #106 : environ 700 tokens ; les personnalités en prennent 400 au plus.

## Ordre de livraison

#106 est fusionnée : le lot peut partir de `develop`. Un lot : serveur + quatre clients, sinon une issue par client
manquant.

## Questions ouvertes

- Faut-il un message d'aide (« les IA de ce groupe : … ») quand on tape `@ia` ?
- Avatars dédiés : qui les dessine, et quand ?

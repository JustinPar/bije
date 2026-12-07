# Surnom et titre par conversation

Date : 2026-10-21. Issue #261 (idée de Rob dans « Improve Bije », 20/10). Maquette discutée pendant la séance :
https://claude.ai/artifact/V2CMjey7HUhbnpNS6TgPtn (décrite ci-dessous, rien à y relire).

## Pourquoi

Comme sur WhatsApp, chacun veut pouvoir s'appeler autrement dans un groupe (« Le Baron ») et porter un titre
(« Maman d'Albert », « Mec incroyable »). Mais les autres doivent toujours savoir qui est derrière : le vrai nom
reste visible partout où le surnom apparaît.

## Objectifs

- Dans un groupe, chacun peut se donner un **surnom** et un **titre**, deux champs facultatifs et indépendants.
- Partout où une personne est nommée dans cette conversation, on lit le surnom **et** le vrai nom, écrit
  `@Rob` (le « @ » dit « c'est son vrai nom » et c'est aussi ce qu'on tape pour le mentionner).
- Livré sur le serveur, iPhone et Mac, web et Android dans le même lot.

## Hors sujet

- Donner un surnom ou un titre à quelqu'un d'autre (même admin) : chacun ne modifie que les siens.
- Les conversations à deux : leur titre est déjà le vrai nom de l'autre, un surnom n'y apporte rien.
- Une fiche de membre ouverte en touchant un nom : pas maintenant.
- Stocker les mentions : elles restent du texte relu à l'envoi.

## Ce qui serait un échec

- Quelqu'un qui se fait passer pour un autre membre (« Justin » comme surnom alors que Justin est là).
- Un endroit de la conversation où le surnom apparaît sans le vrai nom, ou l'inverse (oubli dans un coin).
- Un nom coupé (« Le Grand Baron de la Ra… ») qui cache le vrai nom.
- Un vieux message dont la mention ne mène plus à personne parce qu'un surnom a changé.

## Règles

- **Où** : groupes seulement. Une conversation à deux répond 400 `bad_request`.
- **Qui** : chaque membre humain, pour lui-même. Les IA n'en ont pas.
- **Surnom** : trimé, 1 à 32 caractères (Unicode), sans `@` ni caractère de contrôle (même règle que le nom
  d'affichage). Vide = pas de surnom. Égal à son propre nom (sans tenir compte des majuscules) = pas de surnom.
- **Titre** : trimé, 1 à 30 caractères, sans caractère de contrôle (le `@` est permis). Vide = pas de titre.
- **Usurpation** : un surnom est refusé (400 `bad_request`, « nickname already taken ») s'il est égal, sans tenir
  compte des majuscules, au vrai nom ou au surnom d'un **autre** membre actuel de la conversation, ou à un nom
  réservé (IA, « Compte supprimé », compte système Bije : mêmes fonctions que pour le nom d'affichage).
  Il l'est aussi s'il **commence** par le vrai nom ou le surnom d'un autre membre suivi d'un caractère qui
  n'est pas une lettre, un chiffre ou `_` (« Justin tu », « Justin! », « Justin. ») : la mention gagne le
  nom le plus long, donc « @Justin tu viens ? » mentionnerait le porteur du surnom au lieu de Justin (et le
  notifierait lui, pas Justin). Règle : `@surnom` ne doit mentionner aucun nom des autres membres, avec la
  règle des mentions. Le contraire reste permis : « Marie » à côté de « Marie Claire » ne prend rien, à
  « @Marie Claire » le nom le plus long gagne. « Justine » ou « Justin.fr » restent libres (pas de limite de
  mot), comme un surnom qui commence par son propre nom. Caractères invisibles refusés : ceux de contrôle,
  U+200B à U+200F, U+202A à U+202E, U+2060 à U+2069, U+2028, U+2029, U+FEFF, U+00AD, U+034F, U+180E, U+3164.
  Si quelqu'un rejoint ensuite avec un vrai nom égal à un surnom existant, ou se renomme ainsi, rien n'est
  refusé : pour les mentions, à longueur égale, le vrai nom l'emporte (voir Mentions).
- **Trace** : changer de surnom poste un message système dans la conversation, auteur = le membre :
  « Rob s'appelle maintenant « Le Baron » ici », et « Rob a retiré son surnom » quand il le retire. Le titre ne
  poste rien. Le texte utilise le vrai nom (le message est figé).
- **Départ** : un membre qui quitte puis revient repart sans surnom ni titre (la ligne de membre est recréée ;
  *choix du constructeur s'il faut l'effacer explicitement*).
- **Résolution à l'affichage** *(choix fait après relecture)* : les clients calculent le nom à l'affichage à
  partir des membres **actuels**. Les anciens messages d'un membre parti s'affichent avec son vrai nom seul.
  Les messages système gardent leur texte figé (vrai nom).
- **Même nom affiché deux fois** *(choix fait après relecture)* : si un vrai nom arrive après coup égal au
  surnom d'un autre, on le tolère, aucune règle d'affichage en plus : le `@vrai nom` à côté du surnom suffit à
  les distinguer.
- **Un seul appel, un seul message** : la route reçoit les deux champs ; seul un changement de surnom poste le
  message système, même si le titre change en même temps.

## Affichage

Règle unique, un seul point de calcul par client (« nom dans cette conversation ») : surnom s'il existe, puis
`@vrai nom` en gris. Sans surnom, rien ne change par rapport à aujourd'hui.

### En-tête des bulles (groupe, premier message d'une série)

Ordre fixe : **surnom** (couleur du membre, comme aujourd'hui), `@vrai nom` (gris, normal), puis le **titre** en
petite étiquette (même style que l'étiquette « IA »). Sans surnom : vrai nom (couleur) puis titre. La ligne passe
à la ligne si elle est trop longue : jamais de troncature. Pire cas : 32 + 40 + 30 caractères.

### Liste des membres (infos de la conversation)

- Ligne d'un autre membre : surnom en première ligne (sinon vrai nom), en dessous en gris `@vrai nom · titre`
  (chaque partie seulement si elle existe ; sans surnom, juste le titre).
- **Sa propre ligne passe en tête** de la liste (nommée comme aujourd'hui sur chaque client), avec en
  dessous son surnom et son titre, ou « Ajouter un surnom ou un titre » quand les deux sont vides. La toucher
  ouvre une feuille (alerte ou petite fenêtre selon la plateforme) « Toi dans « Famille » » avec deux champs,
  Surnom et Titre (indication : « Ex. : Maman d'Albert »), Annuler / Enregistrer. Pas de nouvelle zone dans
  l'écran d'infos.
- Les erreurs du serveur s'affichent dans la feuille (« Ce surnom est déjà pris dans ce groupe. »).

### Ailleurs dans la conversation (texte seul)

Format texte `Le Baron @Rob` (ou `Rob` sans surnom) pour :
- l'auteur d'un message cité (réponse) ;
- « Qui a lu » et la liste des réactions ;
- l'indicateur « … écrit » ;
- l'aperçu du dernier message dans la liste des conversations (`Le Baron @Rob : …`) ;
- les personnes d'un sondage non anonyme ;
- le menu « @ » : surnom en première ligne, `@vrai nom` dessous (voir Mentions).

Le titre n'apparaît que dans l'en-tête des bulles et la liste des membres.

*Choix du constructeur* : d'autres endroits qui nomment un membre dans le contexte d'une conversation
(Bijoux d'une discussion, médias partagés…) suivent la même règle s'ils passent déjà par une fonction commune ;
sinon ils gardent le vrai nom. Ce qui n'est pas lié à une conversation (profil, choix des membres à la
création, titre d'une conversation à deux) garde le vrai nom.

### Notifications (serveur)

Titre de la notification d'un message de groupe : `Le Baron @Rob dans Famille` ; mention :
`Le Baron @Rob te mentionne dans Famille`. Sans surnom, inchangé. APNs, FCM et Web Push.

## Mentions

- Le menu « @ » cherche dans le surnom **et** le vrai nom (« @bar » et « @ro » trouvent Rob), et **écrit
  toujours le vrai nom** (`@Rob`). Le vrai nom est unique et stable : un vieux message reste juste si le surnom
  change, et les apps pas à jour reconnaissent la mention.
- Tolérance : un `@Le Baron` tapé à la main est aussi une mention de Rob, pour les membres de cette
  conversation, au serveur (notification) comme dans les apps (couleur). Il suffit d'ajouter les surnoms des
  membres à la liste des noms passée à la détection existante (`server/src/mentions.rs`, BijeKit `Mentions`,
  `web/src/lib/logic/mentions.ts`, Android `Mentions.kt`) : la plus longue correspondance gagne déjà, les espaces
  sont déjà gérés. À longueur égale, le vrai nom gagne sur un surnom.
- Les surnoms ne déclenchent jamais une IA : l'usurpation l'interdit déjà (noms réservés).

## IA

- `@ia` et les personas voient le surnom : dans l'historique qu'on leur envoie, l'auteur est écrit
  `Le Baron (@Rob)`. *(Format exact : choix du constructeur, tant que les deux noms y sont.)* Le résumé des
  non-lus suit la même règle.
- Agents MCP : `read_messages`, `get_unread` et `search_messages` gardent `author` (vrai nom) et ajoutent
  `author_nickname` quand il existe. *(Si la forme actuelle des sorties MCP rend un autre nom de champ plus
  naturel, choix du constructeur.)*
- La mémoire de l'IA n'est pas touchée.

## Serveur

- Migration `0032_member_nickname.sql` (ajout seulement) : `members.nickname text NULL`, `members.title text NULL`.
- `MemberDto` : deux champs ajoutés, `nickname: string|null` et `title: string|null`. Un serveur plus ancien
  les omet (lus comme null).
- Nouvelle route `PUT /conversations/{id}/nickname`, corps `{"nickname": string|null, "title": string|null}`
  (l'état complet des deux champs ; vide ou null = retiré). Membre du groupe uniquement. 204. Événements :
  `member.updated` (la ligne du membre) ; si le surnom change, le message système (`message.new`, et
  `read.updated` pour l'auteur, comme les autres lignes système) dans la même transaction. Rien ne change :
  204 sans événement. Erreurs : 403 `not_member`, 400 `bad_request` (conversation à deux, longueurs, `@`,
  surnom pris ou réservé).
- Cas de test partagés `contract/cases/nicknames.json` : validation (trim, longueurs, `@`, égal à son propre
  nom, conflits avec un autre membre, noms réservés) et format d'affichage (`Le Baron @Rob`, sans surnom,
  liste des membres avec titre). Serveur et 3 clients les rejouent.
- Contrat (`docs/superpowers/research/2026-09-30-server-api.md`) et fixture `contract/fixtures/` mis à jour.

## Clients

Mêmes règles sur iPhone et Mac (BijeKit + app), web et Android :
- stockage des deux champs du membre (migration GRDB / Room selon le client) et appel de la route ;
- une fonction « nom dans cette conversation » (logique pure, testée avec les cas partagés) utilisée aux
  endroits listés plus haut ;
- détection des mentions avec les surnoms des membres ;
- la feuille d'édition depuis sa ligne de membre.

Docs : `docs/fonctionnalites.md` (une ligne), `docs/notes-de-version.md` (une ligne sous « Prochaine version »).

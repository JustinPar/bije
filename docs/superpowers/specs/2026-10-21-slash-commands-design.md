# Commandes « / »

Date : 2026-10-21. Issue #267 (reprend #260, « /remind », devenu `/rappel`). Décidé en séance avec l'utilisateur.
Suite du 2026-10-23 (#285, #319) : trois commandes de rappel, délais en langage courant à 8 h, commandes n'importe
où dans le message. Voir « Suite (#285, #319) » ; elle remplace ce qui la contredit plus haut.

## Pourquoi

Ajouter de nouvelles actions à Bije facilement. Taper « / » dans le champ de saisie ouvre la liste des commandes,
comme sur Telegram, sur les 4 clients. Seuls les devs ajoutent des commandes.

## Objectifs

- Un cadre commun : la liste des commandes vient du serveur, les apps l'affichent dans le menu du champ de saisie.
- **Commandes serveur** : l'app envoie le texte tel quel, le serveur l'exécute. En ajouter une = une PR serveur,
  sans mise à jour des apps (une app déjà installée les voit et les envoie).
- **Raccourcis vers l'app** : la commande ouvre un écran qui existe déjà (code dans chaque app).
- V1 : `/qui`, `/rappel` (serveur ; `/remind` reste accepté comme alias), `/sondage`, `/bijou` (raccourcis).

## Hors sujet

- Commandes créées par les membres, ou décrites à l'IA.
- Agir sur un message existant (épingler, rappeler un vieux message) : ça passe par le menu du message, pas par « / ».
- « Plus tard » (#52), un envoi programmé sans citation, un lancer de dé : pas maintenant.
- Les commandes envoyées par un agent MCP : son texte part tel quel, sans exécution.

## Ce qui serait un échec

- Une commande qui donne un résultat différent selon l'app (chaque app qui décode `/rappel 2h` à sa façon).
- Un texte normal qui commence par « / » (« /s », un chemin `/etc`) mangé ou refusé.
- Un tirage `/qui` qu'on peut truquer depuis son app.
- Un `/rappel` qui ne revient jamais, ou revient deux fois.

## Le menu « / » (apps)

- S'ouvre quand le champ commence par « / » et qu'aucune espace n'a encore été tapée (`/` seul montre tout,
  `/re` filtre au début du nom, sans tenir compte des majuscules). Même composant que les menus « @ » et « :nom »
  (`SuggestionMenu` sur Apple et web, son équivalent Android).
- Une ligne par commande : `/nom` en gras, l'usage en gris (`<délai ou date> <texte>`), la description dessous.
- Choisir une ligne écrit `/nom ` dans le champ (avec l'espace) et ferme le menu.
- La liste vient de `GET /commands`, chargée au démarrage et gardée en mémoire (et sur disque si c'est simple).
  Les raccourcis que l'app ne sait pas ouvrir sont masqués. Face à un serveur plus ancien (404), le menu ne s'ouvre pas.

## Envoi

- **Raccourci** (`/sondage`, `/bijou`) : à l'envoi, l'app n'envoie rien. Elle ouvre l'écran de création du sondage
  ou du Bijou, avec le texte qui suit la commande déjà rempli (question du sondage, titre du Bijou), et vide le
  champ. Même conversation que le champ de saisie.
- **Commande serveur ou texte inconnu** : l'app envoie le message comme d'habitude (file d'envoi, hors ligne
  compris). Le serveur reconnaît la commande (nom sans tenir compte des majuscules, au tout début du texte, suivie
  d'une espace ou de la fin). Un `/xyz` inconnu est un message normal.
- Erreur d'usage (`/rappel` sans délai valide, `/rappel 2h` sans texte…) : 400 `bad_request`. L'app affiche
  « Commande incomplète : /rappel <délai ou date> <texte> » (l'usage vient de `GET /commands`) et **garde le texte dans le
  champ**. Un message en file d'envoi qui reçoit cette erreur passe en échec, comme les autres 400.
- La modification d'un message n'exécute jamais de commande.
- Les commandes marchent dans les groupes et les conversations à deux.

## `/qui [question]`

Tire au sort un membre humain de la conversation (l'auteur compris ; ni les IA, ni les comptes supprimés). Le
tirage se fait sur le serveur.
- Avec une question (`/qui fait la vaisselle ?`) : le message de l'auteur est enregistré comme
  `Qui fait la vaisselle ?` (« / » retiré, « Qui » avec majuscule), puis le compte système Bije y répond
  (citation) : `🎯 Justin`.
- Sans question (`/qui`) : le message de l'auteur est enregistré comme `Qui ?`, puis Bije y répond de la même façon
  (citation) : `🎯 Justin`. Un seul format pour les apps : la réponse à l'envoi est toujours le message de l'auteur.
- Les noms sont les vrais noms (le surnom par conversation, #261, n'est pas encore fusionné : *choix du
  constructeur* de passer par le nom dans la conversation si #266 est fusionnée avant).

## `/rappel <délai ou date> <texte>`

Reprend la décision de #260 : au moment choisi, le message revient **dans la conversation, cité**, pour tout le
monde (une prédiction qui a mal vieilli, un rendez-vous).
- Délai : un nombre et une unité, avec ou sans espace : `min`, `h`, `j` / `jour(s)`, `sem` / `semaine(s)`, `mois`,
  `an(s)`. Ou `demain` (le lendemain à 9 h, heure de Paris). Entre 1 minute et 5 ans. Exemples dans les cas
  partagés.
- Ou une date, à 9 h (heure de Paris) : `jj/mm/aaaa`, `jj/mm` (jour et mois sur 1 ou 2 chiffres, année sur 4), ou
  `jj <mois> [aaaa]` avec le mois en français, entier ou abrégé, majuscules, accents et point final libres (`10 nov`,
  `10 Nov.`, `3 février 2027`, `15 aout`). Sans année : la prochaine fois que ce jour à 9 h est encore à venir (cette
  année, sinon l'an prochain). Avec une année : une vraie date (pas de 31/02), à venir, à 5 ans au plus.
- Le message de l'auteur est enregistré avec le texte seul (sans `/rappel 2h`). Pas de ligne dans la conversation :
  le message porte l'échéance (`remind_at` du message, pour tous les membres) et chaque app l'affiche sous la bulle,
  comme « via l'IA de … » : `⏰ Reviendra le 22 octobre à 12 h 18`, l'année après le mois quand ce n'est pas l'année
  en cours (`⏰ Reviendra le 22 octobre 2027 à 12 h 18`), à l'heure de l'appareil. La marque disparaît quand le rappel
  part ou que le message est supprimé (`message.updated`).
- À l'échéance, Bije poste une réponse qui cite le message : `⏰ Rappel de Rob, il y a 1 an` (durée lisible :
  minutes, heures, jours, semaines, mois, ans, arrondis vers le bas). Message normal : notifications comprises.
- Un message supprimé avant l'échéance annule le rappel. Un auteur parti du groupe ne l'annule pas (changé le 2026-10-23 : voir « Suite »).
- Au plus 50 rappels en attente par personne (au-delà : 400).
- Exactement une fois : la boucle de fond (toutes les 10 s, pour qu'un délai court ne paraisse pas en retard) marque le rappel comme
  envoyé dans la même transaction que le message. Un serveur arrêté rattrape les rappels en retard au redémarrage.

## Suite (#285, #319) — décidée le 2026-10-23

### Commandes n'importe où (#319)

- Une commande est reconnue au début du texte **ou après une espace ou un retour à la ligne**, et seulement pour un
  nom connu (alias compris) suivi d'une espace ou de la fin. `10/11`, `et/ou`, `/etc/hosts`, `/quiz` restent du texte.
- Les trois commandes de rappel ne sont reconnues **qu'au tout début** du texte ; ailleurs, c'est du texte normal.
- Une seule commande est exécutée par message : la première reconnue. Exception : chaque `/qui` du message tire une
  personne (sans doublon ; s'il y a plus de `/qui` que d'humains, tout le monde est tiré).
- `/qui` en milieu de phrase : le message de l'auteur garde la phrase, chaque `/qui` devenant `qui` (`Qui` en tout
  début). « À /qui de payer ? » → `À qui de payer ?`, réponse `🎯 Justin` ; deux `/qui` → `🎯 Justin, Léa`.
- Raccourcis (`/sondage`, `/bijou`) n'importe où : l'argument est le texte sans la commande (la commande et les
  espaces qui la suivent retirées, ou celles qui la précèdent quand elle est en fin de texte). `/bijou` demande en plus
  au serveur un brouillon (`POST /commands/bijou-draft`) : un jour ou une date repérés dans le texte (ceux des rappels,
  jamais un délai : « 3 ans », « 24h » restent dans le titre) pré-remplissent la date et sortent du titre ; sans heure,
  20 h. Sans réseau, le titre seul.
- Menu « / » : s'ouvre aussi sur un mot qui commence par « / » après une espace, à la position du curseur, comme le
  menu « @ ». En milieu de texte, il ne propose pas les rappels.
- **Écrire une commande comme texte** (décidé le 2026-10-24) : une double barre devant un nom connu, `//sondage`,
  n'est jamais une commande ; le serveur l'envoie avec une seule barre (« tape //sondage pour créer un sondage » →
  `tape /sondage pour créer un sondage`), aussi dans le texte d'un rappel. Même règle de mot que les commandes ;
  `///qui`, `//quiz`, `//exemple.com` restent tels quels. Les apps n'ont rien à faire de plus (`//` n'est ni une
  commande ni un mot du menu) ; leur bulle en attente montre `//` jusqu'à la réponse du serveur. Cas : `escape`.

### Trois rappels (#285)

| Commande | Dans la conversation à la définition | À l'échéance |
|---|---|---|
| `/rappel` (alias `/remind`) | rien, pour personne | Bije poste `⏰ Rappel de Paul : <texte>`, visible de tous, notifications comprises |
| `/rappelperso` | rien, pour personne | l'auteur seul : Bije App écrit `⏰ Rappel : <texte>` dans sa conversation « Toi » (depuis le 2026-10-24, `2026-10-24-self-conversation-design.md`) ; rien dans la conversation d'origine |
| `/rappelatous` | le message de l'auteur, avec `⏰ Reviendra le …` (l'ancien `/rappel`) | Bije cite le message : `⏰ Rappel de Paul, il y a 3 jours` |

- `/rappel` et `/rappelperso` passent par `POST /conversations/{id}/reminders` (l'app y envoie le texte tel quel,
  le serveur l'analyse) : aucun message n'est créé. L'app vide le champ et affiche `⏰ Rappel programmé pour le 27
  octobre à 8 h` (même format que « Reviendra le »). En ligne seulement : hors ligne ou en erreur, le texte reste
  dans le champ avec le message d'erreur.
- Une réponse (citation) tapée avec `/rappel` est reprise : le message de Bije cite le même message.
- `/rappelperso` à l'échéance : un message de Bije App dans « Toi », notifié comme un message (voir
  `2026-10-24-self-conversation-design.md` ; l'événement `reminder.fired` et le bandeau de la première version, jamais
  sortis, sont retirés).
- `/rappelatous` reste le comportement d'avant, par `POST /messages`. Une app d'avant cette suite envoie `/rappel`
  par `POST /messages` : le serveur le traite comme `/rappelatous`. `/rappelperso` est un raccourci (`kind: "app"`) :
  une app d'avant ne le propose pas ; reçu par `POST /messages`, il est refusé (400) plutôt que rendu public.
- **Mes rappels** (réglages) : les rappels en attente de la personne (les trois sortes), échéance, texte,
  conversation, et un bouton pour supprimer. Supprimer un `/rappelatous` retire la marque du message.
- La limite de 50 rappels en attente vaut pour les trois ensemble.
- Un auteur qui quitte la conversation ou supprime son compte annule ses rappels (les trois sortes, relecture de
  Justin) : ils ne partent pas et sortent de « Mes rappels ».
- Tant que des apps d'avant existent, `GET /commands` décrit `/rappel` de façon neutre (« Rappel pour la
  conversation ») : chez elles, la demande reste visible.

### Délais (les trois commandes)

Sans heure précisée, un jour vise **8 h** (heure de Paris) ; les rappels déjà programmés gardent leur heure.

- `2h`, `3 jours`… (avec `dans` facultatif devant) ; `demain` ; `après-demain` (tiret ou espace, accent facultatif).
- `lundi` … `dimanche` (avec `prochain` facultatif) : le prochain, jamais aujourd'hui. `lundi en 8` (ou `en huit`) :
  le même jour une semaine plus tard (vendredi 23 octobre : `lundi` = 26, `lundi en 8` = 2 novembre).
- `semaine pro`, `semaine prochaine` (avec `la` facultatif) : lundi prochain. `ce week-end` (`ce weekend`, `ce we`) :
  samedi ; le samedi même, dimanche ; le dimanche, le samedi suivant. `mois pro`, `mois prochain` (avec `le`
  facultatif) : le 1er du mois suivant.
- `ce soir` : aujourd'hui à 19 h (refusé une fois 19 h passées).
- `aujourd'hui` (apostrophe droite ou courbe, accent facultatif) suivi d'une heure : `aujourd'hui à 17h50`. Une heure
  seule, avec ses minutes (`17h50`, `11:30`) ou après `à` (`à 17h`) : aujourd'hui, ou demain si elle est passée ;
  `17h` seul reste un délai (dans 17 heures). Ajouté le 2026-11-08 (« /rappel aujourd'hui a 17h50 » était refusé).
- Une date (`10/11`, `10 nov`…), comme avant, mais à 8 h. `le` est accepté devant un jour ou une date (`le 10 nov`,
  `le lundi`).
- Une heure peut suivre un jour : `demain 14h`, `lundi à 18h30`, `10/11 à 8h`, `ce soir 21h`, `14:30`.
- Le moment doit être à venir, à 5 ans au plus. Tous les exemples sont dans les cas partagés.

### API ajoutée

- `POST /conversations/{id}/reminders` `{"client_id":string,"text":string,"reply_to_id":uuid|null}` (membre) →
  201 `ReminderDto` (200 pour une reprise du même `client_id`). 400 : pas `/rappel` ou `/rappelperso` en tête, délai
  ou texte manquant, 50 rappels en attente.
- `GET /me/reminders` → `[ReminderDto]`, en attente, par échéance.
- `DELETE /reminders/{id}` (auteur, en attente) → 204 ; 404 sinon.
- `POST /commands/bijou-draft` `{"text":string}` → `{"title":string,"starts_at":ts|null}`.
- `ReminderDto` : `{"id","conversation_id","kind":"shared"|"personal"|"quoted","text","due_at","reply_to_id",
  "message_id","created_at"}` (`message_id` pour `quoted`, le texte étant alors celui du message).
- Migration `0034_private_reminders.sql` : `reminders.message_id` facultatif, `kind`, `body`, `reply_to_id`,
  `client_id`.

## Serveur

- `GET /commands` (authentifié) → `[{"name":"qui","usage":"[question]","description":"Tire quelqu'un au sort
  dans la conversation","kind":"server","aliases":[]}, …]`, dans l'ordre d'affichage : `qui`, `rappel`, `sondage`, `bijou`.
  Descriptions : `/rappel` « Fait revenir ce message dans la conversation plus tard », `/sondage` « Crée un
  sondage », `/bijou` « Crée un Bijou ». Usages : `/rappel` `<délai ou date> <texte>`, `/sondage` `[question]`, `/bijou`
  `[titre]`.
- Un module `server/src/commands/` : la liste, l'analyse du texte (logique pure, testée par les cas partagés), et un
  fichier par commande serveur. Ajouter une commande = un fichier + une entrée de la liste.
- Exécution dans `POST /conversations/{id}/messages` (kind `text` seulement, pas pour un agent), avant
  l'enregistrement. Le `client_id` de l'app reste sur le message de l'auteur pour que la file d'envoi le retrouve.
- Migration `0033_reminders.sql` (0031 est prise par #251, 0032 par #266) : table `reminders` (message, auteur,
  conversation, échéance, envoyé le).
- Contrat (`docs/superpowers/research/2026-09-30-server-api.md`) et `contract/fixtures/` mis à jour.

## Cas partagés

`contract/cases/commands.json` :
- `parse` : texte → commande et argument, ou rien (texte normal) ; rejoué par le serveur et les 3 clients (les apps
  s'en servent pour les raccourcis et le filtre du menu).
- `menu` : texte du champ → noms proposés ; rejoué par les 3 clients.
- `remind_delay` : délai ou date → durée, date ou erreur (dates par rapport à `remind_now`), et `remind_ago` : durée → texte ; rejoués par le serveur.

## Docs

`docs/fonctionnalites.md` (une ligne par commande et une pour le menu), `docs/notes-de-version.md`, `CLAUDE.md`.

# Bijoux : les événements de Bije

Date : 2026-10-20. Statut : décidé avec Gerard en séance de brainstorming (après la discussion du 19 octobre dans
« Improve Bije »), à relire avant le code. Issue #228. Serveur et quatre clients dans le même lot. Maquettes de la séance :
`.superpowers/brainstorm/` (non suivies par git).

## Objectif

Remettre dans une messagerie ce que les événements Facebook faisaient bien : une invitation avec une belle fiche, des
réponses « Je participe / Peut-être / Non », qui vient, et une vraie discussion pour l'événement à la place des
commentaires. C'est la fonctionnalité qui doit donner envie de passer sur Bije.

Le nom produit est **Bijou** (pluriel **Bijoux**) : « Tu viens au Bijou de Rob ? ». Dans le code : `bijou`, `bijoux`.

Décisions :

1. Un Bijou **vit dans l'app**, pas dans une conversation. Il garde un lien facultatif vers la **conversation
   d'origine** où l'idée est née. Plus tard, il appartiendra à une communauté (hors périmètre).
2. Créer un Bijou crée **toujours sa discussion**, un groupe dédié. Y entrer donne accès à tout son historique.
3. **Public** (tous les membres de l'app le voient) ou **privé** (seuls les invités le voient, y compris ceux qui ont
   dit « Non »). Privé par défaut. En privé, les organisateurs choisissent si les invités peuvent inviter.
4. Réponses : **Je participe**, **Peut-être**, **Non**. Participer ou « Peut-être » = membre de la discussion.
   « Non » ou pas de réponse = hors de la discussion.
5. Partagé dans une conversation, un Bijou apparaît comme une **carte** (bannière, date, nom, lieu, participants,
   « Participer »). Toucher le titre ou la bannière l'ouvre. Un organisateur qui partage peut **inviter tous les membres** d'un geste.
6. Une proposition dans une conversation (« Qui est chaud pour une bière demain soir ? » suivie de « chaud », « ☝🏻 »)
   **suggère à son auteur, et à lui seul,** de créer le Bijou, pré-rempli.
7. Un **onglet « Bijoux »** dans une nouvelle barre d'onglets (iPhone, Android), une colonne d'icônes à gauche (Mac,
   web).
8. Un **agenda Bije** auquel chacun s'abonne une fois (Google Agenda, Calendrier d'Apple) : les Bijoux où il
   participe y apparaissent et s'y mettent à jour tout seuls.

Les photos de l'événement passent par sa discussion : pas d'album propre.

## Ce que voient les utilisateurs

### Navigation

- iPhone et Android : barre d'onglets en bas, **Discussions** · **Bijoux** · **Réglages**. Les Réglages quittent le
  bouton profil de la liste pour leur onglet (même écran qu'aujourd'hui).
- Mac et web : colonne d'icônes à gauche de la liste (façon WhatsApp sur ordinateur), mêmes trois entrées. Sur le web,
  les Réglages restent la modale actuelle, ouverte depuis l'icône.
- Pastille sur l'onglet Bijoux : nombre de Bijoux à venir auxquels je suis invité sans avoir répondu.

### L'onglet Bijoux

- Titre « Bijoux », bouton « + » (créer), sélecteur **À venir** (par défaut) / **Passés**.
- À venir : ordre chronologique, regroupés par « Aujourd'hui », « Cette semaine », puis par mois. Passés : du plus
  récent au plus ancien.
- Une ligne : vignette de la bannière avec pastille de date (« SAM 25 »), nom, « Samedi, 21 h · 8 participent », et
  mon état en étiquette : « ✓ J'y vais », « Peut-être », « Non » (gris, #245), « À répondre » (rose), « Annulé »
  (barré).
- Contenu : les Bijoux publics, plus les Bijoux privés où je suis invité ou organisateur.
- Un Bijou est **passé** quand son heure de fin est passée, ou, sans heure de fin, 6 h après son début.

### La fiche d'un Bijou

Invité :

- Bannière (dégradé de la marque si aucune photo), pastille de date à cheval sur le bas de la bannière.
- Nom, « Organisé par Tony et Rob · Privé », 🕘 date et heures (« Samedi 25 octobre, 21 h – 2 h »), 📍 lieu
  (touchable : ouvre Plans sur Apple, Google Maps sur Android et le web, recherche du texte du lieu).
- Grand bouton **« 💬 Discussion Bijou »** (grisé avec « Réponds pour rejoindre la discussion » tant que je n'ai pas
  répondu « Je participe » ou « Peut-être »).
- Dessous, sur une ligne : **« ✓ Je participe ▾ »** (ou « Participer » si pas encore répondu ; le ▾ ouvre Je participe /
  Peut-être / Non), petit bouton **📅** (ajouter à mon agenda), petit bouton **↗** (partager, si j'en ai le droit).
- Description, puis compteurs **participent · peut-être · sans réponse** (toucher : la liste des personnes par
  réponse, « Non » compris dans la liste mais pas dans les compteurs), puis visages et « Justin, Gabou et 6 autres ».

Organisateur, en plus :

- Sur la ligne d'actions : **« ＋ Inviter »** et **« ↗ Partager »** (vrais boutons).
- Bloc **« Réglages du Bijou »** en lecture seule, gris : « 🔒 Privé, sur invitation » ou « 🌍 Public », « 👥 Les invités
  peuvent inviter » ou « ne peuvent pas inviter ».
- Un encadré en tête : **« Tu es l'organisateur de ce Bijou »** pour le propriétaire, **« Tu es co-organisateur de ce
  Bijou »** pour les autres organisateurs.
- Un bouton **🖊** sur la bannière ouvre le formulaire de modification (tant que le Bijou est ouvert).
- Pas de bloc « Organisation » ni de bouton « Annuler le Bijou » sur la fiche : « Gérer les organisateurs » et
  « Annuler le Bijou » (rouge, en dernier, avec confirmation) sont en bas du formulaire de modification.

« Partager » ouvre le choix d'une conversation (pas de partage hors de Bije pour l'instant, voir Hors périmètre).

### Créer et modifier

Points d'entrée : le « + » de l'onglet Bijoux ; l'entrée **« Bijou »** du menu « + » du champ de saisie, à côté de
« Sondage » (la conversation devient la conversation d'origine) ; la suggestion (plus bas).

Formulaire :

- **Bannière** (facultative, une photo) ;
- **Nom** (obligatoire, 1 à 80 caractères, la limite d'un nom de groupe) ;
- **Début** (obligatoire, date et heure, entre maintenant et 2 ans) ; **Fin** (facultative, après le début, 7 jours
  au plus après) ;
- **Lieu** (facultatif, texte libre, 200 caractères) ;
- **Description** (facultative, 2000 caractères) ;
- **Public** (interrupteur, éteint) ; si privé, **Les invités peuvent inviter** (interrupteur, éteint) ;
- **Invités** : choix de personnes. Depuis une conversation d'origine, ses membres sont proposés en tête, et un
  interrupteur **« Inviter tous les membres de <conversation> »** (allumé par défaut).
- Au-dessus des personnes, une section **« Conversations »** (#248) : mes groupes, du plus récent au plus ancien, sans
  la conversation d'origine. Choisir un groupe coche tous ses membres du moment (humains, ni moi, ni l'IA) ; le
  rechoisir quand ils sont tous cochés les décoche. Les futurs membres du groupe ne sont pas invités. Même section dans
  « ＋ Inviter », sans la discussion du Bijou ni les personnes qui ont déjà répondu. Clients seulement, l'API ne change
  pas.

« Créer » : le Bijou et sa discussion existent, le créateur y est « Je participe » et organisateur. Si le Bijou vient
d'une conversation, la carte y est publiée par le créateur, en-tête **« 💎 Tony a créé un Bijou »**.

Modification (🖊 de la bannière) : même formulaire, sans les invités, avec « Gérer les organisateurs » et « Annuler le Bijou » en bas. Changer le nom, la description ou la bannière change aussi
le nom, la description et la photo de la discussion, qui ne se modifient pas ailleurs.

### La carte dans une conversation

Carte B de la séance : bannière, pastille de date, nom, « Samedi, 21 h · Le Perchoir », visages et « Justin, Gabou et 6
autres participent », puis **« Participer »**. Après réponse : **« ✓ Je participe ▾ »**. Pas de bouton « Ouvrir » :
toucher (cliquer) le titre ou la bannière ouvre le Bijou ; sur Mac et le web, un double clic n'importe où sur la carte
aussi. Une carte « Sur invitation » ne s'ouvre pas.
L'en-tête dit « 💎 Tony a créé un Bijou » (création depuis la conversation) ou « 💎 Bijou partagé par Tony ».

- La carte suit le Bijou en direct (heure, lieu, compteurs, annulation : « Annulé », boutons retirés).
- Un membre qui ne voit pas le Bijou (privé, pas invité) voit bannière, nom et date avec « 🔒 Sur invitation », sans
  bouton. Les événements partagés (`message.new`, `message.updated`) portent toujours cette forme réduite pour un
  Bijou privé (ils vont à tous les membres) : le client appelle `GET /bijoux/{id}` à la réception, 200 complète la
  carte, 404 la laisse « Sur invitation ». Le texte de repli d'une carte privée ne contient pas le lieu ; toucher la carte ne fait rien d'autre qu'afficher « Demande à un organisateur de t'inviter ».
- Partager un Bijou privé dans une conversation : organisateurs, et invités si « Les invités peuvent inviter » (sauf
  ceux qui ont répondu « Non »). Public :
  tout le monde. Au partage, l'interrupteur « Inviter tous les membres de <conversation> » (allumé par défaut pour un
  organisateur, absent pour un Bijou public, où tout le monde peut déjà répondre).

### Répondre

- « Participer » (carte ou fiche) : je deviens membre de la discussion (ligne système habituelle « Gabou a rejoint »),
  et, la première fois, l'app propose de s'abonner à l'agenda Bije (voir plus bas).
- « Peut-être » : membre de la discussion aussi.
- « Non » : je quitte la discussion (si j'y étais), je ne reçois plus rien. Je vois encore le Bijou, et peux changer
  d'avis. La discussion affiche la ligne système « Gabou a quitté la conversation » (#246), jamais notifiée, que je
  réponde « Non » ou que je quitte la discussion : sans elle, un aller-retour se lisait comme deux « a rejoint » de
  suite. Un organisateur qui retire quelqu'un n'écrit aucune ligne.
- Quitter la discussion du Bijou = répondre « Non ».
- Le créateur ne peut pas répondre « Non » ni quitter (il annule le Bijou s'il ne vient plus) ; un autre organisateur
  qui répond « Non » perd son rôle.
- Un Bijou annulé ou passé ne prend plus de réponses. Quitter la discussion d'un Bijou clos ne fait que retirer le
  membre : sa réponse reste figée.

### La discussion du Bijou

- Un groupe ordinaire (messages, @ia, sondages, photos), affiché dans Discussions avec une **icône d'agenda** devant
  le nom (comme le cadenas des groupes privés).
- Le titre de la discussion ouvre la fiche du Bijou ; la fiche a « Discussion Bijou ».
- Nom, description et photo (vignette carrée de la bannière) viennent du Bijou : pas de renommage dans les réglages
  de la discussion.
- Organisateurs = admins de la discussion. « Gérer les organisateurs » réutilise les rôles du groupe ; le propriétaire
  de la discussion est celui du Bijou (le créateur au départ) et ne peut pas être retiré. Transférer la propriété est
  permis et change aussi `owner_id` du Bijou ; les contraintes du créateur (pas de « Non », pas de départ) suivent le
  propriétaire. La discussion est créée avec `new_member_role = member` : les nouveaux membres arrivent « membre ».
- Ajouter quelqu'un depuis les réglages de la discussion = l'inviter au Bijou (il n'y entre qu'en répondant).
- Retirer quelqu'un de la discussion (organisateur) = le désinviter : sa réponse est supprimée, il ne voit plus un
  Bijou privé. Pour un Bijou public, sa réponse passe à « Non » (il peut revenir, comme pour un groupe public).
  L'IA ne peut pas être retirée (403) : on ne pourrait plus la rajouter.
- Désinviter (#271) : depuis la liste des personnes de la fiche, un organisateur désinvite n'importe quel invité
  (sans réponse, « Non », « Je participe », « Peut-être »), avec le même effet. iPhone et Android : glisser sur le nom ;
  Mac : clic droit ; web : clic droit ou bouton au survol. Confirmation pour « Je participe » et « Peut-être », qui
  reçoivent « 💎 Retiré du Bijou » / « <nom du Bijou> · Tony t'a retiré » (aussi via la discussion) ; les autres ne sont pas prévenus.
- Changement d'heure, de lieu ou annulation : ligne système dans la discussion (« Tony a déplacé le Bijou à samedi
  22 h », « Tony a changé le lieu : Le Baron », « Tony a annulé le Bijou »).
- Après le Bijou, rien ne change : la discussion descend dans la liste faute de nouveaux messages.

### La suggestion « Qui est chaud ? »

1. Tony écrit « Qui est chaud pour une bière demain soir ? » ; des membres répondent « chaud », « moi », « ☝🏻 ».
2. Tony, **et lui seul**, voit au-dessus du champ de saisie une carte : « 💎 Créer un Bijou ? · Bière demain soir ·
   Justin, Gabou et Rom1 sont chauds », boutons **« Créer »** et **✕**. S'il n'a pas la conversation ouverte, il reçoit
   une notification « 💎 3 personnes sont chaudes pour « Bière demain soir ». Créer le Bijou ? », qui ouvre la
   conversation (même règle que les messages : pas de notification à un appareil connecté en direct).
3. « Créer » ouvre le formulaire pré-rempli : nom, début (et lieu si dit), conversation d'origine, et les personnes
   qui ont dit oui cochées dans les invités (l'interrupteur « Inviter tous les membres » éteint dans ce cas).
4. Ces personnes sont **invitées** (pas inscrites d'office) et reçoivent la notification d'invitation.
5. La suggestion disparaît quand Tony la ferme, crée le Bijou, ou 48 h après, ou une fois l'heure prévue passée.

Détection active partout (groupes, messages directs, discussions de Bijou), sans interrupteur.

### Notifications

| Quand | Qui | Texte |
|---|---|---|
| Invitation | l'invité | « 💎 Tony t'invite » / « Les 30 ans de Rob · Samedi 25 oct. à 21 h » |
| Veille, sans réponse | invités sans réponse | « 💎 Demain » / « Les 30 ans de Rob · Tu n'as pas encore répondu » |
| 2 h avant | Je participe et Peut-être | « 💎 Dans 2 h » / « Les 30 ans de Rob · Le Perchoir » |
| Heure ou lieu changé | les personnes dont la réponse n'est pas « Non » (invités compris), sauf l'auteur du changement | « 💎 Bijou modifié » / « Les 30 ans de Rob · Nouvelle heure : samedi 25 octobre, 22 h » |
| Annulation | idem | « 💎 Bijou annulé » / « Les 30 ans de Rob · Samedi 25 oct. à 21 h » |
| Suggestion | l'auteur de la proposition, s'il n'a pas la conversation ouverte | voir plus haut |
| Carte publiée ou partagée | membres de la conversation | comme un message : « Tony dans Famille » / « 💎 Les 30 ans de Rob » |

- « La veille » : à 18 h (heure de Paris) le jour d'avant ; pas d'envoi si le Bijou a été créé moins de 24 h avant son
  début, ni dans les 2 h qui précèdent le début. « 2 h avant » : pas d'envoi si le Bijou a été créé moins de 2 h avant.
  Un rappel hors de sa fenêtre (veille entre 18 h et minuit ; « dans 2 h » entre 2 h et 1 h 30 avant) est marqué fait sans
  être envoyé (Bijou déplacé à dans une heure, serveur arrêté).
- Les textes écrits par le serveur (notifications, lignes système, texte de repli) sont à l'heure de Paris ; les
  clients affichent l'heure de l'appareil. Tous les membres sont en France aujourd'hui.
- Un changement d'heure réarme les deux rappels.
- Une réponse ne notifie personne (la ligne « a rejoint » suffit dans la discussion).
- Les messages de la discussion suivent les règles habituelles (sourdine comprise).

### Agenda Bije (abonnement)

Le moyen principal de retrouver ses Bijoux dans son agenda, sans geste à chaque Bijou.

- Chacun a une **adresse d'agenda personnelle et secrète** : `webcal://bije.pariente.org/agenda/<jeton>.ics`. On s'y
  abonne une fois dans Google Agenda, Calendrier d'Apple ou un autre agenda ; ensuite, les Bijoux apparaissent,
  changent et s'annulent tout seuls.
- **Contenu** : les Bijoux où j'ai répondu « Je participe », des 30 derniers jours et à venir. Un Bijou annulé reste
  30 jours avec le statut annulé (les agendas le barrent ou le retirent). Passer à « Peut-être » ou « Non » le retire.
- **Événement** : titre « 💎 <nom> », début, fin (début + 2 h si absente), lieu, description suivie du lien
  `https://bije.pariente.org/b/<id>` (qui ouvre la fiche dans l'app, ou sur le web sans elle). Identifiant stable
  par Bijou, numéro de version qui augmente à chaque changement, pour que les agendas mettent à jour au lieu de
  dupliquer.
- **Délai** : Calendrier d'Apple se règle (jusqu'à toutes les 5 minutes) ; Google rafraîchit les agendas abonnés à
  son rythme, souvent avec plusieurs heures de retard, sans engagement de sa part. Le bouton 📅 de la fiche reste là
  pour un ajout immédiat.
- **Réglages** › **« Agenda Bije »** : explication d'une ligne, puis
  - « Ajouter à Google Agenda » (ouvre `https://calendar.google.com/calendar/r?cid=<adresse webcal>`, à vérifier
    pendant le développement ; à défaut, « Copier le lien » et la marche à suivre « À partir de l'URL ») ;
  - « Ajouter à Calendrier » (iPhone et Mac : ouvre l'adresse `webcal://`, iOS propose l'abonnement) ;
  - « Copier le lien » ;
  - « Changer de lien » (confirmation : « L'ancien lien cessera de fonctionner. Il faudra te réabonner. »).
- **Proposé au bon moment** : la première fois que je réponds « Je participe », une feuille propose « Retrouve tes
  Bijoux dans ton agenda » avec les mêmes boutons et « Plus tard ». Une fois par compte (mémorisé par le serveur).
- **Sécurité** : le jeton (32 octets aléatoires) suffit pour lire le fichier, sans connexion ; d'où « Changer de lien ».
  Le fichier ne contient que les Bijoux où je participe, rien des discussions.

### Ajouter un Bijou à mon agenda (bouton 📅)

Depuis le 21/10, l'événement suit le Bijou : voir `docs/superpowers/specs/2026-10-21-bijou-calendar-sync-design.md` (#255).

Pour un ajout immédiat, sans connecter d'agenda : iPhone et Mac par l'écran système d'ajout d'événement (EventKit,
accès en écriture seule, qui écrit dans l'agenda par défaut du téléphone, Google compris si le compte y est ajouté),
Android par l'intention d'insertion du calendrier, web par le lien Google Agenda pré-rempli
(`calendar.google.com/calendar/render?action=TEMPLATE…`) et, en second choix, le téléchargement d'un fichier `.ics`.
Mêmes champs que l'abonnement.

## Règles

- **Voir un Bijou** : public, ou privé et je suis organisateur ou invité (toute réponse, « Non » compris). Invisible ou
  inconnu : **404 sur toutes les routes `/bijoux/{id}`**, réponse comprise (rien ne révèle son existence). Le créateur
  qui répond « Non » : 403. La bannière se lit pour qui voit le Bijou ou est membre d'une conversation qui en porte une
  carte. Passer un Bijou de public à privé prévient tout le monde (`bijou.changed`) : ceux qui n'ont pas de réponse
  rechargent et obtiennent 404.
- **Répondre** : quiconque voit le Bijou, s'il n'est ni annulé ni passé.
- **Inviter** : organisateurs ; invités aussi si « Les invités peuvent inviter » (privé), sauf ceux qui ont répondu
  « Non » ; tout le monde (public). Au plus 200 personnes par appel.
  On n'invite que des comptes humains ; les IA et bije_app ne sont jamais invités. Réinviter quelqu'un qui a dit « Non »
  ne change pas sa réponse (pas de nouvelle notification).
- **Modifier, annuler, gérer les organisateurs** : organisateurs (le propriétaire ne perd jamais son rôle).
- **Supprimer un Bijou** : non (on annule). Un compte supprimé disparaît des réponses ; si c'était le créateur, le
  propriétaire passe à l'organisateur le plus ancien, comme pour un groupe, et le Bijou est annulé s'il n'y en a pas
  (un Bijou annulé garde alors son propriétaire, même si la discussion, elle, change de propriétaire).
- **Discussion** : membres = « Je participe » + « Peut-être ». Jamais publique dans la liste des groupes publics, même
  si le Bijou est public. `POST /conversations/{id}/join` y est refusé : on y entre en répondant.
- **IA** : ne crée pas de Bijou, ne répond pas. Elle lit les cartes (`[bijou] Les 30 ans de Rob, samedi 25 octobre
  21 h, Le Perchoir, 8 participent, 3 peut-être`) et, dans la discussion d'un Bijou, reçoit cette même ligne en tête
  de contexte.
- **Agents MCP** : lisent les cartes dans les messages, comme les sondages ; aucun outil Bijou (hors périmètre).

## Détection des propositions

En deux temps, sur le serveur :

1. **Filtre sans IA**, après chaque message texte d'un humain (`messages::post_message`, à côté de
   `ai::memory::after_message`). Volontairement large : Gemma élimine les faux positifs, une proposition ratée ne se
   rattrape pas.
   - Le message est une **réponse positive courte**, au plus 6 mots (les émojis comptent comme des mots). Le filtre
     est large, mais une réponse qui contient un mot de négation (« pas », « non », « jamais ») est écartée, sauf
     tournure positive de la liste (« pas de souci », « pourquoi pas »…). Liste de
     mots et d'expressions (« chaud », « chaude », « chauds », « moi », « moi aussi », « grave », « carrément », « go »,
     « je viens », « j'en suis », « partant », « partante », « ok pour moi », « oui », « yes », « dispo », « je suis
     là », « peumch » et ses variantes (« peum'ch », « peum ch », « peumche » : « je peux me chauffer », #247)…, casse,
     accents et lettres répétées ignorés : « chauuud ») ou émojis (☝, 👍, 🙋, 🙌, 🔥, 💪, ✋, toutes
     couleurs de peau).
   - Il **répond** (citation) à un message d'un autre membre de moins de 24 h, ou **suit** d'au plus 30 min et 15
     messages un message d'un autre membre.
   - Ce message cible contient un « ? » ou une indication de moment (« ce soir », « demain », jours de la semaine,
     « ce week-end », « samedi soir », une heure « 20h », « 20 h 30 », une date « 25/10 »).
   - Une seule suggestion par message cible : les réponses suivantes ne relancent rien.
   - Une **réaction positive** au message cible compte comme un « chaud » qui le cite (`messages::toggle_reaction`,
     réaction posée depuis une app par un humain, jamais par un agent) : mêmes émojis que le filtre (liste de
     `detect.rs`) plus ❤️, toutes couleurs de peau, sur la proposition d'un autre membre de moins de 24 h. Une réaction
     suivante ajoute son auteur aux personnes qui ont dit oui ; retirer une réaction ne retire personne.
   - Un **vote dans un sondage** (#247, `polls::vote`) : le premier vote d'un humain autre que l'auteur, sur un sondage
     ouvert, non anonyme, de moins de 24 h, dont la question passe le même test de moment ou de « ? », fait un
     candidat (une seule fois par sondage). Gemma dit quelles réponses du sondage veulent dire oui ; les « chauds »
     sont leurs votants (membres du moment, comptes actifs), jamais l'auteur. Un vote suivant pour une de ces réponses
     ajoute son auteur ; retirer un vote ne retire personne. Une réponse ajoutée au sondage après la lecture de Gemma
     ne compte jamais comme un oui. Sondages anonymes exclus.
   La liste et les cas limites vivent dans `contract/cases/bijou_detection.json`, enrichie à chaque raté signalé.
2. **Gemma** (`AiProvider::complete_if_idle`, priorité basse, sortie JSON structurée comme la mémoire), seulement
   sur les candidats. Elle reçoit les 20 derniers messages jusqu'au déclenchement (pour une réaction, jusqu'au dernier
   message de la conversation, comme pour un « chaud » cité envoyé à ce moment), l'heure actuelle (heure de Paris), le
   numéro du message cible, les noms des personnes qui ont déjà dit oui autrement (réaction), et renvoie :
   `{"is_outing": bool, "title": "Bière", "starts_at": "2026-10-21T20:00", "location": null, "yes_seqs": [..]}`.
   Pour un sondage, la consigne numérote ses réponses et Gemma renvoie `yes_options` (numéros des réponses qui veulent
   dire « je viens ») au lieu de `yes_seqs` ; le serveur les garde (`bijou_suggestions.yes_option_ids`). Sans réponse
   « oui », le candidat est abandonné ; avec des réponses « oui » mais pas encore de votant, la suggestion attend le
   premier vote « oui » pour s'afficher. La consigne dit que « peumch » est un oui.
   Le serveur garde la suggestion si `is_outing`, que le début est dans le futur (sinon début vide, à saisir), et
   que le message cible n'est pas déjà la source d'un Bijou, et que l'auteur de la proposition est encore membre de la
   conversation (sinon rien). « Ce soir » sans heure : Gemma met 20 h.
   Si Gemma est occupée (`Busy`) ou ne répond pas, le candidat reste en attente et la tâche de la minute le
   réessaie, pendant 30 min au plus ; au-delà, il est abandonné.
   Personne n'a sollicité l'IA : le journal `ai_requests` (type `bijou_detect`) ne garde que les métadonnées, comme
   pour la mémoire (ni prompt, ni réponse, une erreur courte), et un essai refusé parce que Gemma est occupée n'y
   laisse aucune ligne.

Sans IA configurée (`AI_PROVIDER=none`), pas de suggestion. Pas de suggestion non plus dans la discussion d'un
Bijou : la sortie a déjà son Bijou.

## API (ajouts seulement)

### Bijou

`BijouDto` :

```json
{"id":"…","conversation_id":"…","origin_conversation_id":"…","owner_id":"…","organizer_ids":["…"],
 "title":"Les 30 ans de Rob","description":"…","location":"Le Perchoir, Paris 11e",
 "starts_at":"2026-10-25T19:00:00Z","ends_at":null,"banner":{…MediaDto…},
 "visibility":"private","guests_can_invite":false,"cancelled_at":null,
 "counts":{"going":8,"maybe":3,"invited":5},
 "responses":[{"user_id":"…","status":"going","invited_by":"…"}],
 "my_status":"going","created_at":"…","updated_at":"…"}
```

- `status` : `invited` (sans réponse), `going`, `maybe`, `declined`. `my_status` : `null` si je ne suis pas invité
  (Bijou public).
- `responses` : toutes les réponses, pour qui voit le Bijou.

Routes :

- `POST /bijoux` : `{client_id, title, description?, location?, starts_at, ends_at?, banner_media_id?, visibility,
  guests_can_invite, origin_conversation_id?, invite_user_ids:[], invite_origin_members: bool, suggestion_id?}`.
  201 BijouDto. Crée la discussion, la réponse `going` du créateur, les invitations, et, avec une conversation d'origine
  (dont le créateur doit être membre), la carte. `suggestion_id` clôt la suggestion. Idempotent par `client_id`.
- `GET /bijoux?when=upcoming|past&before=<cursor>` : les Bijoux que je vois, 50 par page. `GET /bijoux/{id}`.
  Invisible : 404.
- `PATCH /bijoux/{id}` (organisateurs) : mêmes champs que la création sauf invitations. Lignes système et
  notifications selon le changement.
- `PUT /bijoux/{id}/response` `{"status":"going|maybe|declined"}` : 200 BijouDto. 409 `bijou_closed` si annulé ou
  passé ; 404 si invisible ; 403 `forbidden` pour le créateur qui répond `declined`.
- `POST /bijoux/{id}/invitations` `{"user_ids":[…]}` : 200 BijouDto. 404 si invisible ; 403 `forbidden` sans le droit.
- `POST /bijoux/{id}/share` `{"conversation_id":…, "client_id":…, "invite_members":bool}` : publie la carte, 201
  MessageDto. 404 si invisible ; 403 sans le droit de partager ou d'inviter.
- `POST /bijoux/{id}/cancel` (organisateurs) : 200 BijouDto, ligne système, notifications.
- Organisateurs : la route de rôle de la discussion (`PATCH /conversations/{id}/members/{user_id}`, et
  `PUT /conversations/{id}/owner` pour la propriété) ; un organisateur doit être membre de la discussion.
  `DELETE /conversations/{id}/members/{user_id}` désinvite (voir plus haut).
- `GET /bijoux/{id}.ics` n'existe pas : chaque client fabrique l'événement d'agenda.
- `POST /media` accepte `purpose: "banner"` (photo, 1600 px de large au plus, vignette carrée 200 pour la discussion).

### Agenda Bije

- `GET /agenda/{token}.ics` : sans authentification, `Content-Type: text/calendar; charset=utf-8`. Jeton inconnu :
  404. Servi par le serveur Rust avant les fichiers du web. `REFRESH-INTERVAL` et `X-PUBLISHED-TTL` à 15 minutes.
- `GET /me/calendar-feed` : `{"url":"webcal://…/agenda/<jeton>.ics","https_url":"https://…","offered":bool}`. Crée le
  jeton s'il n'existe pas.
- `POST /me/calendar-feed/reset` : nouveau jeton, l'ancien ne marche plus. Même réponse.
- `POST /me/calendar-feed/offered` : la feuille « Retrouve tes Bijoux dans ton agenda » a été montrée.

### Suggestions

`BijouSuggestionDto` : `{"id","conversation_id","source_message_id","title","starts_at","location","yes_user_ids",
"created_at"}`.

- `GET /bijoux/suggestions` : les miennes, actives.
- `DELETE /bijoux/suggestions/{id}` : je la ferme.
- Événement privé `bijou_suggestion.changed` `{"conversation_id":…}` (`events::emit_private`) : l'app recharge
  `GET /bijoux/suggestions`. Le contenu ne passe jamais dans l'événement (règle d'`emit_private`).

### Messages, conversations, sync

- `messages.kind` accepte `bijou`. `POST /conversations/{id}/messages` n'accepte pas `kind:"bijou"` : la carte ne naît
  que par `POST /bijoux` ou `…/share`. `body` reçoit un texte de repli : `💎 Bijou : Les 30 ans de Rob` puis
  `Samedi 25 octobre à 21 h · Le Perchoir` puis `(Mets Bije à jour pour répondre.)`.
- `MessageDto.bijou` (`null` ailleurs) : `{"id","title","starts_at","ends_at","location","banner","visibility",
  "cancelled":bool,"counts":{…},"going_preview":["uuid","uuid","uuid"],"header":"created|shared","visible":bool,
  "my_status"}`. `visible:false` pour un lecteur qui ne voit pas le Bijou : seuls `title`, `starts_at`, `banner`
  sont remplis. `my_status` comme `my_votes` des sondages : présent dans les réponses faites pour un lecteur, absent
  des événements partagés.
- Tout changement d'un Bijou émet `message.updated` pour chacune de ses cartes.
- `ConversationDto.bijou_id` (`null` sauf discussion d'un Bijou). `PATCH /conversations/{id}` sur `title`,
  `description`, `avatar_media_id`, `visibility` ou `new_member_role` d'une telle discussion : 400 `bijou_managed`.
  La description du Bijou (2000 caractères) est recopiée dans la discussion par le serveur, sans passer par la limite
  de 500 du `PATCH` des groupes.
- Événement `bijou.changed` `{"bijou_id":…}` : émis en privé (`emit_private`) à chaque personne qui voit un Bijou privé
  et qui est concernée (organisateurs, invités) à chaque changement, et à tous pour un Bijou public. L'app recharge
  `GET /bijoux/{id}`. Le snapshot de `GET /sync` ne contient pas les Bijoux : l'onglet les charge à l'ouverture.

### Contrat et fixtures

Contrat écrit : nouvelle section « Bijoux » dans les routes, `BijouDto` et `BijouSuggestionDto` dans les DTO, les
deux événements, le champ `bijou` de MessageDto, `bijou_id` de ConversationDto, l'erreur `bijou_managed`, la ligne
APNs/FCM/Web Push des notifications Bijou. Fixtures : `bijou.json`, `calendar_feed.json`, `bijou_feed.ics` (exemple de fichier d'agenda), `bijou_message.json` (visible, puis
`bijou_message_hidden.json`), `bijou_suggestion.json`, `sync_events.json` gagne les deux événements. Cas partagés :
`contract/cases/bijou_detection.json` (serveur seul) et `contract/cases/bijoux.json` (validation du formulaire, texte de
repli, libellés « Samedi, 21 h · 8 participent », pastille « SAM 25 », regroupement « Cette semaine », passé ou à venir).

## Serveur

- Migration `0027_bijoux.sql` (0026 est celle de #226, pas encore fusionnée : renuméroter selon l'ordre de fusion) : tables `bijoux` (id, conversation_id unique, origin, owner,
  champs, `visibility`, `guests_can_invite`, `cancelled_at`, `eve_reminded_at`, `soon_reminded_at`, `client_id`),
  `bijou_responses` (bijou, user, status, invited_by, dates ; clé (bijou, user)), `bijou_suggestions` (id, conversation,
  proposer, source_message unique, champs extraits, `yes_user_ids`, `dismissed_at`, `used_at`, `created_at`) ;
  `messages.kind` accepte `bijou` ; table de lien carte → Bijou (`bijou_cards(message_id, bijou_id, header)`) ;
  `conversations.bijou_id` (ou jointure, au choix du builder).
- Code : `server/src/bijoux/` (`mod.rs` routes et règles, `detect.rs` filtre et appel Gemma, `reminders.rs` tâche
  chaque minute comme `polls::spawn_closing_task`, `notify.rs`).
- Notifications : le module `push` gagne une fonction publique pour notifier un utilisateur avec un texte donné
  (aujourd'hui `spawn_new_message` et `spawn_read_update` seulement), avec les mêmes règles d'appareils (pas d'envoi
  aux appareils connectés en direct).
- Agenda Bije : `server/src/bijoux/feed.rs` (texte iCalendar écrit à la main, lignes repliées à 75 octets,
  échappements), colonnes `users.calendar_feed_token` (unique) et `users.calendar_feed_offered_at`.
- IA : `ai/context.rs` lit les cartes ; une carte n'appelle jamais `@ia`.
- MCP : `read_messages`, `get_unread`, `search_messages` montrent `bijou: {title, starts_at, location, counts,
  cancelled}`.

## Clients

| | iPhone et Mac | web | Android |
|---|---|---|---|
| Navigation | `TabView` (iPhone), colonne d'icônes dans `MacRootView` | colonne d'icônes dans `Main.svelte`, route `/b/{id}` | `NavigationBar` dans `MainScreen` |
| Onglet | `BijouxListView` | `BijouxList.svelte` | `BijouxScreen` |
| Fiche | `BijouView` | `BijouView.svelte` | `BijouScreen` |
| Formulaire | `BijouComposerSheet` | `BijouComposer.svelte` | `BijouComposer` |
| Carte | `BijouCard` (dans `MessageBubble`) | `BijouCard.svelte` | `BijouCard` |
| Suggestion | `BijouSuggestionBar` au-dessus du `ComposerView` | au-dessus de `Composer.svelte` | au-dessus de `Composer` |
| Agenda (📅) | EventKit (`EKEventEditViewController`) | lien Google Agenda, fichier `.ics` | `Intent.ACTION_INSERT` |
| Agenda Bije | ligne des Réglages, feuille après le premier « Je participe » | idem | idem |
| Logique partagée | `BijeKit/Presentation/Bijou.swift` | `lib/logic/bijou.ts` | `kit/presentation/Bijou.kt` |
| Icône d'agenda dans la liste | `ConversationKind` | `conversationKind.ts`, `KindIcon.svelte` | `ConversationListScreen` |

- Pas de file d'attente hors ligne pour les Bijoux (comme les sondages) : erreur affichée hors ligne.
- Stockage local : cache des Bijoux affichés et de la colonne `bijou` des messages (iOS migration GRDB suivante,
  Android `Db.VERSION` suivante).
- Le lien `https://bije.pariente.org/b/<id>` ouvre la fiche dans l'app quand elle est installée (ajout du
  2026-10-21) : liens universels sur iPhone et Mac (le serveur publie `/.well-known/apple-app-site-association`,
  `server/src/app_links.rs`), liens vérifiés sur Android (`assetlinks.json`, déjà publié pour les invitations).
  Seuls les chemins en forme d'identifiant ouvrent l'app ; elle ne prend que les liens du serveur de sa session
  (cas partagés `contract/cases/app_links.json`) et ouvre la fiche comme une notification. Dans l'app, un tel lien
  touché dans un message ouvre aussi la fiche (iPhone et Mac). Sans l'app, le lien ouvre la fiche sur le web
  (connecté) ; sur un téléphone, la page « Bije s'utilise avec l'app » ajoute comment l'ouvrir dans l'app déjà
  installée (appui long, « Ouvrir dans Bije »).

## Hors périmètre (backlog)

- **Partage en dehors de Bije** (lien pour quelqu'un qui n'a pas l'app) : le levier pour faire venir de nouveaux
  utilisateurs (#229).
- Communautés (un Bijou appartient à une communauté).
- Outils MCP Bijou (lister, répondre, créer) (#230).
- Album photo, places limitées, billetterie, Bijoux qui se répètent, disponibilités partagées, synchronisation
  immédiate avec l'API de Google Agenda (OAuth).
- Lien Shotgun qui crée le Bijou (idée de JSwag) (#231).
- Détection par modèle d'embeddings si le filtre rate trop de propositions.

## Écarts à la réalisation

Décisions des clients pendant la construction (plan 2) qui changent ce que voient les utilisateurs par rapport au texte
ci-dessus. Ce qui n'est pas listé ici est livré comme décrit.

- **« Participer » et ▾ « Autres réponses »** : « Participer » répond « Je participe » d'un geste. Un petit ▾ à côté,
  présent avant toute réponse, propose « Peut-être » et « Non » sans rejoindre la discussion. Une fois répondu, le
  bouton ouvre ce même menu. Identique sur les quatre clients.
- **Ligne des noms** (carte, fiche, barre de suggestion) : jusqu'à 3 noms, au-delà les 2 premiers puis « n autres »
  (« Justin, Gabou et 6 autres participent »). Sur les quatre clients, mon nom s'affiche tel quel, pas « Toi ».
- **Réglages de l'IA dans la discussion d'un Bijou** : les organisateurs gardent les consignes de l'IA et l'interrupteur
  de mémoire (le serveur ne les verrouille pas). Le nom, la description, la photo, la visibilité et le rôle des
  nouveaux membres restent gérés par le Bijou.
- **Carte d'un Bijou passé ou annulé** : pas de bouton de réponse (un Bijou annulé montre « Annulé ») ; elle s'ouvre
  en touchant le titre ou la bannière, comme les autres. Même règle sur la fiche : plus de réponse, de 📅, d'invitation, de
  partage ni de modification. Une fois un Bijou terminé ou annulé, « Inviter » et « Partager » disparaissent.
- **Textes du 409 `bijou_closed`** : une réponse refusée dit « Ce Bijou n'accepte plus de réponses. » ; toute autre
  action (partage, invitation, modification, annulation) dit « Ce Bijou est terminé ou annulé. ».
- **Carte réduite et carte pleine** : la règle « carte pleine gardée » vaut pour les événements en direct (une carte
  réduite d'un événement ne remplace pas une carte pleine déjà connue). Un instantané du serveur, lui, remplace une
  carte réduite : c'est l'état à jour de ce que je peux voir.
- **Section « Conversations » avec « Inviter tous les membres de <origine> » allumé** (#248) : chaque client garde
  sa façon de montrer les membres de l'origine. iPhone et Mac les montrent cochés et grisés, et un groupe fait
  seulement d'eux aussi ; le web les cache, et ce groupe avec ; Android les laisse dans la liste, ni cochés ni grisés, et
  les compte dans les groupes. Sur iPhone, Mac et Android, « Inviter au Bijou » des infos de la discussion ouvre la même
  feuille que « ＋ Inviter », avec la section ; le web y garde son ajout personne par personne.
- **Bouton 📅 sur Mac** : fichier `.ics` ouvert dans Calendrier, au lieu de l'écran EventKit de l'iPhone.
- **Barre d'onglets de l'iPhone** : masquée dans une conversation ouverte, sinon elle recouvrirait le champ de saisie.
- **Pastille de l'onglet Bijoux** : rouge (celle du système) sur iPhone, Mac et Android, plutôt que le rose de la
  maquette ; rose sur le web.
- **Routes du web** : `/b` pour la liste et `/b/<id>` pour la fiche (pas `/bijoux`, qui est la route de l'API). La fiche
  est une colonne centrée de 720 px avec une bannière arrondie.
- **Round 2 (après essais)** : encadré d'organisateur sur la fiche (« Tu es l'organisateur de ce Bijou » ou
  « Tu es co-organisateur de ce Bijou ») ; bouton 🖊 sur la bannière pour modifier ; plus de bloc « Organisation » ni de
  bouton « Annuler le Bijou » sur la fiche, ils sont en bas du formulaire de modification ; plus de bouton « Ouvrir »
  sur la carte (titre ou bannière, double clic sur Mac et le web). Sur Mac, la colonne d'icônes est dans la barre
  latérale et la fiche est une colonne centrée (environ 680 à 720 px) sur les grandes fenêtres, comme le web.
- **Formulaire de création** : feuille sur iPhone et Mac, fenêtre sur le web, écran plein sur Android.
- **Plus d'offre d'abonnement après « Je participe »** (depuis le 2026-10-21, #253) : la feuille qui proposait de
  s'abonner à tout l'« Agenda Bije » à la première réponse « Je participe » est retirée sur les quatre clients (les gens
  voulaient ajouter un seul événement et s'y perdaient). Le Bijou ne propose que 📅 « Ajouter à mon agenda » (cet
  événement seul) ; l'abonnement reste dans Réglages › « Agenda Bije ». La route `POST /me/calendar-feed/offered`
  reste sur le serveur, inutilisée par les clients.

# Notes de version

Ce qui change pour les utilisateurs, version par version, la plus récente en haut. La première section est
reprise telle quelle dans les notes des testeurs TestFlight (« Que tester »), dans les releases GitHub (serveur et
APK Android) et, au démarrage d'une nouvelle version du serveur, dans le groupe choisi par `deploy/release-group.sh`
(bije_app l'y poste une fois). Voir `deploy/README.md`, section « Notes de version ».

Règles :

- Chaque PR qui change quelque chose de visible ajoute une ligne sous `## Prochaine version` (la crée en haut si
  elle manque). Écrire pour un utilisateur, en français, sans jargon : « Réagis d'un double tap sur un message »,
  pas « feat(clients): double tap ».
- Avant d'ouvrir la PR `develop → main`, une petite PR vers `develop` remplace `Prochaine version` par la date de
  sortie (`## 2026-10-17`) et relit la liste.
- 4000 caractères au plus par section (limite de TestFlight). Une correction invisible n'a pas de ligne.

## 2027-01-02

- iPhone : l'app ne se ferme plus quand tu ouvres une conversation (constaté sous iOS 26).
- Quand quelqu'un rejoint un groupe que tu avais lu, la ligne « X a rejoint la conversation » n'allume plus de
  pastille de non-lu.

## 2026-12-28 (3)

- La recherche de GIF écarte désormais les contenus pour adultes.
- Mot de passe oublié : l'exploitant du serveur peut t'en donner un nouveau (`server reset-password`), sans
  déconnecter tes appareils.

## 2026-12-28 (2)

- `@ia` peut maintenant chercher sur internet et faire de vrais calculs, si le serveur utilise un fournisseur qui le
  permet. Les pages consultées sont listées sous sa réponse.
- Si tu administres un serveur : choisis son IA sur le web, dans Réglages › « Mon serveur ». Colle ta clé Anthropic,
  OpenAI, Google, Mistral, OpenRouter ou Vercel, essaie-la, et c'est prêt. Ton propre Ollama marche toujours.
- Un service d'IA extérieur ne lit un groupe que si l'un de ses admins l'autorise, dans les infos du groupe sur le web, et
  une ligne prévient tout le monde. Il ne lit jamais tes messages directs.
- Quand l'IA ne peut pas répondre, elle dit pourquoi : crédit épuisé, service en panne, discussion trop longue…
- Agents IA branchés sur Bije (Claude, ChatGPT…) : la case « Écrire en ton nom » de la page de connexion est enfin
  prise en compte. Si ton agent ne pouvait que lire, reconnecte-le pour qu'il puisse envoyer des messages en ton nom.
- Avec plusieurs serveurs sur iPhone et Mac : « Mon serveur », « Inviter quelqu'un » et les autres réglages d'un compte
  agissent bien sur ce serveur-là, et plus sur un autre.

## 2026-12-28

- Plusieurs serveurs dans la même app : la famille, l'asso, le club… Toutes tes conversations sont dans une seule
  liste, avec la pastille de leur serveur, et des filtres en haut pour n'en voir qu'un. Ajoute un serveur en ouvrant
  son lien d'invitation, ou dans Réglages › « Ajouter un serveur ».
- Les notifications disent de quel serveur vient le message (« Asso · Léa »), et la pastille de l'icône compte les
  non-lus de tous tes serveurs.
- Si tu administres un serveur : Réglages › « Mon serveur » pour choisir son nom, sa couleur et son logo, que tous ses
  membres voient.
- Tes notifications sont désormais chiffrées de bout en bout : ni le relais qui les transmet, ni Apple, ni Google ne
  voient qui t'écrit ni ce qui est écrit.
- Partage directement dans une conversation : tes groupes et tes messages directs apparaissent dans la feuille de partage
  de ton téléphone, à côté des apps. Touche « Famille », puis « Envoyer ». Sur iPhone, envoie d'abord un message dans la
  conversation : iOS choisit ensuite celles qu'il propose. Sur Android, il faut la version 10 ou plus.
- Les sondages ont été refaits sur iPhone, Mac et Android. Ton vote s'affiche tout de suite, et tu peux cocher
  plusieurs réponses d'affilée sans attendre.
- Sur tes propres sondages, on voit enfin ce que tu as coché : c'était bleu sur bleu, sur le web aussi.
- Qui a voté quoi : les visages sont à côté de chaque réponse, et « 3 votants » ouvre la liste complète.
- Créer un sondage va plus vite : la touche Entrée passe au champ suivant, et une ligne vide t'attend toujours pour la
  prochaine réponse.

## 2026-12-27

- Signale un message qui te pose problème : appui long, puis « Signaler ». L'exploitant du serveur est prévenu et
  l'examine sous 24 h.
- Bloque une personne : elle ne peut plus t'écrire en privé, ni t'ajouter à un groupe, ni t'inviter à un Bijou ; dans
  les groupes, ses messages sont masqués et ne te notifient plus. La liste est dans les réglages, « Personnes
  bloquées ».
- Conditions d'utilisation : à accepter une fois, à l'inscription ou au prochain lancement de l'app.
- Invite tes proches depuis l'app : Réglages → « Inviter quelqu'un », puis partage le lien. Tu retrouves tes invitations
  en cours et peux les retirer.
- Rejoindre un serveur Bije : colle ton lien d'invitation, l'app trouve toute seule le serveur. Pour te connecter à un
  compte existant, indique l'adresse de ton serveur (l'app retient la dernière). Rien ne change si tu es déjà connecté.
- Pas encore de serveur ? L'écran d'accueil mène à « Héberger le tien » : un serveur Bije pour ta famille ou ton
  association en quelques clics.

## 2026-12-06

- Envoie des vidéos : dans le « + », « Photos et vidéos » (« Photo ou vidéo… » sur le web) propose aussi tes vidéos.
  Elles s'affichent dans la conversation avec leur première image et leur durée, et se lisent d'un toucher, en plein
  écran, sans attendre le téléchargement. 5 minutes au plus ; sur iPhone, Mac et Android, l'app les allège avant
  l'envoi. Elles apparaissent aussi dans l'onglet « Médias » d'une conversation.
- L'envoi d'une vidéo montre où il en est : un anneau qui se remplit et le pourcentage sur la bulle.
- Partage une vidéo depuis Photos ou une autre app : elle part en vidéo, allégée, et plus seulement en fichier de
  25 Mo au plus.
- Si tu enregistres déjà les photos reçues, tu peux aussi enregistrer les vidéos : « Enregistrer aussi les vidéos
  (en Wi-Fi) » dans les réglages, sur iPhone et Android. Elles ne s'enregistrent qu'en Wi-Fi, pour épargner tes
  données mobiles.
- Traduis n'importe quel message pour toi seul : appui long sur la bulle, puis « Traduire » (dans ta langue) ou
  « Traduire en… ». Personne d'autre ne voit rien.
- Les Bijoux nés dans une conversation apparaissent dans ses infos, sous « Médias, liens et fichiers ». Et la loupe
  d'une conversation cherche aussi dans les discussions de ses Bijoux où tu es : « 💎 » devant le résultat, touche-le
  pour y aller.
- Rappels : « /rappel aujourd'hui à 17h50 … », « /rappel à 18h … » et « /rappel 17h50 … » marchent maintenant
  (aujourd'hui, ou demain si l'heure est passée).
- Android : « Terminer le sondage » fonctionne enfin ; il échouait sans rien envoyer au serveur.
- Pour ceux qui codent : l'API de Bije est documentée sur https://bije.pariente.org/docs/api, de quoi écrire ses
  propres scripts ou clients. La même description, au format OpenAPI, est à https://bije.pariente.org/openapi.json.

## 2026-11-07

- Cherche dans tes messages : tape quelques mots dans la recherche de la liste, une section « Messages » montre ceux qui
  les contiennent, dans toutes tes conversations. Dans une conversation, la loupe en haut cherche seulement dans
  celle-ci, et les flèches passent d'un résultat à l'autre. Majuscules et accents ne comptent pas : « cafe » trouve
  « Café ».
- Pose une vraie question dans la recherche, « C'était quoi le code du portail chez mamie ? », puis touche « Demander à
  l'IA » : elle te répond d'après tes messages, pour toi seul, et montre les messages sur lesquels elle s'appuie.
- Traduis tes messages : « /traduire anglais On se voit samedi ? » envoie ton message en anglais (les autres peuvent voir l'original), « /reecrire anglais … » l'envoie comme si tu l'avais écrit en anglais. En réponse à un message, « /traduire » le traduit dans ta langue pour tout le monde, ou « /traduire espagnol » dans la langue de ton choix.
- Réactions : touche une réaction sous un message pour mettre la même, touche-la encore pour retirer la tienne.
  Pour voir qui a réagi, garde le doigt appuyé sur une réaction (clic droit sur le Mac et le web).
- Toucher une citation ou un résultat de recherche ancien charge maintenant la conversation jusqu'au message, au lieu de
  dire qu'il est trop ancien.
- Roi de la conversation : la couronne 👑 et le classement comptent maintenant toutes les réactions reçues depuis le début du groupe, plus seulement celles des 7 derniers jours.

## 2026-11-04

- Mes stats : tes fans et tes coups de cœur montrent maintenant les 10 premiers, au lieu de 3.
- La photo d'un groupe peut être un emoji : dans les infos du groupe, touche la photo puis « Choisir un emoji ».
- iPhone (iOS 18 et plus) : la bulle rétrécit légèrement quand tu la touches, sans gêner le défilement, et le double tap sur un message écrit marche partout sur la bulle (marge, heure, aperçu de lien), plus seulement sur le texte.

## 2026-10-25

- Agenda Bije : un Bijou annulé s'affiche « ❌ Annulé » dans ton agenda et ne bloque plus le créneau.

## 2026-10-24 bis

- Nouvelle conversation « Toi », avec toi-même : pour te laisser des notes, et c'est là qu'arrivent tes rappels
  `/rappelperso`. Ouvre-la depuis Nouvelle conversation.
- Trois rappels : `/rappel` (ta demande reste discrète, le rappel arrive pour tout le monde), `/rappelperso` (pour toi
  seul) et `/rappelatous` (comme avant). Ils comprennent « après-demain », « lundi », « lundi en 8 », « la semaine pro »,
  « ce soir », « demain 14h »… et reviennent à 8 h par défaut. Retrouve-les dans Réglages › Mes rappels.
- Les commandes « / » marchent aussi en milieu de phrase : « À /qui de payer ? », « Resto samedi /sondage ».
  Plusieurs `/qui` tirent plusieurs personnes. Pour écrire une commande sans la lancer, double la barre : « tape //sondage ».
- iPhone et Android : la bulle ne rétrécit plus quand tu la touches, ce qui gênait le défilement de la conversation.

## 2026-10-24

- Le lien d'un Bijou, celui de ton agenda par exemple, ouvre maintenant sa fiche dans l'app Bije au lieu du navigateur (iPhone, Mac et Android).
- iPhone et Android : une bulle réagit dès que tu la touches, avant que le menu du message s'ouvre.
- iPhone et Mac : si Bije ne peut pas ouvrir ses données sur l'appareil, un écran le dit avec un bouton « Réessayer », au lieu de démarrer sans rien garder.
- Web : après une mise en veille ou une coupure du réseau, Bije se reconnecte et se remet à jour tout seul, sans recharger la page. Un lien d'invitation mal recopié ouvre l'inscription au lieu d'une page blanche.

## 2026-10-23

- Tape « / » dans le champ de saisie pour voir les commandes. `/qui` tire quelqu'un au sort (« /qui fait la vaisselle ? »), `/rappel` fait revenir ton message plus tard dans la conversation (« /rappel 1 an Le PSG gagne la Ligue des champions », ou à une date : « /rappel 10/11/2026 Dentiste », « /rappel 10 nov Dentiste »), `/sondage` et `/bijou` ouvrent directement leur création.
- Dans un groupe, donne-toi un surnom et un titre (« Maman d'Albert », « Mec incroyable ») : touche ta ligne en haut de la liste des membres. Les autres voient ton surnom suivi de ton vrai nom, pour savoir qui se cache derrière.
- Bijoux : un Bijou ajouté à ton agenda avec 📅 se met à jour tout seul s'il change, et disparaît s'il est annulé ou si tu réponds « Non » (iPhone, Mac, Android ; sur le web, un bouton « Mettre à jour dans mon agenda »).
- Après « Je participe », Bije ne te propose plus de t'abonner à tout l'Agenda Bije : le bouton 📅 ajoute ce Bijou seul à ton agenda. L'abonnement reste dans Réglages › « Agenda Bije ».
- Un organisateur peut désinviter quelqu'un d'un Bijou depuis la liste des invités (glisser sur son nom, ou clic droit sur Mac et le web). La personne n'est prévenue que si elle avait répondu « Je participe » ou « Peut-être ».
- Bijoux : pour inviter, choisis une conversation dans « Conversations » et tous ses membres sont cochés d'un coup.
- Bijoux : « Non » s'affiche maintenant dans la liste quand tu as décliné.
- Bijoux : la discussion d'un Bijou affiche « … a quitté la conversation » quand quelqu'un répond « Non » ou la quitte.
- Un sondage qui propose une sortie peut aussi devenir un Bijou : quand des membres votent « oui », Bije suggère à son auteur de le créer. Et « peumch » compte comme un « chaud ».
- Bijoux : dans la discussion d'un Bijou, Bije ne propose plus d'en créer un autre.
- Notifications des Bijoux : un titre court (« 💎 Tony t'invite », « 💎 Bijou modifié »…) et le nom du Bijou dans le texte, pour le lire en entier.
- Les messages de l'application (rappels, notes de version…) sont signés « Bije App » au lieu de « bije_app ».
- Agents IA branchés sur Bije : l'autorisation d'écrire en ton nom ne se perd plus quand l'agent renouvelle son accès, et la page de connexion la propose à chaque agent, même s'il ne la demande pas en ces termes.
- Dans « Nouvelle conversation », tape directement le nom de la personne : la recherche est prête, clavier ouvert sur iPhone et Android.
- Sur iPhone, partager vers Bije affiche toujours le bouton « Envoyer », en bas, même pendant une recherche.
- Sur iPhone, les messages se chargent dès l'arrivée de la notification : en la touchant en mode avion, le message est déjà là.
- Sur Mac, ouvrir un Bijou depuis une conversation ne fige plus l'app (processeur à fond, puis fermeture).
- iPhone : dans la discussion d'un Bijou, le clavier ne cache plus la barre du bas quand on revient du Bijou.

## 2026-10-20

- Bijoux, les événements de Bije : crée un Bijou depuis le nouvel onglet « Bijoux », invite tes proches et vois qui
  vient. Il a sa propre discussion et s'affiche en carte dans les conversations (« Participer » pour répondre « Je
  participe »). Quand on répond « chaud » à ta proposition (ou qu'on y réagit 👍), Bije te suggère d'en faire un
  Bijou, et « Agenda Bije », dans les Réglages, met tes Bijoux dans Google Agenda ou Calendrier.
- Dans les infos d'une conversation, « Médias, liens et fichiers » retrouve tout ce qui y a été partagé, en trois
  onglets. Sélectionne des photos ou des fichiers pour les enregistrer d'un coup, ou des liens pour les copier.
- Une petite flèche sur une photo montre qu'elle est déjà enregistrée sur cet appareil.
- Sur iPhone et Android, glisse une photo reçue vers la gauche pour l'enregistrer.
- Sur iPhone et Android, les photos reçues peuvent s'enregistrer toutes seules : Réglages, « Enregistrer les photos
  reçues » (désactivé au départ), et chaque conversation peut faire autrement dans ses infos.
- Les groupes publics ont leur bouton, à côté de celui qui crée une conversation. Une pastille rouge prévient quand de
  nouveaux groupes sont apparus depuis ta dernière visite. Pour chaque groupe : la date du dernier message, le nombre
  moyen de messages par mois et un petit graphe de son activité sur deux mois.
- Les infos d'une conversation sont plus simples : on touche la photo pour la changer, un crayon à côté du nom, de la
  description et de la consigne de l'IA pour les modifier, et trois boutons sous l'en-tête : Silence, Classement,
  Ajouter. Tout ce qui concerne l'IA est regroupé.
- Assistants IA branchés sur Bije (Claude, ChatGPT…) : un admin peut leur cacher un groupe (« Agents IA externes »
  dans les infos), et dans une conversation à deux chacun peut le faire. Ils ne la voient plus du tout. L'IA de Bije
  n'est pas concernée.
- Les couleurs et la police choisies par les autres pour leurs bulles sont maintenant masquées par défaut. Pour les
  voir partout : Réglages › « Afficher les styles des autres ». Pour une seule conversation : ses infos, ligne
  « Styles des autres ».
- Expérimental, sur Mac et web : Bije peut te suggérer une réponse en texte gris dans le champ vide,
  générée sur ton appareil, et Tab la reprend. Désactivé par défaut, à activer dans les Réglages.
- Les personnalités de l'IA (venAIr, ratafarAI, boomAIr…) se répètent moins : chacune varie ses expressions d'un
  message à l'autre. venAIr est bien plus vénère, illuminAI enchaîne les théories, bienvAIllant salue « les
  bienveillants », AIntiTang a de nouvelles vannes sur Tang et ratafarAI sort ses classiques du reggae.
- Android : plus besoin de demander le fichier. Bije s'installe et se met à jour avec l'app « App Tester », sur invitation
  par e-mail.

## 2026-10-18

- Sondages dans les conversations : « + » puis « Sondage ». Choisis une ou plusieurs réponses possibles, un vote
  anonyme ou non, une date de clôture, et si les membres peuvent ajouter des réponses. Les résultats bougent en
  direct ; l'auteur ou un admin du groupe peut terminer le sondage.
- Les messages envoyés par l'assistant IA de quelqu'un portent la mention « ✨ via l'IA de … » sous la bulle, et la
  notification le dit aussi. Un assistant ne peut plus inonder les groupes : 3 messages par heure dans une
  conversation, 5 conversations par heure et 20 messages par jour au plus.
- La liste des conversations s'allège : plus de « # » devant les groupes publics, seul le cadenas reste devant les
  groupes privés.
- Les annonces du serveur (nouvelles versions, espace disque) sont signées « bije_app », avec un badge « Bije », et non
  plus par l'IA.

## 2026-10-17

- Branche ton propre assistant IA (Claude, ChatGPT, Cursor…) sur ton compte : ajoute `https://bije.pariente.org/mcp`
  dans l'assistant, puis connecte-toi avec ton nom et ton mot de passe Bije. Il peut lire tes conversations, et
  envoyer ou réagir en ton nom si tu l'autorises. Il apparaît dans « Appareils connectés », d'où tu peux le révoquer.
- Les nouveautés de chaque version sont maintenant annoncées par l'IA dans le groupe « Improve Bije », et affichées
  dans TestFlight.

## 2026-10-16

- Partage vers Bije depuis n'importe quelle app (Safari, Photos, Fichiers…) : liens, textes, photos, vidéos et
  fichiers, sur iPhone, Mac et Android.
- Réagis d'un double tap sur un message (iPhone et Android).
- Mac : sélectionne une partie du texte d'un message pour la copier ; dépose la vignette d'une capture d'écran
  (⇧⌘4) sur une conversation, même dans la liste.
- Web : notifications même l'onglet fermé ; les messages restent lisibles hors ligne ; résumé des non-lus, roi de
  la conversation, classement et « Mes stats » ; profil, appareils connectés, création de groupes, sourdine,
  réactions rapides et bouton « ↓ ».
- Le serveur fait le ménage dans les fichiers qui ne servent plus.

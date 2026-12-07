# Bijou : l'événement ajouté à l'agenda suit le Bijou

Issue : à créer (suite de #253). Spec parent : `docs/superpowers/specs/2026-10-20-bijoux-design.md` (bouton 📅,
« Ajouter un Bijou à mon agenda »).

## Pourquoi

Le 21/10, les premiers utilisateurs des Bijoux voulaient mettre **un** Bijou dans leur agenda, pas s'abonner à un
agenda. Le bouton 📅 « Ajouter à mon agenda » fait ça, mais il crée une copie figée : si l'organisateur change l'heure
la veille, l'agenda garde l'ancienne heure. L'utilisateur veut :

- une notification quand l'heure change (elle existe déjà) ;
- **l'heure mise à jour toute seule dans son agenda**.

L'abonnement à l'« Agenda Bije » (flux webcal) reste dans les Réglages et sera retravaillé à part (#253). Ce document ne
le touche pas.

## Décisions de l'utilisateur (21/10)

1. L'événement n'arrive dans l'agenda **que quand on touche 📅**, jamais à la réponse « Je participe ».
2. Sur iPhone, Mac et Android, l'app peut demander **l'accès complet à l'agenda** la première fois qu'on touche 📅,
   en échange de la mise à jour automatique.
3. Bijou **annulé** ou réponse **« Non »** : l'événement **disparaît** de l'agenda.
4. **Web** : une notification avec un bouton « Mettre à jour dans mon agenda ». Si la mise à jour crée un second
   événement (Google Agenda), son titre le distingue de l'ancien.

## Ce que voient les utilisateurs

### iPhone, Mac, Android

- Première fois sur 📅 : la demande d'accès du système (« Bije souhaite accéder à votre calendrier »), précédée d'une
  phrase qui dit pourquoi : « Pour mettre l'événement à jour tout seul si le Bijou change ». Accès refusé : l'ajout
  marche comme aujourd'hui (copie figée), avec la phrase « Sans accès à l'agenda, l'événement ne suivra pas les
  changements du Bijou. » et un bouton « Ouvrir les Réglages » (le système ne redemande plus après un refus).
- Avec l'accès : l'app crée l'événement elle-même dans l'agenda par défaut de l'appareil. Le 📅 devient « Dans mon
  agenda » (coché), ce qui sert de confirmation (Android affiche aussi « Ajouté à ton agenda » ; iPhone et Mac
  l'annoncent seulement à VoiceOver). Le toucher de nouveau propose « Retirer de mon agenda ».
- Le Bijou change (nom, début, fin, lieu, description) : l'événement est mis à jour sans rien demander. La
  notification de changement d'heure ou de lieu part comme aujourd'hui.
- Bijou annulé, ou je réponds « Non », ou je quitte la discussion (= « Non ») : l'événement est supprimé de l'agenda.
- « Peut-être » : l'événement reste.
- J'ai supprimé l'événement à la main dans mon agenda : l'app ne le recrée pas et le 📅 redevient « Ajouter à mon
  agenda ».
- Le lien Bijou ↔ événement vit **sur l'appareil** : ajouté sur l'iPhone, il est suivi par l'iPhone.
- **Pas de doublon** (choix de Claude) : avant de créer, l'app cherche dans l'agenda un événement qui porte le lien du
  Bijou (son URL, présente dans tout événement ajouté par 📅, ancienne copie figée comprise) et s'y rattache, dans un
  agenda modifiable seulement (jamais l'abonnement « Agenda Bije », qui porte la même URL). Le Mac
  de la même personne, dont l'agenda est synchronisé avec l'iPhone, reprend donc l'événement au lieu d'en écrire un
  second, et l'affiche « Dans mon agenda » dès l'ouverture de la fiche. Même règle sur Android.

### Web

- 📅 garde ses deux voies actuelles (lien Google Agenda, fichier `bijou.ics`). Le navigateur retient que ce Bijou a été
  ajouté, et à quelle version.
- Le Bijou change après l'ajout : la notification (Web Push) de changement propose « Mettre à jour dans mon agenda ».
  Seuls le début et le lieu envoient une notification (comme aujourd'hui) ; un changement de nom, de fin ou de
  description n'apparaît que dans le bandeau de la fiche (choix de Claude : pas de notification de plus pour tous).
  La fiche du Bijou montre aussi un bandeau « Ce Bijou a changé depuis que tu l'as ajouté à ton agenda » avec le même
  bouton (la notification peut ne pas arriver, et Safari n'affiche pas les boutons de notification).
- « Mettre à jour » refait l'ajout par la même voie que la première fois :
  - fichier `.ics` : même `UID`, `SEQUENCE` augmentée, Calendrier d'Apple et Outlook remplacent l'événement ;
  - lien Google : Google crée un second événement, dont le titre porte « (mis à jour) » (« 💎 Les 30 ans de Rob (mis
    à jour) »), pour le distinguer de l'ancien, à supprimer à la main.
- Bijou annulé ou « Non » : le bandeau dit « Ce Bijou est annulé : retire-le de ton agenda » ou « Tu as répondu
  « Non » : retire-le de ton agenda » (un site ne peut rien supprimer).

## Règles

- **Ce qui est suivi** : les champs de l'événement actuel du 📅 (`BijouRules.calendarEvent` et ses équivalents : titre
  « 💎 … », début, fin ou début + 2 h, lieu, description avec le lien du Bijou). Un changement de bannière ou de réglages
  ne touche pas l'agenda.
- **Quand l'app met à jour** : chaque fois que le Bijou change dans le cache local (synchro, événement
  `bijou.changed`, réponse d'une action), et au lancement. La notification sert de réveil quand le système le permet ;
  sans réveil, la mise à jour se fait à la prochaine ouverture de l'app. Pas de promesse de mise à jour app fermée.
- **Version** (choix de Claude) : l'appareil retient, pour chaque Bijou ajouté, l'identifiant de l'événement et une
  empreinte des seuls champs suivis au moment de l'écriture. Il réécrit quand l'empreinte du cache diffère. Pas de
  `sequence` du serveur : elle bouge aussi pour des réponses ou des rôles, que l'agenda ne suit pas. Sur le web, le
  `.ics` porte une `SEQUENCE` tenue par le navigateur (1 au premier ajout, +1 à chaque mise à jour), pour qu'Apple et
  Outlook remplacent l'événement.
- **Bijou disparu du cache** (choix de Claude) : désinvité, devenu invisible pour moi, 404. Comme pour « Non » :
  l'événement est supprimé (le web l'indique dans le bandeau si la fiche s'ouvre encore, sinon rien).
- **Événement disparu** (supprimé à la main, agenda retiré) : le lien est oublié, sans recréer.
- **Accès retiré plus tard** dans les réglages du système : les liens sont gardés, rien n'est écrit ; le 📅 redemande
  l'accès au prochain toucher.

## Ce qui ne change pas

- Serveur : aucune nouvelle route. Seul ajout (réalisation) : le champ `bijou_event` (`changed`, `cancelled`, `invited`,
  `reminder`) dans les notifications Web Push, pour que le web reconnaisse un changement sans lire le texte. Les notifications de changement d'heure ou de lieu et d'annulation existent déjà
  (`bijoux::notify::changed`, `cancelled`), envoyées à toutes les réponses sauf « Non », sauf l'auteur du changement
  (dont l'app est ouverte et met à jour elle-même).
- L'abonnement (Réglages › Agenda Bije) : inchangé, voir #253.

## Laissé au réalisateur

- iPhone et Mac : EventKit avec accès complet (`requestFullAccessToEvents`), remplace l'écran système actuel sur
  iPhone et le fichier `.ics` sur Mac. Stockage du lien dans la base locale (GRDB) ou `UserDefaults`.
- Android : `CalendarContract` avec les permissions `READ_CALENDAR` et `WRITE_CALENDAR`, à la place de l'intention
  d'insertion actuelle ; choix de l'agenda par défaut (le principal visible du compte Google, sinon le premier
  modifiable).
- Web : stockage du « déjà ajouté » (`localStorage`), bouton d'action Web Push là où le navigateur le permet.
- Réveil en arrière-plan (notification silencieuse, travail Android planifié) : au mieux, selon ce que chaque
  plateforme accorde.
- Les tests : la logique « que faire de l'événement » (créer, mettre à jour, supprimer, oublier) est pure et va dans
  les kits, avec des cas partagés dans `contract/cases/`.

## Hors périmètre

- Ajout automatique à la réponse « Je participe ».
- Suivi entre appareils d'une même personne.
- Le flux d'abonnement (#253).

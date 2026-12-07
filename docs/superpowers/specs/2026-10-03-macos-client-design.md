# Client Mac : design

Date : 2026-10-03
Statut : validé le 2026-10-04, mis à jour avec les livraisons des 3 et 4 octobre
Issue : #16. S'appuie sur `2026-10-03-client-parity-design.md` (règles de cohérence entre clients).

## 1. Intention

Une version Mac native de Bije : la même app SwiftUI que l'iPhone, les mêmes fonctionnalités, avec l'ergonomie du Mac (fenêtre à deux colonnes, clavier, fichiers). Distribuée par TestFlight Mac, comme l'iPhone.

Critères de réussite :
- Chaque fonctionnalité de l'iPhone marche sur le Mac : colonne Mac de `docs/fonctionnalites.md` à ✅, ou « sans objet » justifié.
- Une conversation se lit et s'écrit entièrement au clavier (Entrée envoie).
- On est prévenu d'un nouveau message quand Bije n'est pas au premier plan, comme sur l'iPhone.
- L'iPhone ne change pas : mêmes écrans, tests verts.

## 2. Décisions

| Sujet | Décision |
|---|---|
| Projet | Une seule cible `Bije` pour iOS et macOS, même bundle `com.riento.bije`, même schéma `Bije` |
| Version minimale | macOS 14, déjà celle de `BijeKit` |
| Fenêtre | Une fenêtre principale à deux colonnes : liste et conversation. Détails dans un panneau latéral, réglages dans la fenêtre Réglages du Mac (⌘,) |
| Hors premier plan | Fenêtre visible : en direct (WebSocket ouvert) mais rien n'est marqué lu. Fenêtre fermée, réduite, couverte ou écran verrouillé : comme l'iPhone en arrière-plan (section 5, révisée le 2026-10-04) |
| Lecture | Un message n'est marqué lu que si Bije est au premier plan, la fenêtre visible et la conversation affichée |
| Clavier | Entrée envoie, Maj+Entrée et ⌥Entrée vont à la ligne |
| Images | En plus de la photothèque : choix d'un fichier, glisser-déposer, coller. Pas d'appareil photo |
| iPhone | Aucun changement visible. Les différences de plateforme sont isolées dans de petits adaptateurs |

## 3. Projet et code partagé

- `ios/project.yml` : la cible `Bije` déclare `supportedDestinations: [iOS, macOS]` (XcodeGen 2.38 ou plus). Les versions minimales vont dans `options.deploymentTarget` du projet (`iOS: 17.0`, `macOS: 14.0`) : au niveau de la cible, XcodeGen ignore un réglage par plateforme. Le schéma garde son nom, donc le workflow Xcode Cloud existant reste valable.
- Le dossier garde son nom `ios/` : le renommer casserait Xcode Cloud et les scripts. Le README précise qu'il contient l'app Apple (iPhone et Mac).
- `Info.plist` commun : les clés propres à l'iPhone sont ignorées par le Mac. On ajoute `LSApplicationCategoryType`.
- Droits (entitlements) : un fichier propre au Mac (bac à sable, accès réseau sortant, fichiers choisis par l'utilisateur en lecture, `com.apple.developer.aps-environment` pour le push), choisi par un réglage de build conditionnel au SDK.
- Code : les écarts de plateforme vont dans `ios/Bije/Platform/` (retour haptique, presse-papiers, couleurs, image depuis des données, nom de l'appareil, délégué d'application, activité en arrière-plan, appareil photo, geste de glissement pour répondre) et dans des modificateurs neutres pour les réglages propres à iOS (style de titre, emplacement des boutons, type de clavier). Les écrans n'ont pas de `#if os(...)` épars, seuls les conteneurs (section 4) diffèrent.
- `BijeKit` ne change pas, sauf le trousseau : sur Mac, il doit utiliser le trousseau moderne (`kSecUseDataProtectionKeychain`) pour que la session survive aux relances. À vérifier sur un vrai Mac.

## 4. Écrans

- **Racine** : sur Mac, `NavigationSplitView`. À gauche, la liste des conversations (avec la bascule dossiers et récence). À droite, la conversation choisie, ou « Choisis une conversation ». L'iPhone garde sa pile de navigation. Une notification touchée ou une conversation créée change la sélection.
- **Détails de conversation** : panneau latéral (inspecteur), ouvert par un bouton de la barre d'outils.
- **Feuilles** : nouvelle conversation, dossiers, résumé, choix d'emoji, ajout de membre, « qui a réagi » restent des feuilles, avec une taille fixée. La visionneuse photo et l'avatar en grand (#28) deviennent des feuilles à la taille de la fenêtre (le plein écran de l'iPhone n'existe pas sur Mac).
- **Menu d'un message** (#23, appui long façon WhatsApp) : sur Mac, il s'ouvre par un clic droit, par-dessus la conversation et dans la fenêtre plutôt qu'en plein écran. Il garde la barre de réactions rapides et les actions (répondre, copier, modifier, supprimer).
- **Réglages** : la scène Réglages du Mac (⌘,), avec le même contenu que sur l'iPhone.
- **Gestes tactiles** : les glissements (sourdine, retrait d'un membre, suppression d'un dossier, révocation d'un appareil) passent dans le menu contextuel (clic droit). Le glissement d'un message pour y répondre (#25) repose sur un geste UIKit : il n'existe pas sur Mac, « Répondre » reste dans le menu du message. Le tirer-pour-actualiser n'a pas d'équivalent : la synchro est automatique.
- **Recherche dans la liste** (livrée le 4 octobre) : sur iPhone, le champ est dans la barre de navigation ; sur Mac, il se place en haut de la colonne de gauche.
- **Écrans livrés les 3 et 4 octobre** (réactions rapides, « Mes stats », classement et couronne dans les infos du groupe, photo de groupe) : partagés tels quels, seuls leurs réglages propres à iOS passent par les modificateurs neutres.
- **Menus** : ⌘N ouvre une nouvelle conversation, le menu Édition standard donne copier, coller et Emoji et symboles.
- **Textes** : les mentions de l'iPhone ou des gestes tactiles (« touche », « glisse ») deviennent neutres ou propres à chaque plateforme. Les tailles de contrôle pensées pour le doigt sont réduites sur Mac.
- **Liste des messages** : elle est aujourd'hui retournée (`scaleEffect(y: -1)`), ce qui inverse probablement le défilement à la molette et au trackpad. Première tâche du plan : le mesurer. Si c'est confirmé, le Mac affiche la liste à l'endroit, ancrée en bas (`defaultScrollAnchor(.bottom)`), avec les mêmes lignes. Un seul modificateur porte le retournement, neutre sur Mac. L'iPhone ne change pas.

## 5. Hors premier plan et notifications

- **Bije au premier plan** : WebSocket ouvert, temps réel complet (messages, « en train d'écrire », présence). Le serveur n'envoie pas de push à un appareil actif sur le WebSocket (règle des 40 s, contrat écrit section 6). La bannière est masquée si la conversation est affichée, comme sur l'iPhone.
- **Fenêtre visible, une autre app active** (révisé le 2026-10-04, à l'usage) : WebSocket ouvert, les messages arrivent en direct, mais rien n'est marqué lu (`MacForeground.showsLive` / `isForeground`). Le serveur voit l'appareil actif : pas de push vers ce Mac, l'iPhone sonne comme avant.
- **Fenêtre invisible** (fermée, réduite, couverte, écran verrouillé, app quittée) : WebSocket fermé, comme l'iPhone en arrière-plan. Le serveur retire l'appareil des connectés dès la fermeture et envoie les push APNs avec les mêmes règles que pour l'iPhone : sourdine, mentions, titres, badge. Si l'app tourne, la réception du push déclenche aussi une synchro, pour que la fenêtre reste à jour.
- Le passage d'un état à l'autre suit l'activation de l'app (`NSApplication`), pas `scenePhase` dont le sens est flou sur Mac.
- Fermer la fenêtre laisse l'app tourner, et un clic sur l'icône du Dock la rouvre. Quitter (⌘Q) arrête tout, les push arrivent quand même.
- Badge du Dock : le total des non-lus, comme sur l'iPhone.

Option écartée : garder le WebSocket ouvert en arrière-plan et afficher des notifications locales, comme WhatsApp Desktop. Il faudrait recoder dans l'app les règles de notification du serveur (sourdine, mentions, titres). On risquerait aussi des doublons quand la mise en veille des apps par macOS (App Nap) retarde les pings au-delà de 40 s.

Coût du choix retenu : pas de « en train d'écrire » ni de présence quand Bije n'est pas au premier plan, et le Mac doit autoriser les notifications de Bije.

À vérifier sur un vrai Mac dès le début du plan : la bannière APNs quand l'app tourne sans être au premier plan, l'appel de `application(_:didReceiveRemoteNotification:)` dans ce cas, et le badge du Dock.

## 6. Position de lecture

Sur Mac, un message n'est marqué lu que si l'app est au premier plan, la fenêtre visible (ni masquée, ni réduite, ni sous un écran verrouillé) et la conversation affichée, avec la règle actuelle du résumé (`SummaryGate`). La position est réévaluée au retour au premier plan. Sans cette règle, une fenêtre restée ouverte derrière d'autres marquerait comme lus des messages jamais vus. Sur l'iPhone, rien ne change.

## 7. Saisie et images

- **Envoi** : Entrée envoie ; Maj+Entrée et ⌥Entrée insèrent un retour à la ligne. Une saisie en cours de composition (accents par touche morte, méthodes de saisie) n'envoie jamais.
- **Images** : la photothèque reste disponible. S'y ajoutent « Choisir un fichier… » (images seulement), le glisser-déposer sur la conversation et le collage (⌘V) d'une image. Tout passe par l'envoi de photo existant (`sendPhoto`) et `ImagePreparer`, déjà compatible Mac. Plusieurs fichiers donnent un message par image. L'avatar et la photo de groupe acceptent aussi un fichier.
- **Emoji** : la saisie utilise la palette du système (Édition > Emoji et symboles). Le « + » des réactions ouvre la même palette.
- **Appareil photo** (#26, livré sur iPhone) : « sans objet » sur Mac, l'entrée n'apparaît pas.

## 8. Distribution

- **Xcode Cloud** (Justin) : ajouter l'action « Archive, macOS » au workflow TestFlight existant, avec les mêmes déclencheurs (push sur `main` qui touche `ios/`). Le quota de 25 h par mois est partagé avec l'iPhone (voir le commentaire sur #16).
- **`ci_scripts/ci_post_xcodebuild.sh`** : les vérifications s'adaptent à l'archive Mac (`Contents/Info.plist`, clé de droit push propre au Mac).
- **`ios/scripts/testflight.sh`** (secours) : reste limité à l'iPhone. En secours, le Mac s'envoie depuis l'Organizer de Xcode.
- **App Store Connect** (Justin) : ajouter la plateforme macOS à la fiche Bije, ouvrir TestFlight Mac aux groupes « Moi » et « Famille ».
- **Icône** : les tailles Mac sont générées par `ios/scripts/make-appicon.swift`.
- **Serveur** : aucun changement. Même clé APNs, sujet = bundle, environnement de production.

## 9. Tests

- `BijeKit` : `swift test`, qui tourne déjà sur le Mac et couvre la logique des deux plateformes. Les nouvelles règles testables (lecture seulement au premier plan, Entrée envoie ou va à la ligne) y vivent sous forme de petites structures pures.
- Construction de l'app pour iOS et pour macOS (`-destination 'platform=macOS'`).
- Nouvelle cible de tests UI Mac, `BijeMacUITests` : le test de fumée (inscription, groupe, envoi) et les tests à crochets qui ne dépendent pas de l'iPhone (dossiers, mentions, recherche dans la liste). Les tests UI iPhone restent tels quels.
- Prérequis sur ce Mac : XcodeGen n'est pas installé, ni le simulateur iOS. Sans ce dernier, les tests UI iPhone ne tournent pas ici (`xcodebuild -downloadPlatform iOS`, plusieurs Go).
- À la main, sur un vrai Mac, avec le build TestFlight : notifications, badge, photo depuis un fichier, Entrée pour envoyer, session conservée après relance.

## 10. Hors périmètre

- Plusieurs fenêtres (une conversation dans sa propre fenêtre).
- Icône dans la barre des menus, lancement à l'ouverture de session.
- Recherche dans les messages (reste de #31), traitée à part pour tous les clients.
- Ne plus faire sonner l'iPhone quand on écrit depuis le Mac : c'est le comportement actuel du serveur, appareil par appareil. Une issue à part si le besoin se confirme.

## 11. Critères de fin

- Colonne Mac de `docs/fonctionnalites.md` à ✅ ou « sans objet » justifié, pour chaque ligne.
- `swift test` vert, l'app se construit pour iOS et macOS, tests UI Mac verts, tests UI iPhone verts sur une machine équipée du simulateur.
- Un build TestFlight Mac installé et vérifié à la main (section 9).

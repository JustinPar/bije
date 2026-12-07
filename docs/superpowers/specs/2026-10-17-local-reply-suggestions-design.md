# Suggestion de réponse locale (Mac et web) : design

Date : 2026-10-17. Statut : expérimental. Issue : #217 (iPhone : #218, Android : #219).

## Intention

Proposer une réponse courte dans le champ de saisie, générée par le modèle d'IA de l'appareil, sans rien envoyer au
serveur. Sur ordinateur, la suggestion s'affiche en texte gris dans le champ vide, et Tab la reprend, à la façon de
Cursor.

La fonction est expérimentale : l'utilisateur l'active lui-même dans les Réglages. Cela permet de la tester en
production (d'abord par l'auteur de la demande) avant de décider de la suite, notamment de la qualité en français et
de l'éventuelle extension aux mobiles.

## Objectifs

- Une suggestion de réponse, dans les messages directs comme dans les groupes.
- Calcul 100 % local : aucun appel au serveur, aucune donnée nouvelle qui sort de l'appareil.
- Activation manuelle, désactivée par défaut, réglée par appareil.
- Aucun ralentissement perceptible de la saisie.

## Hors périmètre

- iPhone et Android : sur mobile, pas de Tab, et l'interface (pastilles au-dessus du champ) reste à décider. Une
  issue par client manquant (iPhone #218, Android #219), citée dans la PR et dans `docs/fonctionnalites.md`.
- Repli sur le serveur (Ollama) quand l'appareil n'a pas de modèle : la fonction est simplement masquée.
- Plusieurs suggestions au choix, envoi automatique, apprentissage du style de l'utilisateur sur son historique.

## Anti-objectifs (échec même si « ça marche »)

- Un message envoyé sans action explicite de l'utilisateur. Tab remplit le champ, il n'envoie jamais.
- Une saisie qui saccade, ou un Tab qui ne fait plus ce qu'il faisait quand aucune suggestion n'est affichée.
- Un réglage visible sur un appareil qui ne peut pas s'en servir.

## Plateformes et modèles

| Client | Modèle | Condition pour proposer le réglage |
|---|---|---|
| Mac | `FoundationModels` (`SystemLanguageModel.default`) | macOS 26 ou plus (`#available`, la cible reste macOS 14), modèle disponible (`availability == .available`) |
| Web | Prompt API de Chrome (`LanguageModel`) | `LanguageModel` existe et `availability()` (avec les langues `fr` et `en` en entrée et en sortie) ne répond pas `"unavailable"` |
| iPhone | sans objet pour l'instant | #218 ; même app que le Mac, le réglage est compilé pour macOS seulement |
| Android | sans objet pour l'instant | #219 |

Web : la Prompt API est activée par défaut sur Chrome ordinateur depuis la version 148 ; le français est annoncé
(à revérifier au moment du plan). Si `availability()` répond `"downloadable"` ou `"downloading"`, le réglage est
proposé : son activation (un clic, donc un geste utilisateur) lance le téléchargement du modèle, avec un état
« Téléchargement du modèle… » sous l'interrupteur. Safari et Firefox : pas de réglage.

Si, au moment du plan, la Prompt API n'est pas ouverte aux pages web ordinaires (extensions seules, ou essai d'origine
avec jeton) : le lot livre le Mac seul, et le web passe dans une issue. Pas de jeton d'essai d'origine (décision de
l'utilisateur, 2026-10-18).

Le serveur et l'API ne changent pas.

## Réglage

- Dans les Réglages, une ligne « Suggestions de réponse » avec la mention « Expérimental », et une phrase dessous :
  « Une réponse proposée par l'IA de cet appareil. Rien n'est envoyé au serveur. Tab pour la reprendre. »
- Désactivé par défaut. Stocké localement (Mac : `UserDefaults` ; web : `localStorage`), pas côté serveur.
- Visible par tous les utilisateurs dont l'appareil remplit la condition ci-dessus, masqué ailleurs.

## Comportement dans le champ de saisie

Une suggestion est demandée quand toutes ces conditions sont réunies :

- le réglage est activé et le modèle est disponible ;
- une conversation est ouverte, son champ de saisie est vide, aucune photo ni aucun fichier n'attend au-dessus du
  champ (Tab en ferait la légende) et on n'est pas en train de modifier un message ;
- le dernier message de la conversation vient de quelqu'un d'autre (humain ou IA participante) et contient du texte.
  Les messages du compte système (`bije_app` : notes de version, alertes) ne déclenchent rien, et ils ne sont pas lus
  par le modèle (choix du rédacteur). Seuls les types `text`, `image` et `file` comptent : sondages (`poll`), notes
  vocales, messages de type `system` et tout type inconnu sont ignorés, de même qu'un message cité de ces types.

Réponse citée (« Répondre à ») en cours, champ vide : une suggestion est demandée, et elle répond au message cité
plutôt qu'au dernier message (le message cité devient le « Message auquel répondre » du prompt).
Échap fait disparaître d'abord la suggestion, puis, à un second appui, annule la réponse citée comme aujourd'hui
(choix du rédacteur).

Moments : à l'ouverture de la conversation, et à l'arrivée d'un nouveau message des autres pendant qu'elle est
ouverte. Une demande en cours est abandonnée si l'utilisateur tape, change de conversation ou si un nouveau message
arrive (la nouvelle demande la remplace) ; elle sera redemandée au retour sur la conversation. Mac et web ont un
seul centre de suggestions pour toute l'app. La dernière suggestion est gardée par conversation, liée à l'identifiant du
dernier message, pour ne pas la recalculer en revenant sur une conversation inchangée.

Affichage et touches :

- La suggestion s'affiche en gris dans le champ vide, à la place du texte d'invite habituel.
- **Tab** : le champ prend le texte de la suggestion, le curseur à la fin, rien n'est envoyé.
- Taper n'importe quel caractère, coller, ou **Échap** : la suggestion disparaît (jusqu'au prochain message reçu).
- Sans suggestion affichée, Tab garde son comportement actuel (Mac : passe au contrôle suivant, #60 ; web : idem).
- Les menus « @ » et « :émoji » ne s'ouvrent que quand on tape, donc jamais en même temps qu'une suggestion : pas de
  conflit sur Tab.
- Le modèle est lent ou échoue : rien ne s'affiche, aucune erreur visible.

## Ce que lit le modèle

- Consignes, données au modèle à part (Mac : `LanguageModelSession(instructions:)` ; web : `initialPrompts` avec le
  rôle `system`), texte identique sur les deux clients (`ReplySuggestion.instructions` / `INSTRUCTIONS`) :
  « Tu aides « Moi » à répondre dans une messagerie. On te donne le contexte récent, puis le message auquel répondre.
  Écris la réponse de « Moi » à CE message : une seule phrase courte (120 caractères au plus), naturelle, dans la
  langue de la conversation, sans guillemets ni préfixe. Ne répète jamais un message déjà écrit par « Moi ». »
- Prompt, en deux blocs :
  - « Contexte (conversation « titre ») : » suivi des 7 derniers messages lisibles avant le message auquel répondre
    (lui exclu), du plus ancien au plus récent, sous la forme « Nom : texte ». Les messages de l'utilisateur sont
    signés « Moi ». Pièces jointes seules, GIF, notes vocales et messages supprimés sont ignorés ; un message avec
    pièce jointe et texte garde son texte. Chaque texte est coupé à 500 caractères, ses retours à la ligne aplatis.
    Sans aucune ligne de contexte, ce bloc disparaît.
  - « Message auquel répondre : » suivi de ce message : le dernier, ou le message cité quand l'utilisateur répond à
    un message précis (le contexte est alors les 7 derniers messages lisibles hors message cité).
- Pourquoi 7 lignes seulement : le modèle de 3 milliards de paramètres d'Apple se perd dans un contexte long, répond
  à côté ou recopie un ancien message de « Moi » (constaté le 2026-10-19). Un contexte court et le message à
  traiter nommé à part ont donné 5 réponses sur 5 dans le sujet sur des données réelles.
- Sortie : Mac, sortie typée (`@Generable`) ; web, `responseConstraint` (schéma JSON) si disponible, sinon texte brut
  nettoyé.
- Une réponse vide, trop longue, identique au message auquel répondre ou à un message de « Moi » présent dans le
  contexte (sans tenir compte de la casse ni des espaces autour) est jetée.

## Structure du code (orientation)

- La logique pure est partagée par les règles de BijeKit et reprise côté web, comme pour les menus du champ de saisie :
  « faut-il demander une suggestion », construction du texte envoyé au modèle, nettoyage de la réponse.
  Apple : un type dans `BijeKit` (testé avec `swift test`) ; web : `web/src/lib/logic/` (testé avec ses tests).
- Le modèle est derrière une petite interface (un protocole Swift, une fonction TypeScript) pour que les tests
  utilisent un faux modèle.
- Mac : `ComposerView` (texte fantôme et touche Tab, `ios/Bije/Screens/ComposerView.swift`), `SettingsView`.
  Web : `web/src/ui/Composer.svelte`, `web/src/ui/Settings.svelte`.

## Documentation

- `docs/fonctionnalites.md` : une ligne « Suggestion de réponse locale (expérimental) », serveur sans objet
  (« calcul sur l'appareil »), Mac et web ✅, iPhone et Android ❌ avec leurs issues.
- `docs/notes-de-version.md` : une ligne sous « Prochaine version ».
- Pas de changement de contrat d'API.

## Laissé au constructeur

- Le gris exact du texte fantôme et sa troncature s'il dépasse la largeur du champ (une seule ligne visible).
- Le délai éventuel avant de lancer la demande (anti-rebond) et la durée maximale d'attente du modèle.
- La formulation précise de la consigne au modèle, à ajuster sur quelques conversations réelles.

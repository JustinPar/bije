# Android, partie 2 : liste et conversation — plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** La liste des conversations et l'écran de conversation complets, à parité avec l'iPhone (spec, section 5 : liste, conversation, saisie).

**Architecture:** Écrans Compose dans `android/app/src/main/java/com/riento/bije/ui/`, alimentés par les `Flow` de `kit/store/Queries.kt` et les actions de `LiveSession`. Chaque écran reprend son équivalent iPhone (`ios/Bije/Screens/*.swift`, `ios/Bije/Design/*.swift`) : mêmes textes, mêmes règles (venues de `kit/presentation`), ergonomie Android (bouton retour, appui long, menus Material).

**Spec:** `docs/superpowers/specs/2026-10-06-android-client-design.md`

## Global Constraints

- Textes identiques à l'iPhone. Logique dans `:kit` (déjà testée), les écrans ne font qu'afficher et appeler.
- Tests Compose sur la JVM (Robolectric, écran 411×891 dp) avec des données en mémoire (`Store.inMemory()` + `Make`).
- Vérification à la main sur l'émulateur contre le serveur local (`http://10.0.2.2:8080`, Tom ↔ Gérard).

## Review Focus

- Envoi hors ligne : la bulle « en attente » apparaît tout de suite, part au retour du réseau, « Réessayer » sur échec.
- Liste retournée (le plus récent en bas) : l'historique plus ancien se charge en remontant sans sauter.
- Marquage lu seulement app au premier plan et conversation affichée.
- Clavier : la saisie reste visible au-dessus du clavier (`imePadding`).
- Bulles longues, emoji seuls, Markdown, mentions : rendu identique à l'iPhone.

---

### Task 1: Liste des conversations
`ui/list/ConversationListScreen.kt`, `ConversationRow`, badge non-lus, bannière hors ligne, sourdine (appui long : menu sourdine et « Déplacer vers »), bascule Récents / Dossiers, recherche (conversations puis personnes), état vide, tirer pour actualiser. Test : rangées, préfixe « Toi : », pastille, recherche.

### Task 2: Navigation
`ui/MainScreen.kt` : Navigation Compose (liste → conversation → détails ; réglages ; nouvelle conversation), conversation ouverte notée dans `LiveSession.openConversationId`, retour Android.

### Task 3: Bulles
`ui/conversation/MessageBubble.kt`, `MarkdownText.kt` (rendu de `MarkdownDocument` en `AnnotatedString`, mentions surlignées), regroupement en séries, nom coloré dans les groupes, avatar en fin de série, séparateurs de jour, lignes système, message supprimé, « modifié », statut d'envoi (horloge, échec + « Réessayer » / « Supprimer »), « Lu » / « Lu par n », photo (miniature, progression d'envoi), citation touchable. Test : rendu d'une série, statut, Markdown.

### Task 4: Écran de conversation
`ui/conversation/ConversationScreen.kt` : en-tête (avatar, titre, membres ou « en ligne »), `LazyColumn(reverseLayout = true)`, barre « non lus », bouton « dernier message », « écrit… », chargement de l'historique plus ancien en haut, marquage lu, défilement vers une citation.

### Task 5: Saisie
`ui/conversation/Composer.kt` : texte multiligne, suggestions de mentions, réponse en cours (bandeau), envoi, photo (`PickVisualMedia`), appareil photo (`TakePicture` + `FileProvider`), coller une image (`contentReceiver`), « écrit… » envoyé avec `userIsTyping`.

### Task 6: Menu d'un message et réactions
Appui long : menu façon WhatsApp (réactions rapides de `observeQuickReactions`, « + » ouvre le sélecteur emoji `EmojiPickerView`), Répondre, Copier, Modifier (mes messages), Supprimer (mes messages). Glisser vers la droite pour répondre (`SwipeToReply`). Pastilles de réactions sous la bulle ; toucher une pastille : « qui a réagi ».

### Task 7: Visionneuse photo
Plein écran, zoom au pincement, fermer par retour ou glissement.

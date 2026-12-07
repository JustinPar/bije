# Les Bijoux d'une conversation : dans ses infos et dans sa recherche

Date : 2026-11-20. Statut : décidé sur demande directe, livré sans plan séparé, serveur et quatre clients dans une même
PR. Demande :

> Les bijoux qui viennent d'une conversation devraient être visibles sur la fiche d'une conversation. Et lorsqu'on
> cherche dans une conversation ça devrait aussi chercher dans les bijoux enfants.

Suite de `2026-10-20-bijoux-design.md` (un Bijou garde un lien facultatif vers sa **conversation d'origine**,
`origin_conversation_id`) et de `2026-11-05-message-search-design.md` (recherche dans une conversation).

## Décisions

1. **Un Bijou enfant** d'une conversation est un Bijou dont `origin_conversation_id` est cette conversation : créé
   depuis son menu « + », par `/bijou` ou par une suggestion « Qui est chaud ? » qui y est née. **Enfants directs
   seulement** : un Bijou créé depuis la discussion d'un Bijou est l'enfant de cette discussion, pas du groupe
   d'au-dessus. Un Bijou seulement *partagé* dans une conversation n'en est pas l'enfant (sa carte y est, c'est tout).
2. **On ne voit que ce qu'on voit déjà** : la règle de visibilité des Bijoux ne change pas. Être membre de la
   conversation d'origine ne donne pas accès à un Bijou privé où l'on n'est pas invité (il n'apparaît pas dans les
   infos ; sa carte reste « Sur invitation »). De même, la recherche ne parcourt que les discussions de Bijou dont je
   suis membre (« Je participe » ou « Peut-être ») : on n'y lit pas plus qu'en ouvrant la discussion.
3. **Une route serveur pour les infos**, `GET /conversations/{id}/bijoux` : les apps ne gardent pas tous les Bijoux
   (l'onglet les charge par pages, à venir ou passés), filtrer en local serait faux.
4. **La recherche reste une seule requête**, avec un drapeau : `GET /search/messages?…&conversation_id=X&include_bijoux=true`.
   Sans le drapeau, rien ne change (une app plus ancienne ne reçoit jamais de message d'une autre conversation dans
   une recherche de conversation). Les résultats restent triés du plus récent au plus ancien, toutes discussions
   mêlées ; chaque message garde son `conversation_id`.

Hors périmètre : les petits-enfants (récursion), « Demander à l'IA » dans une conversation (cherche toujours dans
celle-ci seule), un lien « Né dans <conversation> » sur la fiche d'un Bijou, les Bijoux seulement partagés.

## Ce que voient les utilisateurs

### Infos de la conversation : section « Bijoux »

- Placée juste après le bloc « Médias, liens et fichiers » (même famille : ce qui est sorti de cette conversation) ;
  sur iPhone et Android, ce bloc garde sa ligne d'enregistrement automatique des photos, la section vient après elle.
  Groupes, conversations à deux, conversation avec soi-même et discussions de Bijou : toute conversation peut être
  une origine.
- Titre **« Bijoux »**. Jusqu'à **3 lignes**, dans l'ordre du serveur : ceux à venir d'abord (le plus proche en
  premier), puis les passés (le plus récent en premier). Une ligne = **la ligne de l'onglet Bijoux** (vignette de la
  bannière avec pastille de date, nom, « Samedi, 21 h · 8 participent », étiquette de mon état : « ✓ J'y vais »,
  « Peut-être », « Non », « À répondre », « Annulé »), le même composant.
- Plus de 3 : une dernière ligne **« Voir les 7 Bijoux »** (avec ›) ouvre une page **« Bijoux »** avec toutes les
  lignes, même ordre (iPhone, Mac, Android : page poussée ; web : sous-page du panneau, comme « Médias, liens et
  fichiers »).
- Toucher (cliquer) une ligne ouvre la fiche du Bijou, comme depuis l'onglet.
- Chargée à l'ouverture des infos ; rechargée quand arrive un `bijou.changed` d'un des Bijoux montrés.
- **Section cachée** tant qu'elle n'a rien reçu, quand la liste est vide, en cas d'erreur (hors ligne compris) et sur
  404 (serveur plus ancien). Pas d'état de chargement ni de message d'erreur : c'est un complément, pas un écran.

### Recherche dans une conversation

- L'app envoie toujours `include_bijoux=true` (seulement pour la recherche d'une conversation ; la recherche globale
  couvre déjà toutes mes conversations).
- **Résultat venu d'un Bijou** (son `conversation_id` n'est pas la conversation ouverte) : la ligne d'auteur devient
  **« 💎 <nom de la discussion> · <auteur> »** (« 💎 Pique-nique · Toi », surnom de l'auteur dans cette discussion
  compris), la date à droite, l'extrait dessous, comme les autres. Le nom est le titre de la discussion connu de l'app
  (le nom du Bijou). Un résultat d'une discussion que l'app ne connaît pas (encore) est omis, comme dans la recherche
  globale.
- **Le toucher** ouvre la discussion du Bijou sur le message, surligné : le chemin d'un résultat de la recherche
  globale. Le mode recherche de la conversation d'origine se ferme.
- **↑ / ↓ et « 3 sur 12 »** ne comptent que les résultats de la conversation ouverte : ↑ et ↓ sautent les résultats
  venus d'un Bijou (en chargeant la page suivante au besoin, comme avant), et le compteur ne les compte pas.
  « 12+ » tant qu'il reste des pages, comme avant.
- Serveur plus ancien : il ignore le paramètre, la recherche reste celle de la conversation seule.

## Serveur

- `GET /conversations/{id}/bijoux` → `{"bijoux":[BijouDto]}` (fixture `contract/fixtures/conversation_bijoux.json`),
  200 au plus, sans pages. Membre requis (403 `not_member`, aussi pour une conversation inconnue). Même règle de
  visibilité que `GET /bijoux` (public ; ou une réponse, « Non » compris ; ou organisateur). Ordre : pas encore passés,
  début croissant ; puis passés, début décroissant ; les annulés à leur date. Code :
  `server/src/bijoux/routes.rs` (`of_conversation`, prédicat `VISIBLE_TO_1` partagé avec `list`).
- `GET /search/messages` : paramètre `include_bijoux` (`true`/`false`, défaut `false`, ignoré sans
  `conversation_id`). `search::find` prend un `Scope` (`All`, `Conversation`, `ConversationAndBijoux`) ; les
  discussions ajoutées passent par le même filtre « je suis membre » que le reste. MCP et « Demander à l'IA » ne
  changent pas.
- Tests : `server/tests/conversation_bijoux_test.rs`, et le contrat (`contract_test.rs`).

## Par client

| | Infos (section, page) | Recherche (appel, ligne, ↑/↓) |
|---|---|---|
| iPhone et Mac | écran d'infos de la conversation, ligne de `BijouxListView` réutilisée | `APIClient.searchMessages(includeBijoux:)`, `MessageSearchModel`, `MessageSearchViews` |
| Web | panneau d'infos, ligne de `BijouxList.svelte` réutilisée | `Api.searchMessages`, `messageSearch.ts`, `ConversationView.svelte` |
| Android | écran d'infos, ligne de `BijouxScreen` réutilisée | `ApiClient.searchMessages`, `MessageSearchSession`, `MessageSearchViews.kt` |

Chaque client teste : le décodage de `conversation_bijoux.json`, la règle des 3 lignes et de « Voir les N Bijoux »
(logique pure), l'envoi de `include_bijoux=true`, et ↑/↓ qui sautent un résultat d'une autre conversation (logique
pure).

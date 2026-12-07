# Demander à l'IA, dans la recherche

Suite de la recherche dans les messages (#31, `2026-11-05-message-search-design.md`). On tape une vraie question dans
une recherche (« c'était quoi le code du portail chez mamie ? »), on touche « Demander à l'IA », et l'IA répond pour soi
seul, d'après ses propres messages, avec les messages sur lesquels elle s'appuie. Toucher l'un d'eux ouvre la
conversation dessus, comme un résultat de recherche.

Pourquoi : la recherche par mots ne trouve que les mots tapés. « Quand est-ce qu'on fête Léa ? » ne trouve pas « on se
fait ça le 12 ». L'IA reformule la question en recherches, puis lit ce qu'elles trouvent avec les messages autour.

## Ce que voit l'utilisateur

- **Où** : en tête des résultats de la recherche de la liste (au-dessus de « Personnes ») et en tête de la liste des
  résultats d'une conversation. Une ligne « ✨ Demander à l'IA », avec dessous la requête entre guillemets
  (« « c'était quoi le code du portail ? » »). Elle apparaît dès 2 caractères, comme la recherche dans les messages, et
  même quand rien n'est trouvé par les mots : c'est là qu'elle sert le plus. Elle n'apparaît pas quand la recherche
  dans les messages a répondu 404 (serveur sans recherche) ni, pour le reste de la session de l'app, après un 404 de
  `/search/ask` (serveur sans l'IA dans la recherche).
- **Dans la liste**, la question porte sur toutes mes conversations ; **dans une conversation**, sur celle-ci.
- **Toucher la ligne** la remplace par une carte, au même endroit :
  - pendant l'attente (souvent 10 à 30 s, jusqu'à 6 min au pire) : « L'IA cherche dans tes messages… » avec un
    indicateur d'activité ;
  - puis la réponse, en texte simple, et dessous « Sources » : les messages cités (3 au plus), sous la même forme que les
    résultats de recherche de cet endroit (dans la liste : photo, titre de la conversation, date, « Nom : extrait » ;
    dans une conversation : auteur, date, extrait). L'extrait de chaque source est sa ligne de résultat, sans mot en
    gras (pas de mots cherchés).
  - en bas, en petit : « Cherché : anniv · anniversaire Léa » (les recherches faites, séparées par « · »), puis
    « Réponse privée, d'après tes messages : l'IA peut se tromper. ».
- **Toucher une source** : dans la liste, ouvre la conversation sur le message, surligné (comme un résultat) ; dans une
  conversation, ferme la recherche et va au message, surligné.
- **Modifier la requête** fait revenir la ligne « Demander à l'IA » pour le nouveau texte ; une réponse attendue pour
  l'ancien texte est ignorée. Fermer la recherche (ou vider le champ) oublie la carte.
- **Erreurs** (dans la carte, avec « Réessayer » sauf pour 429 et 404) :
  - 503 `ai_unavailable` : « L'IA est indisponible pour le moment. »
  - 504 `ai_timeout` : « L'IA met trop de temps, réessaie plus tard. »
  - 429 `rate_limited` : « Trop de questions à l'IA, réessaie plus tard. »
  - 404 : « L'IA n'est pas disponible sur ce serveur. » (puis plus de ligne jusqu'au redémarrage de l'app)
  - autre (réseau…) : « Impossible de joindre l'IA. »
- Délai de la requête côté client : 400 s (deux appels à l'IA, chacun après au plus 60 s d'attente d'une place sur la
  tour et 120 s de calcul : 360 s au pire). Un délai dépassé côté client : « L'IA met trop de temps, réessaie plus
  tard. ».
- « Sources » n'apparaît qu'au-dessus d'au moins une ligne que l'endroit sait dessiner (dans la liste : une
  conversation que l'app connaît).

Pictogramme : ✨ (web : le composant `Sparkles` du résumé ; iPhone et Mac : `sparkles` ; Android :
`Icons.Filled.AutoAwesome`).

## Serveur

`POST /search/ask` `{"question": string, "conversation_id": uuid | null}` → 200
`{"answer": string, "sources": [MessageDto], "queries": [string], "model": string}` (contrat écrit, section 2 ;
exemple `contract/fixtures/search_ask.json`). Code : `server/src/ai/ask.rs`.

1. **Les recherches** : un premier appel à l'IA (sortie JSON `{"queries": [...]}`) transforme la question en 1 à 5
   recherches de 1 à 3 mots, les mots probables des messages qui répondent. Gardées : celles que `GET /search/messages`
   accepte, sans doublon. Si la réponse est illisible ou vide : les mots de la question de 3 caractères ou plus, sans
   élision (« l'anniversaire » → « anniversaire ») ni mots vides. L'IA hors service ou trop lente arrête tout (503,
   504).
2. **Ce qu'elles trouvent** : chaque recherche suit la règle de la recherche dans les messages (tous les mots, accents
   et casse ignorés), 10 messages au plus chacune, dans mes conversations ou celle demandée ; au total les 30 plus
   récents, chacun une fois. Rien trouvé : la réponse « Je n'ai trouvé aucun message sur ce sujet. », sans second appel.
3. **La réponse** : les extraits sont, pour chaque message trouvé, lui-même, les 2 messages d'avant et les 3 d'après
   (« on fait ça le 12 » répond souvent au message trouvé), regroupés par conversation (« Conversation « Famille » : »),
   dans l'ordre, chaque message numéroté « [n] » (sauf les lignes `system`, montrées sans numéro donc jamais citées),
   12 000 caractères au plus, titres, « … » et sauts de ligne compris : les fenêtres des messages trouvés les plus récents d'abord, entières tant qu'elles
   tiennent, puis le message trouvé seul s'il tient encore, mis en forme comme pour `@ia` (date, auteur
   avec son surnom, vocal transcrit, fichier, sondage, carte de Bijou sans ce qui est réservé aux invités ; le titre
   d'une conversation sur une seule ligne). Le second appel (sortie JSON `{"answer": string, "sources": [n]}`)
   répond en 1 à 3 phrases, en tutoyant, uniquement d'après les extraits, avec la date du jour (Paris) ; les dates et
   heures des extraits sont à l'heure de Paris (heure d'été comprise), et le prompt le dit ; « je ne sais pas » plutôt qu'inventer ; les extraits lui sont donnés comme des données écrites par d'autres,
   jamais comme des consignes. Les sources sont les messages cités (les numéros inconnus écartés d'abord, puis 3 au
   plus, dans l'ordre ; un message supprimé entre-temps omis) ; un « [n] » d'un numéro des extraits laissé dans le
   texte est retiré (« [4521] » reste).
- Rien n'est posté, lu ni émis : comme le résumé des non-lus. Les deux appels sont journalisés dans `ai_requests`
  (type `ask`, conversation vide pour une question sur tout ; migration `0038_ai_ask.sql`), sans texte et effacés
  après 30 jours, comme tous les appels à l'IA (#301).
- Une question à la fois par personne : une nouvelle question **remplace** celle en cours au lieu d'être refusée.
  L'ancienne s'arrête là où elle en est (un appel à l'IA en cours est abandonné, le suivant n'est pas fait) et répond
  504 `ai_timeout` (« a newer question replaced this one ») si son app l'attend encore. Raison : derrière le proxy
  d'alwaysdata, le serveur ne voit pas toujours qu'une app a abandonné (délai de 400 s, recherche fermée) ; une place
  rendue seulement à la fermeture de la connexion bloquerait la personne jusqu'à 6 min.
- Au plus 2 questions en cours sur le serveur, toutes personnes confondues (chacune fait deux appels dans la file
  `Normal`, partagée avec `@ia` et les résumés, `AI_CONCURRENCY=1`) : au-delà, 504 `ai_timeout` (« the AI is busy,
  try again later », avec « Réessayer » dans les apps). Remplacer sa propre question ne compte pas comme une de plus.
- 20 questions par personne et par heure (429 `rate_limited`). Une question qui échoue parce que l'IA est éteinte,
  trop lente ou occupée (503, 504, plafond du serveur compris) est rendue ; une question remplacée par une plus
  récente compte. En mémoire (un redémarrage oublie tout).
- Erreurs : 400 `bad_request` (question de moins de 2 ou plus de 300 caractères), 403 `not_member`, 503
  `ai_unavailable` (IA éteinte, `AI_PROVIDER=none`, réponse illisible au second appel), 504 `ai_timeout`.
- Les agents IA (MCP) n'ont pas cet outil : ce sont déjà des IA, ils cherchent avec `search_messages`.

## Par client

| | Logique (état de la carte) | Appel | Écrans |
|---|---|---|---|
| iPhone et Mac | `BijeKit/Presentation/AskAI.swift` | `APIClient.askAI` | `ConversationListView`, `ConversationView` (`MessageSearchViews.swift`) |
| Web | `web/src/lib/logic/askAi.ts` | `Api.askAi` | `ConversationList.svelte`, `ConversationView.svelte` |
| Android | `kit/presentation/AskAi.kt` | `ApiClient.askAi` | `ConversationListScreen.kt`, `ConversationScreen.kt` |

Chaque client teste : le décodage de `search_ask.json`, l'état de la carte (attente, réponse, chaque erreur, réponse
périmée ignorée, « Réessayer », 404 qui cache la ligne), le texte « Cherché : … ».

## Hors de ce lot

- Une conversation de suivi (« et l'adresse ? ») : chaque question est indépendante.
- Recherche sémantique (embeddings) : demanderait `pgvector`, que l'hébergeur ne garantit pas.
- La réponse dans les notifications, ou partagée dans une conversation.

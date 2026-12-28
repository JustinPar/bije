# L'IA du serveur : tous les fournisseurs, avec l'accord des groupes

Date : 2026-12-28. Statut : livré sur le serveur et le web ; iPhone, Mac et Android :
[31](https://github.com/JustinPar/bije/issues/31), [32](https://github.com/JustinPar/bije/issues/32),
[33](https://github.com/JustinPar/bije/issues/33).

## Objectif

Jusqu'ici, l'IA de Bije demandait un Ollama à soi. L'administrateur d'un serveur peut maintenant coller la clé d'un
fournisseur. `@ia` cherche alors sur internet et exécute du code, et le reste de l'IA (résumés, traductions, mémoire,
Bijoux, recherche, vocaux) passe par le même modèle.

## Décisions

| Sujet | Décision |
|---|---|
| Fournisseurs | Anthropic, OpenAI, Google, Mistral, OpenRouter, Vercel AI Gateway, Ollama, tout serveur compatible OpenAI |
| Chemin | un seul : toutes les demandes d'IA passent par l'AI SDK de Vercel |
| Clé | saisie dans « Mon serveur » sur le web ; à défaut, les variables d'environnement |
| Internet | allumé par défaut : la recherche du fournisseur ; pour Ollama et les serveurs compatibles, lecture de pages seulement |
| Code | le bac à sable du fournisseur (Anthropic, OpenAI, Google, Mistral), jamais une machine à nous ; rien pour les autres |
| Accord | un admin par groupe ; jamais les conversations à deux |

Écartés : un bac à sable commun à tous (Vercel Sandbox, E2B), qui aurait ajouté un compte et une facture ; l'accord de
chaque membre, voir « Accord ».

## Architecture

L'AI SDK n'existe qu'en TypeScript et le serveur est en Rust. Le serveur lance donc un petit processus Node, `ai/`, et
lui parle par son entrée et sa sortie standard, une ligne JSON par message.

```
route, tâche de fond ─▶ AiService (service.rs) ─▶ Bridge (bridge.rs) ─▶ ai/bridge.mjs (Node) ─▶ fournisseur
                        réglages, accord,         lance, surveille,      AI SDK, outils,
                        file, plafond du jour     relance                erreurs, nouveaux essais
```

- **Pas de port ouvert, pas de service à installer.** Le processus vit et meurt avec le serveur. Il démarre à la
  première demande et il est relancé après un plantage, avec une attente qui s'allonge jusqu'à une minute.
- **Il ne garde rien.** Chaque demande porte le fournisseur, le modèle et la clé. La clé n'est ni dans ses arguments ni
  dans son environnement, d'où les variables du serveur sont retirées. Il tourne avec le modèle de permissions de Node :
  il ne lit que son propre dossier, n'écrit aucun fichier et ne lance aucun programme.
- **Un seul fichier.** `ai/dist/bridge.mjs` contient ses dépendances ; la release et l'image Docker le posent dans `ai/`,
  à côté du binaire. Il faut Node 22.13 ou plus.
- **Changer de fournisseur ne redémarre rien.** Les demandes en cours finissent avec les anciens réglages.

## Réglages et clé

`GET`, `PUT` et `DELETE /server/ai`, `POST /server/ai/test`, pour l'administrateur du serveur seulement.

- **L'essai** pose une question d'un mot avec les réglages saisis, sans rien enregistrer et sans envoyer le message de
  qui que ce soit. Le web essaie avant d'enregistrer ; après un échec, il montre la raison et les mots du fournisseur, et
  propose « Enregistrer quand même ».
- **La clé** est chiffrée dans la base (AES-256-GCM), liée au fournisseur et à l'adresse pour lesquels elle a été donnée.
  Ce qui l'ouvre est un fichier du serveur (`AI_SETTINGS_KEY_PATH`, droits 600) : une sauvegarde de la base seule ne
  donne pas la clé. Elle n'est jamais renvoyée. Fichier perdu : `key_lost`, il faut la ressaisir.
- **Changer d'adresse ou de fournisseur demande la clé à nouveau** : elle ne part jamais vers une autre adresse.
- **`http://`** n'est accepté que vers un réseau privé.
- **Pas d'outil MCP.** Les agents extérieurs des membres n'ont pas à lire ni à changer la clé du serveur.

Sans réglage enregistré, les variables s'appliquent (`AI_PROVIDER`, `AI_MODEL`, `AI_URL`, `AI_API_KEY`…). L'Ollama d'un
serveur déjà installé continue donc sans rien changer, porte filtrante et proxy compris.

## Accord

**Un service extérieur** est une entreprise qui reçoit ce qu'on demande à l'IA : les fournisseurs du tableau, un serveur
compatible hors du réseau privé, et les modèles « cloud » d'Ollama, même à travers un Ollama local. Un modèle sur une
machine de l'exploitant n'en est pas un : pour lui, rien ne change.

- **Un groupe n'est lu que si l'un de ses admins l'a autorisé**, dans les infos du groupe. Une question le prévient que des
  messages, y compris les anciens, partiront chez ce service. Une ligne dans la conversation l'annonce à tous ; retirer
  l'accord aussi.
- **L'accord vaut pour ce service précis** (`conversations.ai_cloud_provider`). Si le serveur passe à un autre, il faut un
  nouvel accord.
- **Une conversation à deux n'est jamais envoyée** à un service extérieur : ni résumé, ni traduction, ni recherche, ni
  résumé de vocal. Un seul des deux ne peut pas décider pour l'autre.
- Sans accord, `@ia` répond qu'un admin doit d'abord l'autoriser ; les demandes privées répondent 403 `ai_cloud_disabled`.
  Les tâches de fond (mémoire, Bijoux, vocaux) ne font rien. « Demander à l'IA » ne cherche que dans les groupes qui ont
  donné leur accord et dit quand des conversations ont été laissées de côté (`partial`).
- Les lectures filtrent dans la requête SQL. `AiService` vérifie une seconde fois quand la demande sort de la file
  d'attente : il relit les réglages et l'accord de chaque conversation citée. Un changement de fournisseur ou un accord
  retiré pendant l'attente n'envoie rien.
- La discussion d'un Bijou est un groupe : elle a son propre accord.

Limite connue : c'est l'accord d'un admin, pas celui de chaque membre. La règle 5.1.2(i) de l'App Store demande une
permission explicite avant de partager des données personnelles avec une IA tierce : un refus à la validation est
possible, et il faudrait alors un accord par personne.

## Internet et code

Seule une mention (`@ia` et les personnalités) a ces outils. Les résumés, traductions et tâches de fond n'en ont pas.

- **Recherche** : l'outil du fournisseur. Trois sources au plus sont listées sous la réponse.
- **Lecture de pages** (Ollama et compatibles) : seulement les adresses présentes dans la conversation, jamais une adresse
  privée ni une redirection vers elle, taille et durée limitées.
- **Code** : dans le bac à sable du fournisseur. Le groupe ne reçoit que du texte, ni image ni fichier.
- L'administrateur coupe l'un ou l'autre dans « Mon serveur ». Un modèle qui refuse les outils répond sans eux.

Risque accepté : une page web peut contenir des consignes cachées. La consigne du modèle lui dit de les ignorer et de ne
rien mettre des membres dans une recherche ; ce n'est pas une garantie. Les outils ne donnent accès à rien de Bije : au
pire, une réponse est fausse ou un mot de la conversation part dans une adresse.

## Erreurs

`ai/src/errors.ts` ramène les erreurs des fournisseurs à une liste courte. Les nouveaux essais (deux au plus, avec le
délai demandé par le fournisseur) ne servent qu'aux pannes passagères.

| Raison | Exemples | Nouvel essai | `@ia` dit |
|---|---|---|---|
| `quota` | 402, « insufficient_quota », plafond de dépense | non | le crédit est épuisé, l'administrateur doit le recharger |
| `auth`, `model` | 401, 403, modèle inconnu | non | la clé ou le modèle est refusé, l'administrateur doit vérifier « Mon serveur » |
| `rate_limited` | 429 | oui | réessaie dans quelques minutes |
| `overloaded` | 500, 503, 529 | oui | surchargé ou en panne, réessaie |
| `unreachable`, `no_runtime` | réseau, Node absent | oui, sauf Node absent | l'IA est hors ligne |
| `timeout` | plus long que `AI_TIMEOUT_SECS` | non | trop de temps, réessaie |
| `too_long` | contexte dépassé | non | la discussion est trop longue |
| `refused` | filtre de sécurité | non | le service a refusé |
| `malformed`, `rejected` | réponse vide ou illisible, autre refus | non | je n'ai pas réussi |

Le groupe ne voit jamais les mots du fournisseur. L'administrateur voit la dernière erreur dans « Mon serveur », et
`GET /health` dit `ai: "down"`.

**Dépense** : `AI_DAILY_REQUESTS` (1 000 par jour, minuit UTC) arrête les demandes vers un service extérieur. C'est un
garde-fou contre une boucle, pas un budget : le vrai plafond se règle chez le fournisseur. « Mon serveur » montre les
demandes et les jetons des 30 derniers jours.

## Données

Migration `0047_ai_providers.sql`, par ajout seulement : `ai_settings` (une ligne au plus), `ai_usage` (un compteur par
jour), `conversations.ai_cloud_provider`. Un binaire plus ancien les ignore et reprend ses variables : **revenir en arrière
après avoir choisi un fournisseur ici ramène l'IA des variables**.

## Mise en service

`server ai-check` dit si le programme d'IA démarre ; il n'a rien à vérifier sur un serveur sans IA, ni dans « Mon
serveur » ni dans les variables. `release.sh` le lance avant de basculer : sur une machine sans Node
22.13, la nouvelle version est refusée et l'ancienne reste en service, plutôt que de rendre `@ia` muette.

## Tests

- `ai/` : chaque fournisseur joué par un faux serveur (requêtes envoyées, erreurs, nouveaux essais, repli sans outils,
  adresses privées).
- `server/tests/ai_service_test.rs`, `ai_consent_test.rs` ; `ai_bridge_test.rs` lance le vrai programme Node.
- `web/e2e/server-ai.spec.ts` : dans un navigateur, de la clé refusée à la réponse de `@ia`.
- **Pas fait** : un essai avec de vraies clés. L'exécution de code chez Mistral, en particulier, n'a été vérifiée que
  contre sa documentation.

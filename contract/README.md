# Contrat d'API

Exemples JSON de ce que le serveur envoie aux apps, partagés par le serveur et par chaque client
(iPhone, Mac, web et Android). Référence lisible : `docs/superpowers/research/2026-09-30-server-api.md`.

`openapi.json` décrit toute l'API au format OpenAPI 3.1, pour qui écrit un client ou un script : routes,
paramètres, corps, réponses, erreurs, avec ces exemples. **Il est généré depuis le code du serveur, ne pas le
modifier à la main** : `cd server && UPDATE_OPENAPI=1 cargo test --lib openapi` le réécrit. Le serveur sert le sien à
`/openapi.json` (avec sa propre adresse et les exemples intégrés) et le met en page, sans JavaScript, à `/docs/api`
(https://bije.pariente.org/docs/api).

## Qui les vérifie

- Le serveur : `server/tests/contract_test.rs` rejoue de vrais scénarios et compare la forme de chaque réponse
  à son exemple. Mêmes clés, mêmes types JSON, `null` accepté face à n'importe quel type. Dans une liste
  d'événements ou de trames, la comparaison se fait par `type`.
- L'app Apple : les tests de `ios/BijeKit` décodent chaque exemple (`Support/Fixtures.swift`).
- Le web : ses tests Vitest lisent ce même dossier (`web/src/lib/api/fixtures.test.ts`, `web/src/lib/sync/data.test.ts`).
- Android : `android/kit/src/test/.../model/ContractFixturesTest.kt` lit ce même dossier (chemin passé par Gradle).
- La description OpenAPI : utoipa la dérive du code (routes de `routes!`, paramètres et corps des extracteurs,
  schémas des types). `server/src/openapi/check.rs` (`cargo test --lib openapi`) vérifie le reste : le fichier
  commité est le fichier généré, aucune route n'échappe à `routes!`, chaque `Query<…>` est déclaré, et chaque exemple
  respecte le schéma de la réponse qu'il illustre, en lisant tout objet décrit comme fermé (un champ que la dérivation
  manque échoue). `server/tests/contract_test.rs` envoie une requête sans jeton à chaque route : celles que la
  description dit protégées doivent répondre 401, les autres jamais.

## Les clients face à la description

Chaque client confronte ses requêtes à `openapi.json`, sans dépendre d'un client généré :

- Web : `npm run api:types` (dans `web/`) en tire `web/src/lib/api/schema.d.ts` (openapi-typescript, des types
  seulement). Tout appel du client passe par `call()`, typé par ce fichier : une route, une méthode, un paramètre ou
  un champ de corps que le serveur n'a pas est une erreur de `npm run check`, et chaque méthode doit accepter ce que
  le serveur répond. `schema.test.ts` échoue quand le fichier n'est plus celui que donne `openapi.json`.
- Android : `kit/.../net/ContractRequestsTest.kt` appelle chaque méthode de `ApiClient` sur un faux serveur et
  vérifie chaque requête (route, requête, corps construit par `Requests`, jeton) avec `OpenApiOracle.kt`.
- Apple : `ios/BijeKit/Tests/BijeKitTests/ContractRequestsTests.swift`, même chose pour `HTTPAPIClient`
  (`Support/OpenAPIOracle.swift`).

Ces vérificateurs lisent tout objet comme fermé : un champ envoyé que le serveur ne lit pas serait ignoré sans un
mot, c'est donc une erreur. Les apps natives gardent leurs types écrits à la main, tolérants envers un serveur plus
ancien ; les réponses restent vérifiées par les exemples ci-dessus.

## Règles

- Un exemple par format qu'un client lit : réponse HTTP, événement de `/sync`, trame WebSocket.
- Tout changement d'API met à jour, dans la même PR, le contrat écrit, l'exemple concerné, `openapi.json`
  (régénéré) et `web/src/lib/api/schema.d.ts` (`npm run api:types`). Les tests du serveur et du web échouent tant
  que l'exemple ou la description ne correspondent plus.
- Chaque exemple illustre au moins une réponse : la table `server/src/openapi/examples.rs` les rattache.
- Le serveur embarque les exemples : une modification de `contract/fixtures/` seule part en production avec la
  release suivante du serveur (un push sur `main` qui ne touche que `contract/` n'en crée pas).
- L'API ne change que par ajout : nouveaux champs facultatifs ou nullables, aucun champ retiré, renommé ou
  changé de type, aucune route retirée.
- Un client ignore les clés, types d'événements et valeurs qu'il ne connaît pas. Ces cas de robustesse
  restent dans les tests de chaque client, pas ici.

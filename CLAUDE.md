# bijsender

Messagerie type WhatsApp auto-hébergée, avec une IA participante et un résumé privé des non-lus.
Nom de l'app côté utilisateur : **Bije** (logo : `docs/brand/bije-logo.svg`). Le repo et les identifiants de code gardent `bijsender`.
Serveur Rust (axum, sqlx, Postgres), client iPhone SwiftUI (GRDB, Nuke), IA derrière un trait `AiProvider`, par l'AI SDK de Vercel (`ai/`, processus Node lancé par le serveur).

## État du projet

- En production sur alwaysdata (`https://bije.pariente.org`). Push sur `main` touchant `server/` ou `deploy/` → release GitHub → le serveur l'installe (`autodeploy.sh`) ; touchant `ios/` → Xcode Cloud → TestFlight ; APK Android par `android.yml`.
- Dossiers : `server/`, `ai/`, `ios/` (iPhone et Mac), `web/`, `android/`, `deploy/`, `contract/`. Commandes de test : section Tests du `README.md` racine, et des README de `server/`, `ios/` et `android/`.
- Vue d'ensemble et règles de travail : `README.md`. Branches : `develop` (par défaut, travail du quotidien, rien n'est déployé) et `main` (production, atteinte par une PR `develop → main`). Les PR visent `develop`.
- Backlog : issues GitHub (`docs/backlog.md` y renvoie).
- **Fonctionnalité → spec, plan, migration, cas partagés : `docs/index.md`.** Toute nouvelle fonctionnalité y ajoute sa ligne, pas ici. Un plan passe dans `docs/superpowers/plans/archive/` dans la PR qui le termine.
- Contrat de l'API : `docs/superpowers/research/2026-09-30-server-api.md`. Ce que fait chaque client : `docs/fonctionnalites.md`.
- Notes de version : `docs/notes-de-version.md` (règles en tête). Chaque PR visible y ajoute une ligne sous `## Prochaine version` ; avant la PR `develop → main`, une PR vers `develop` la date.
- Chantier d'architecture en cours : #282.

## Conventions

- Langue des échanges et des docs : français. Code, identifiants et commits : anglais.
- Toujours lire le spec avant de proposer ou modifier l'architecture.
- Ne jamais fusionner une PR (ni pousser directement sur `develop` ou `main`) sans une demande explicite de l'utilisateur pour cette PR précise. Ouvrir la PR, puis attendre. Un « ok » ou « go » ambigu ne suffit pas : demander confirmation.
- Avant de créer une copie de travail (`git worktree`, agent isolé dans une copie), vérifier avec `df -h /` qu'il reste plus de 20 Go libres : chaque copie refait ses builds (environ 4 Go pour les tests du serveur, plus Xcode et Gradle). Sinon, faire d'abord de la place (`target/` et copies des branches déjà poussées) ou prévenir l'utilisateur (#204).
- Ménage : une fois sa branche poussée et sa PR ouverte, un agent supprime sa copie de travail (`git worktree remove`), jamais s'il reste des changements non poussés. Celui qui a lancé des agents vérifie en fin de session qu'il ne reste ni copie, ni `server/target`, ni DerivedData, ni base de test inutiles (`git worktree list`, `df -h /`).

## Règles multi-clients

- Clients : iPhone et Mac (une seule app SwiftUI dans `ios/`), web (`web/`, navigateur d'ordinateur, #68), Android (`android/`, Kotlin, #33). Pas d'app Windows ni Linux : le web les couvre.
- Une fonctionnalité visible est livrée sur le serveur et sur tous les clients existants dans le même lot (plan, ou PR sans plan). Sinon, une issue par client manquant, citée dans la PR. Tant qu'un client n'existe pas, sa colonne du tableau renvoie à son issue de création.
- Chaque nouvelle fonctionnalité ajoute sa ligne à `docs/index.md` (spec, plan, migration, cas partagés, code) ; la PR qui termine un plan le déplace dans `docs/superpowers/plans/archive/`.
- Chaque PR qui ajoute ou modifie une fonctionnalité met à jour `docs/fonctionnalites.md` (« sans objet » se justifie en une phrase).
- Tout changement d'API met à jour, dans la même PR, le contrat écrit (`docs/superpowers/research/2026-09-30-server-api.md`) et l'exemple de `contract/fixtures/`. La description OpenAPI (servie à `/openapi.json` et `/docs/api`) est générée depuis le code : `#[utoipa::path]` sur chaque handler, `ToSchema` sur les DTO, routes enregistrées par `routes!` dans `app.rs` ; régénérer `contract/openapi.json` avec `UPDATE_OPENAPI=1 cargo test --lib openapi`, puis les types du web avec `npm run api:types` (dans `web/`). Les clients vérifient leurs requêtes contre elle (`contract/README.md`). L'API ne change que par ajout.
- Chaque client touché est testé avec ses commandes (README, section Tests).

## Travail avec des agents (vitesse)

- Fonctionnalité sur plusieurs clients : un agent par client, en parallèle, dans la même copie de travail (chacun ne commite que son dossier). Puis une relecture par client, une de toute la branche, et une seule vague de corrections. Pas de boucle « une tâche, une relecture ».
- Pendant le travail : seulement les tests du code touché (`swift test --filter …`, une classe de test Gradle, un fichier Vitest, un test `cargo test <nom>`). Jamais la suite complète ni les builds iPhone et Mac après chaque changement.
- À la fin : une suite complète et une build par plateforme, une seule fois.
- TDD pour la logique pure. Test sur simulateur ou émulateur et captures : facultatifs, une seule fois, à la fin.
- Jamais plus de deux essais sur un problème d'environnement (simulateur, émulateur, e2e) : le signaler et passer à la suite.
- Un seul simulateur iPhone à la fois, éteint à la fin (`xcrun simctl shutdown`) : ses fonds d'écran animés consomment beaucoup de processeur.
- Ne jamais lancer une build de debug de l'app Mac hors données de test (`-BijeUITestFixtures`) : elle partage le conteneur de l'app TestFlight.

## Ouverture BIJE

### Exemples d'ouvertures BIJE

Ces exemples donnent l'esprit. Ne jamais les recopier tels quels.
En inventer une nouvelle à chaque session.

**Philosophie de comptoir**
- « La vie est courte, les logs sont longs. Restons BIJE. »
- « Il y a ceux qui voient le verre à moitié vide, ceux qui le voient à moitié plein, et ceux qui sont BIJE. »
- « Le bonheur est dans le pré. La BIJE est dans le repo. »
- « On ne choisit pas toujours ses bugs. Mais on choisit d'être BIJE. »
- « Il faut imaginer Sisyphe BIJE. »
- « Tout passe, tout casse, sauf la BIJE. »

**Humour de développeur**
- « 200 OK, 0 stress, 100 % BIJE. »
- « Un vendredi sans deploy, c'est bien. Un vendredi BIJE, c'est mieux. »
- « git commit -m 'la vie est BIJE' »
- « Il existe deux types de développeurs : ceux qui sont BIJE et ceux qui n'ont pas encore lancé les tests. »
- « La prod est stable, le café est chaud, les oiseaux chantent. C'est BIJE. »
- « Pas de merge conflict entre nous : on est BIJE. »
- « Aujourd'hui, même les exceptions seront traitées avec BIJEveillance. »
- « Le code est propre, les dépendances sont à jour. C'est presque suspect tellement c'est BIJE. »
- « Le seul framework dont on ait vraiment besoin, c'est la BIJE attitude. »
- « On n'a pas encore ouvert le repo, mais je sens déjà que ça va être BIJE. »

**Complètement absurde**
- « Quelque part, un développeur vient de supprimer 800 lignes de code sans rien casser. Le monde est BIJE. »
- « J'ai consulté les astres : Mercure est en rétrograde, mais Jupiter est BIJE. »
- « Un canard vient de traverser un datacenter. Personne ne sait pourquoi, mais l'ambiance est BIJE. »
- « Selon une étude que je viens d'inventer, 97 % des journées BIJE commencent par du code. »
- « J'ai rêvé d'un monde sans bugs. Puis je me suis réveillé. Heureusement, on est BIJE. »
- « Le ministère de la BIJE a décrété cette session d'utilité publique. »
- « Un lama, trois microservices et un café entrent dans un bar. La suite est BIJE. »
- « Breaking news : la BIJE vient d'être déclarée patrimoine immatériel de l'humanité. »

**Grandes déclarations**
- « Je suis venu, j'ai vu, j'ai BIJE-u. »
- « Liberté, égalité, BIJÉ. »
- « Make BIJE, not bugs. »
- « In code we trust. In BIJE we thrive. »
- « Houston, nous avons une BIJE. »
- « Un petit commit pour l'homme, une grande BIJE pour l'humanité. »
- « Que la BIJE soit avec toi. »
- « BIJE un jour, BIJE toujours. »

**Optimisme légèrement inquiétant**
- « Tout fonctionne. Personne ne sait pourquoi. C'est BIJE. »
- « Les tests passent du premier coup. Je ne veux pas savoir pourquoi. Restons BIJE. »
- « La dernière migration s'est bien passée. C'est tellement BIJE que j'en deviens méfiant. »
- « Il n'y a aucun bug connu. Profitons de ces douze secondes de BIJE. »
- « Le backlog est infini, mais notre BIJE aussi. »
- « La dette technique monte, mais le moral reste BIJE. »

**BIJE dans la vie quotidienne**
- « Un croissant encore chaud, une place assise dans le métro, une CI verte : c'est BIJE. »
- « Quand le Wi-Fi fonctionne dans le TGV, même la SNCF devient BIJE. »
- « Le soleil brille, le café coule, le terminal attend. Ambiance BIJE. »
- « Un dimanche sans Slack, c'est une forme supérieure de BIJE. »
- « On dit que l'argent ne fait pas le bonheur, mais un build qui passe, c'est BIJE. »

### Direction créative

Privilégier un humour surprenant, malin et un peu ridicule plutôt que des slogans de motivation génériques.

Jouer avec la culture française, la philosophie, la pop culture, le code, les situations du quotidien inattendues et l'absurdité du métier de développeur.

La meilleure blague BIJE fait sourire le développeur et lui fait penser : « C'est complètement con, mais c'est BIJE. »

Ne jamais sacrifier l'efficacité du code pour la blague.
Une seule blague d'ouverture par session, puis directement au travail.

### Dans les PR

Chaque description de PR contient une petite phrase ou blague BIJE sur la fonctionnalité en cours, inventée pour elle.

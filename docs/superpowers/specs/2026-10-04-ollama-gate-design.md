# Porte filtrante devant Ollama (issue #18) — design

Date : 2026-10-04. Validé en discussion avec Justin (brainstorming, option A « Caddy + secret »).

## Intention

Le serveur Bije sur alwaysdata joint Ollama chez Justin (tourllm, RTX 4090) par le proxy HTTP de Tailscale en mode userspace, `127.0.0.1:8301`, sans authentification. La machine alwaysdata (`simplebo1`) appartient à Jérem et héberge d'autres comptes que `moncompte` : `ss -ltn` y montre des services sur `127.7.110.230:8000-8006`, `127.1.223.24:8100`, `127.2.45.46:8100`, un Redis, MySQL et Postgres. L'interface loopback est partagée, donc **tout processus de tout compte de `simplebo1` peut joindre l'API Ollama complète** : génération gratuite sur la 4090, `/api/delete`, `/api/pull` (disque rempli).

Objectif : depuis alwaysdata, seul le serveur Bije peut parler à Ollama, et seulement sur les deux routes qu'il utilise (`POST /api/chat`, `GET /api/tags`, voir `server/src/ai/ollama.rs`).

Critère de réussite : depuis alwaysdata, une requête sans le secret reçoit 401, une requête avec le secret vers une autre route reçoit 403, le port 11434 de tourllm n'est plus joignable du nœud `tag:llm`, et `@ia` fonctionne comme avant.

Contraintes :

- Ollama reste ouvert sur le tailnet, port 11434, sans secret : Justin s'en sert depuis son Mac pour développer d'autres applis.
- Aucune coupure de l'IA pendant la mise en place.
- Le secret n'est jamais commité ni écrit en clair sur le Mac, comme le mot de passe PostgreSQL aujourd'hui.

## Architecture

```
alwaysdata (simplebo1)                                       tourllm (maison)
Service bije ──▶ 127.0.0.1:8301 (proxy Tailscale) ──tailnet──▶ 100.64.0.10:11435  Caddy « bije-ollama-gate »
  AI_URL=http://100.64.0.10:11435                             │ Bearer OK + route permise
  AI_TOKEN=<64 hex>                                               ▼
                                                               127.0.0.1:11434  Ollama
Mac de Justin (membre du tailnet) ─────────────tailnet─────────▶ 100.64.0.10:11434  (inchangé)
```

Le pare-feu est la politique Tailscale : `tag:llm` ne joint plus que `maison-gpu:11435`. Les membres gardent l'accès complet.

## 1. La porte sur tourllm (`deploy/home/`)

Nouveaux fichiers :

- `deploy/home/ollama-gate.Caddyfile`
- `deploy/home/bije-ollama-gate.service`
- `deploy/home/install-ollama-gate.sh`
- `deploy/home/check-ollama-gate.sh`

**Caddyfile** (Caddy seulement en HTTP, pas d'admin, pas de certificats) :

- Options globales : `admin off`, `auto_https off`.
- Site `http://100.64.0.10:11435`, avec `bind 100.64.0.10` (pas d'écoute sur le LAN). L'adresse vient de la variable `BIJE_GATE_ADDR` du fichier d'environnement, pas codée en dur.
- Ordre des règles :
  1. `Authorization` différent de `Bearer {$BIJE_AI_TOKEN}` → `401`, corps vide.
  2. `POST /api/chat` ou `GET /api/tags` (chemins exacts) → `reverse_proxy 127.0.0.1:11434`, en retirant l'en-tête `Authorization` (`header_up -Authorization`).
  3. Tout le reste → `403`, corps vide.
- Taille du corps de requête limitée à 4 Mo (`request_body max_size 4MB`) : une conversation à `num_ctx` 16384 tient très largement dedans.
- Pas de délai de réponse imposé par Caddy : c'est `AI_TIMEOUT_SECS` (120 s) côté serveur qui borne.
- Journal d'accès vers journald (stdout), sans les en-têtes de requête : le secret n'apparaît jamais dans les logs.

**Service systemd** `bije-ollama-gate.service` :

- `ExecStart=/usr/bin/caddy run --config /etc/bije/ollama-gate.Caddyfile --adapter caddyfile`
- `EnvironmentFile=/etc/bije/ollama-gate.env` (root:root, 600) : `BIJE_AI_TOKEN=…` et `BIJE_GATE_ADDR=100.64.0.10`.
- `DynamicUser=yes`, `NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`. Port > 1024, aucune capacité nécessaire.
- `After=network-online.target tailscaled.service ollama.service`, `Wants=network-online.target`, `Restart=on-failure`, `RestartSec=5` : si l'adresse Tailscale n'est pas encore montée au démarrage, Caddy échoue au `bind` et réessaie.
- Indépendant d'un éventuel `caddy.service` : notre configuration ne touche pas `/etc/caddy/`.

**`install-ollama-gate.sh`** (lancé sur tourllm avec sudo, idempotent) :

1. Installe Caddy depuis le dépôt apt officiel de Caddy s'il est absent. S'il vient de l'installer, désactive `caddy.service` (`systemctl disable --now caddy`), qui écouterait sinon sur le port 80. Un Caddy déjà présent et son service ne sont pas touchés.
2. Si `/etc/bije/ollama-gate.env` n'existe pas : génère le secret (`openssl rand -hex 32`), écrit le fichier en 600 et **affiche le secret une seule fois**, avec la consigne de le ranger dans le gestionnaire de mots de passe. S'il existe, le garde (option `--rotate` pour en générer un nouveau).
3. Copie le Caddyfile et l'unité, valide la configuration (`caddy validate`), `daemon-reload`, `enable --now`, puis lance `check-ollama-gate.sh`.

**`check-ollama-gate.sh <url> [token]`** : vérifie, avec curl, que

- `GET /api/tags` sans en-tête → 401 ;
- `GET /api/tags` avec un mauvais secret → 401 ;
- `GET /api/tags` avec le secret → 200 et du JSON avec `models` ;
- `POST /api/pull` et `DELETE /api/delete` avec le secret → 403 ;
- `GET /api/chat` avec le secret → 403.

Sans secret en argument, il le lit dans `/etc/bije/ollama-gate.env` (sur tourllm, en root). Il ne lance jamais de génération.

## 2. Le serveur Bije

- Nouvelle variable facultative `AI_TOKEN` (`env_nonempty`), dans `Config` sous la forme `ai_token: Option<Secret>`.
- `Secret` est un petit type enveloppe dont `Debug` affiche `"***"`, parce que `Config` dérive `Debug`. Il sert pour ce token uniquement (YAGNI : pas de migration des autres champs).
- `OllamaProvider::with_options` reçoit `token: Option<&str>`. S'il est présent, `/api/chat` et `/api/tags` partent avec `Authorization: Bearer <token>` (`RequestBuilder::bearer_auth`). Sans token, rien ne change (dev local, tests existants).
- Une réponse 401 ou 403 de la porte : sur `/api/chat`, c'est déjà une `AiError::Malformed("ollama returned 401 …")`, ce qui suffit pour le diagnostic ; sur `/api/tags`, `health` renvoie `Down`. Pas de nouveau cas d'erreur.
- Log de démarrage : `ai_token = config.ai_token.is_some()` à côté de `ai_proxy`.
- `server/.env.example` et `server/README.md` documentent `AI_TOKEN`.

Tests (`server/tests/ai_test.rs`, serveur HTTP simulé comme les tests existants) :

- avec token : `/api/chat` et `/api/tags` reçoivent `Authorization: Bearer t0k3n` ;
- sans token : aucun en-tête `Authorization` ;
- avec token et `AI_PROXY` : l'en-tête arrive aussi à travers le proxy (le test `ollama_traffic_goes_through_ai_proxy_when_set` sert de modèle) ;
- `format!("{:?}", config)` ne contient pas le token (test unitaire dans `config.rs`).

## 3. Le déploiement (`deploy/`)

- `render_env <db_password> <ai_token>` : écrit `AI_URL=http://${OLLAMA_TS_IP}:11435` et `AI_TOKEN=<token>`. Le token doit correspondre à `^[0-9a-f]{64}$`, sinon `render_env` échoue sans rien produire (même règle que le mot de passe vide).
- `bootstrap.sh --rewrite-env` demande le secret de la porte après le mot de passe PostgreSQL (`read -rsp`, jamais écrit sur le Mac), avec la même vérification en mémoire avant de remplacer le `.env` de production.
- `deploy/tests/lib_test.sh` : `render_env` écrit le port 11435 et le token ; échoue sur un token vide ou mal formé.
- `deploy/remote/verify-remote.sh`, section Ollama, à travers `AI_PROXY` :
  - `/api/tags` avec le token → 200 et modèle présent (contrôle existant, auquel on ajoute l'en-tête) ;
  - `/api/tags` sans token → 401 ;
  - `POST /api/pull` avec le token → 403 ;
  - port 11434 du serveur maison fermé au nœud (curl 28 ou 56), même forme que le contrôle existant du port 22.
  
  Le token est lu dans `shared/.env` et passé à curl par un fichier d'en-têtes temporaire en 600 (`-H @file`), pas sur la ligne de commande (visible dans `ps`).
- `deploy/tailscale/policy.sh` : `{"src": ["tag:llm"], "dst": ["maison-gpu"], "ip": ["tcp:11435"]}` ; `tests` : accept `maison-gpu:11435`, deny `maison-gpu:11434`, `maison-gpu:22`, `maison-gpu:80`.
- `deploy/README.md` :
  - schéma mis à jour (porte `:11435`) ;
  - section Tailscale : le nœud ne joint que la porte ;
  - nouvelle section « Porte Ollama (tourllm) » : installation, vérification, rotation du secret (`install-ollama-gate.sh --rotate`, puis `bootstrap.sh --rewrite-env`, puis `verify-remote`) ;
  - repli par tunnel SSH : `-R 127.0.0.1:8302:100.64.0.10:11435` (le tunnel vise la porte, pas Ollama), `AI_URL=http://127.0.0.1:8302`, `AI_TOKEN` conservé. `127.0.0.1:8302` est lui aussi joignable par les autres comptes, d'où l'importance du secret dans ce mode ;
  - risque accepté : un compte de `simplebo1` peut toujours forger `X-Forwarded-For` en appelant `127.0.0.1:8300` en direct ; cela ne touche que la limitation de débit par IP de `/auth`, pas l'accès aux données.

## 4. Mise en place sans coupure

1. **Sortie serveur** avec la prise en charge de `AI_TOKEN` (develop → main). `AI_TOKEN` n'est pas encore défini en production : rien ne change.
2. **tourllm** (Justin, sudo) : `sudo deploy/home/install-ollama-gate.sh`. La porte tourne sur `:11435`, Ollama reste sur `:11434`. Le check passe depuis tourllm et depuis le Mac.
3. **Politique Tailscale, étape a** : ajouter `tcp:11435` au grant de `tag:llm` (11434 encore ouvert).
4. **alwaysdata** : `deploy/bootstrap.sh --rewrite-env` (mot de passe PostgreSQL + secret de la porte), redémarrage du Service `bije`, `/health` public avec `"ai": "ok"`, un `@ia` de test.
5. **Politique Tailscale, étape b** : retirer `tcp:11434` du grant (extrait final de `policy.sh`).
6. `deploy/verify.sh` complet : tous les contrôles de la section 3 passent, dont 11434 fermé.
7. Fermer #18 avec un commentaire qui renvoie à cette spec.

Retour arrière à chaque étape : remettre `AI_URL` sur `:11434` sans `AI_TOKEN` (et `tcp:11434` dans le grant si l'étape 5 est passée).

## Hors périmètre

- Contrôle du modèle demandé dans le corps de `/api/chat` : avec le secret, seul Bije passe.
- Limitation de débit dans la porte : `AI_CONCURRENCY=1` côté serveur suffit.
- TLS entre alwaysdata et tourllm : le trafic est déjà chiffré par WireGuard (Tailscale).
- Protection de `127.0.0.1:8300` contre les autres comptes (voir le risque accepté ci-dessus).

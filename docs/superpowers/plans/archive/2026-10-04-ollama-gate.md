# Porte Ollama (issue #18) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Depuis alwaysdata, seul le serveur Bije (avec un secret) peut joindre Ollama chez Justin, et seulement sur `POST /api/chat` et `GET /api/tags`.

**Architecture:** Un Caddy dédié sur tourllm (`bije-ollama-gate.service`) écoute sur l'adresse Tailscale, port 11435, vérifie `Authorization: Bearer <secret>`, transmet les deux routes permises à `127.0.0.1:11434` et refuse tout le reste. Le serveur Bije envoie le secret (`AI_TOKEN`) ; la politique Tailscale ne laisse plus le nœud `tag:llm` joindre que le port 11435. Ollama reste ouvert aux membres du tailnet sur 11434.

**Tech Stack:** Rust (axum, reqwest) pour le serveur ; Bash + Caddy 2.10 + systemd pour la porte ; scripts `deploy/` existants et leurs tests (`deploy/tests/run.sh`).

**Spec:** `docs/superpowers/specs/2026-10-04-ollama-gate-design.md`

## Global Constraints

- Bash : les scripts tournent aussi avec le bash 3.2 de macOS (pas de `${var^^}`, pas de tableaux associatifs).
- Langue : docs et messages affichés en français ; code, identifiants, commentaires de code et commits en anglais (comme le reste de `deploy/` et `server/`).
- Port de la porte : `11435`. Ollama : `127.0.0.1:11434` côté tourllm, inchangé pour le tailnet.
- Routes permises, chemins exacts : `POST /api/chat`, `GET /api/tags`. Sans le bon secret : `401`. Avec le secret, toute autre route : `403`.
- Secret : 64 caractères hexadécimaux minuscules (`openssl rand -hex 32`), regex `^[0-9a-f]{64}$`. Jamais commité, jamais écrit en clair sur le Mac, jamais dans un log, jamais sur une ligne de commande (visible dans `ps`).
- Corps de requête limité à 4 Mo par la porte.
- Sans `AI_TOKEN`, le serveur se comporte exactement comme avant (dev local, tests existants).
- Commits : messages en anglais, terminés par
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01Qctx5qMBkH9iuANUoHmKtQ
  ```
- Vérifications avant chaque commit : `cd server && cargo test && cargo clippy --all-targets -- -D warnings` (tâche 1), `deploy/tests/run.sh` et `shellcheck` sur les scripts touchés (tâches 2 à 4).

## Review Focus

- **Secret vide ou mal formé dans `/etc/bije/ollama-gate.env`** : avec un secret vide, Caddy accepterait `Authorization: Bearer ` ; le lanceur doit refuser de démarrer (test tâche 2).
- **Requête sans secret vers une route permise** : elle ne doit jamais atteindre Ollama, même si Caddy réordonne ses directives ; on le vérifie dans le journal du faux Ollama (test tâche 2).
- **Chemins détournés** (`/api/tags/../pull` envoyé tel quel, `/api/chat/`) : `403` (test tâche 2).
- **Secret dans les journaux** : `Debug` de `Config` (test tâche 1), sortie de Caddy (test tâche 2), `ps` pendant `verify-remote` (en-têtes passés par fichier, tâche 4).
- **Secret mal tapé dans `bootstrap.sh --rewrite-env`** : le `.env` de production reste intact (test tâche 4).

---

### Task 1: Le serveur envoie `AI_TOKEN` à Ollama

**Files:**
- Modify: `server/src/config.rs` (type `Secret`, champ `ai_token`, `from_env`, `for_tests`, test)
- Modify: `server/src/ai/ollama.rs` (champ `token`, paramètre de `with_options`, en-tête sur les deux requêtes)
- Modify: `server/src/ai/mod.rs:112-119` (passe le token)
- Modify: `server/src/main.rs:63` (log de démarrage)
- Modify: `server/tests/ai_test.rs` (nouveaux tests, `fake_proxy` garde l'en-tête complet, appels de `with_options`)
- Modify: `server/tests/ai_env_proxy_test.rs:22` (appel de `with_options`)
- Modify: `server/.env.example`, `server/README.md` (section IA)

**Interfaces:**
- Produces: `bijsender::config::Secret` (`Secret::new(impl Into<String>)`, `Secret::expose(&self) -> &str`, `Debug` = `***`) ; `Config::ai_token: Option<Secret>` ; `OllamaProvider::with_options(base_url: &str, model: &str, concurrency: usize, timeout_secs: u64, num_ctx: u32, proxy: Option<&str>, token: Option<&str>) -> anyhow::Result<Self>` ; variable d'environnement `AI_TOKEN`.

- [ ] **Step 1: Write the failing config test**

Dans `server/src/config.rs`, module `tests`, ajouter :

```rust
    #[test]
    fn ai_token_never_shows_in_debug() {
        let mut c = Config::for_tests("postgres://x".into(), PathBuf::from("/tmp"));
        c.ai_token = Some(Secret::new("t0k3n-very-secret"));
        let dbg = format!("{c:?}");
        assert!(!dbg.contains("t0k3n-very-secret"), "{dbg}");
        assert!(dbg.contains("ai_token: Some(***)"), "{dbg}");
        assert_eq!(c.ai_token.as_ref().unwrap().expose(), "t0k3n-very-secret");
    }
```

- [ ] **Step 2: Write the failing provider tests**

Dans `server/tests/ai_test.rs`, ajouter à l'import axum : `use axum::http::{header::AUTHORIZATION, HeaderMap};`. Puis, après `ollama_concurrency_is_bounded_by_semaphore` :

```rust
#[tokio::test]
async fn ollama_sends_bearer_token_only_when_set() {
    let seen = std::sync::Arc::new(std::sync::Mutex::new(Vec::<Option<String>>::new()));
    let auth = |h: &HeaderMap| h.get(AUTHORIZATION).map(|v| v.to_str().unwrap().to_string());
    let (chat_seen, tags_seen) = (seen.clone(), seen.clone());
    let url = serve(Router::new()
        .route("/api/chat", post(move |headers: HeaderMap| {
            let seen = chat_seen.clone();
            async move {
                seen.lock().unwrap().push(auth(&headers));
                Json(json!({ "message": { "role": "assistant", "content": "ok" }, "done": true }))
            }
        }))
        .route("/api/tags", get(move |headers: HeaderMap| {
            let seen = tags_seen.clone();
            async move {
                seen.lock().unwrap().push(auth(&headers));
                Json(json!({ "models": [] }))
            }
        })))
    .await;

    let with = OllamaProvider::with_options(&url, "m", 1, 5, 16384, None, Some("t0k3n")).unwrap();
    with.complete(simple_request()).await.unwrap();
    assert_eq!(with.health().await, AiHealth::Ok);
    let without = OllamaProvider::new(&url, "m", 1, 5, 16384);
    without.complete(simple_request()).await.unwrap();
    assert_eq!(without.health().await, AiHealth::Ok);

    assert_eq!(
        *seen.lock().unwrap(),
        vec![Some("Bearer t0k3n".to_string()), Some("Bearer t0k3n".to_string()), None, None]
    );
}

#[tokio::test]
async fn gate_refusal_is_reported_not_swallowed() {
    // The gate answers 401 (bad secret) or 403 (route): chat fails as Malformed, health is Down.
    let url = serve(Router::new()
        .route("/api/chat", post(|| async { axum::http::StatusCode::UNAUTHORIZED }))
        .route("/api/tags", get(|| async { axum::http::StatusCode::UNAUTHORIZED })))
    .await;
    let p = OllamaProvider::with_options(&url, "m", 1, 5, 16384, None, Some("wrong")).unwrap();
    match p.complete(simple_request()).await.unwrap_err() {
        AiError::Malformed(msg) => assert!(msg.contains("401"), "{msg}"),
        other => panic!("expected Malformed, got {other:?}"),
    }
    assert_eq!(p.health().await, AiHealth::Down);
}
```

Dans `fake_proxy`, enregistrer l'en-tête HTTP complet au lieu de la seule ligne de requête : remplacer `seen.lock().unwrap().push(request_line);` par `seen.lock().unwrap().push(head.clone());` (la variable `request_line` reste utilisée pour choisir le corps). Puis adapter `ollama_traffic_goes_through_ai_proxy_when_set` et ajouter le test avec token :

```rust
#[tokio::test]
async fn ollama_traffic_goes_through_ai_proxy_when_set() {
    let (proxy, seen) = fake_proxy().await;
    // `.invalid` never resolves: the call can only succeed through the proxy.
    let p = OllamaProvider::with_options("http://ollama.invalid:11434", "m", 1, 5, 16384, Some(&proxy), None).unwrap();
    assert_eq!(p.complete(simple_request()).await.unwrap().content, "via proxy");
    assert_eq!(p.health().await, AiHealth::Ok);
    let lines: Vec<String> = seen.lock().unwrap().iter().map(|h| h.lines().next().unwrap().to_string()).collect();
    assert_eq!(
        lines,
        vec![
            "POST http://ollama.invalid:11434/api/chat HTTP/1.1".to_string(),
            "GET http://ollama.invalid:11434/api/tags HTTP/1.1".to_string(),
        ]
    );
}

#[tokio::test]
async fn bearer_token_crosses_the_ai_proxy() {
    let (proxy, seen) = fake_proxy().await;
    let p = OllamaProvider::with_options("http://ollama.invalid:11435", "m", 1, 5, 16384, Some(&proxy), Some("t0k3n")).unwrap();
    p.complete(simple_request()).await.unwrap();
    assert_eq!(p.health().await, AiHealth::Ok);
    let heads = seen.lock().unwrap().clone();
    assert_eq!(heads.len(), 2);
    for head in heads {
        assert!(
            head.lines().any(|l| l.eq_ignore_ascii_case("authorization: Bearer t0k3n")),
            "no bearer header in {head}"
        );
    }
}
```

Et dans `invalid_ai_proxy_is_a_startup_error`, ajouter le dernier argument `None` :
`OllamaProvider::with_options("http://x:1", "m", 1, 5, 16384, Some("http://bad host:1"), None)`.
Dans `server/tests/ai_env_proxy_test.rs:22`, idem : `..., 16384, None, None).unwrap();`.

- [ ] **Step 3: Run the tests to verify they fail**

Run: `cd server && cargo test --test ai_test ollama_sends_bearer 2>&1 | tail -20`
Expected: erreur de compilation, `with_options` prend 6 arguments et `Secret` n'existe pas.

- [ ] **Step 4: Implement `Secret` and `AI_TOKEN` in the config**

Dans `server/src/config.rs`, après `ApnsConfig` :

```rust
/// A value that must never reach the logs: `Debug` prints `***` (`Config` derives `Debug`).
#[derive(Clone, PartialEq, Eq)]
pub struct Secret(String);

impl Secret {
    pub fn new(value: impl Into<String>) -> Self {
        Self(value.into())
    }

    pub fn expose(&self) -> &str {
        &self.0
    }
}

impl std::fmt::Debug for Secret {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("***")
    }
}
```

Dans `Config`, après `pub ai_proxy: Option<String>,` : `pub ai_token: Option<Secret>,`.
Dans `from_env`, après `ai_proxy: env_nonempty("AI_PROXY"),` : `ai_token: env_nonempty("AI_TOKEN").map(Secret::new),`.
Dans `for_tests`, après `ai_proxy: None,` : `ai_token: None,`.

- [ ] **Step 5: Implement the header in `OllamaProvider`**

Dans `server/src/ai/ollama.rs` : ajouter un champ `token: Option<String>` à `OllamaProvider` (à côté de `client`). `new` passe `None, None` à `with_options`. Nouvelle signature et doc :

```rust
    /// `proxy` is an explicit HTTP proxy for Ollama traffic only (`AI_PROXY`: the Tailscale
    /// userspace proxy in production). Proxy variables from the environment (`HTTP_PROXY`,
    /// `ALL_PROXY`) are always ignored, so setting one never reroutes this client.
    /// `token` (`AI_TOKEN`) is sent as `Authorization: Bearer` to the gate in front of Ollama.
    pub fn with_options(
        base_url: &str,
        model: &str,
        concurrency: usize,
        timeout_secs: u64,
        num_ctx: u32,
        proxy: Option<&str>,
        token: Option<&str>,
    ) -> anyhow::Result<Self> {
```

Dans `Ok(Self { ... })`, ajouter `token: token.map(str::to_string),`. Ajouter dans `impl OllamaProvider` :

```rust
    /// Adds the gate's bearer token when one is configured.
    fn authorized(&self, request: reqwest::RequestBuilder) -> reqwest::RequestBuilder {
        match &self.token {
            Some(token) => request.bearer_auth(token),
            None => request,
        }
    }
```

Dans `complete`, envelopper le builder : `self.authorized(self.client.post(format!("{}/api/chat", self.base_url))).timeout(self.timeout).json(&body).send()`. Dans `health` : `self.authorized(self.client.get(format!("{}/api/tags", self.base_url))).timeout(Duration::from_secs(2)).send()`.

Dans `server/src/ai/mod.rs`, `build_provider`, après `config.ai_proxy.as_deref(),` : `config.ai_token.as_ref().map(crate::config::Secret::expose),`.

Dans `server/src/main.rs`, après `ai_proxy = config.ai_proxy.is_some(),` : `ai_token = config.ai_token.is_some(),`.

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd server && cargo test 2>&1 | grep -E "^test result|FAILED|panicked" ; cargo clippy --all-targets -- -D warnings 2>&1 | tail -3`
Expected: toutes les lignes `test result: ok`, clippy sans avertissement.

- [ ] **Step 7: Document `AI_TOKEN`**

`server/.env.example`, après la ligne `# AI_PROXY=...` :

```
# AI_TOKEN=<64 hex>          # secret of the Ollama gate on tourllm (production; see deploy/README.md)
```

`server/README.md`, section IA, après le point `AI_PROXY` :

```markdown
- `AI_TOKEN` (vide par défaut) : secret de la porte devant Ollama (`deploy/home/`), envoyé en
  `Authorization: Bearer`. En production, `AI_URL` vise la porte (port 11435) et ce secret est
  obligatoire ; sans lui, rien n'est envoyé (Ollama local en direct). Il n'apparaît jamais dans les logs.
```

Et remplacer « En production, il sera joint via Tailscale. » par « En production, c'est la porte filtrante de tourllm (`http://100.64.0.10:11435`), jointe via Tailscale. »

- [ ] **Step 8: Commit**

```bash
git add server/
git commit -m "feat(server): send AI_TOKEN as a bearer token to the Ollama gate"
```
(avec les lignes de fin des Global Constraints)

---

### Task 2: La porte Caddy, son lanceur et son contrôle, testés contre un faux Ollama

**Files:**
- Create: `deploy/home/ollama-gate.Caddyfile`
- Create: `deploy/home/ollama-gate-run.sh` (installé en `/usr/local/bin/bije-ollama-gate`)
- Create: `deploy/home/check-ollama-gate.sh` (installé en `/usr/local/bin/check-ollama-gate`)
- Create: `deploy/checks/fake_ollama.py`
- Create: `deploy/tests/ollama_gate_test.sh`
- Modify: `.github/workflows/server.yml` (installe Caddy avant `deploy/tests/run.sh`)

**Interfaces:**
- Consumes: rien des autres tâches.
- Produces: variables d'environnement de la porte `BIJE_AI_TOKEN` (obligatoire, 64 hex), `BIJE_GATE_ADDR` (obligatoire), `BIJE_GATE_PORT` (défaut 11435), `BIJE_OLLAMA_UPSTREAM` (défaut `127.0.0.1:11434`), `BIJE_GATE_CONFIG` (défaut `/etc/bije/ollama-gate.Caddyfile`), `CADDY` (défaut `caddy`) ; `check-ollama-gate.sh <url> [token]` qui sort `PORTE OK` et code 0, ou `PORTE : N échec(s)` et code 1.

- [ ] **Step 1: Install Caddy locally**

Run: `brew install caddy && caddy version`
Expected: `v2.10.x` (ou plus récent).

- [ ] **Step 2: Write the fake Ollama**

`deploy/checks/fake_ollama.py` :

```python
#!/usr/bin/env python3
"""Fake Ollama for the gate test: answers like Ollama on every route and appends one line per
request to a log: "<METHOD> <path> auth=<Authorization header or None>".
Usage: fake_ollama.py <port> <log file>"""
import http.server
import json
import sys

PORT, LOG = int(sys.argv[1]), sys.argv[2]


class Handler(http.server.BaseHTTPRequestHandler):
    def _reply(self):
        length = int(self.headers.get("content-length") or 0)
        self.rfile.read(length)
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(f"{self.command} {self.path} auth={self.headers.get('authorization')}\n")
        if self.path == "/api/tags":
            payload = {"models": [{"name": "qwen3.5:27b"}]}
        else:
            payload = {"message": {"role": "assistant", "content": "ok"}, "done": True}
        body = json.dumps(payload).encode()
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_GET = do_POST = do_DELETE = _reply

    def log_message(self, *args):
        pass


http.server.HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
```

- [ ] **Step 3: Write the failing gate test**

`deploy/tests/ollama_gate_test.sh` :

```bash
# shellcheck shell=bash # sourced by run.sh
# Test of the Ollama gate (deploy/home/ollama-gate.Caddyfile started by ollama-gate-run.sh) against
# deploy/checks/fake_ollama.py, checked by deploy/home/check-ollama-gate.sh. Needs caddy: skipped
# on the Mac without it (brew install caddy), required in CI.
gate_test() {
  if ! command -v caddy >/dev/null 2>&1; then
    if [ -n "${CI:-}" ]; then ko "porte : caddy absent en CI"; else echo "skip - porte : caddy absent (brew install caddy)"; fi
    return 0
  fi
  local token up gate up_pid gate_pid run code
  token="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  free_port() { python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }
  up="$(free_port)"; gate="$(free_port)"
  run="$DEPLOY_DIR/home/ollama-gate-run.sh"
  quiet() { "$@" >"$TMP/quiet.out" 2>&1; }

  # The runner refuses a missing or malformed secret: an empty one would let "Bearer " through.
  check_fails "lanceur : secret vide refusé" quiet env BIJE_AI_TOKEN= BIJE_GATE_ADDR=127.0.0.1 CADDY=true "$run"
  check_fails "lanceur : secret court refusé" quiet env BIJE_AI_TOKEN=abc BIJE_GATE_ADDR=127.0.0.1 CADDY=true "$run"
  check_fails "lanceur : secret en majuscules refusé" quiet env BIJE_AI_TOKEN="$(tr a-f A-F <<<"$token")" BIJE_GATE_ADDR=127.0.0.1 CADDY=true "$run"
  check_fails "lanceur : adresse absente refusée" quiet env BIJE_AI_TOKEN="$token" BIJE_GATE_ADDR= CADDY=true "$run"
  check "lanceur : réglages valides acceptés" quiet env BIJE_AI_TOKEN="$token" BIJE_GATE_ADDR=127.0.0.1 CADDY=true "$run"

  python3 "$DEPLOY_DIR/checks/fake_ollama.py" "$up" "$TMP/upstream.log" &
  up_pid=$!
  env BIJE_AI_TOKEN="$token" BIJE_GATE_ADDR=127.0.0.1 BIJE_GATE_PORT="$gate" BIJE_OLLAMA_UPSTREAM="127.0.0.1:$up" \
    BIJE_GATE_CONFIG="$DEPLOY_DIR/home/ollama-gate.Caddyfile" HOME="$TMP" XDG_DATA_HOME="$TMP/xdg" XDG_CONFIG_HOME="$TMP/xdg" \
    "$run" >"$TMP/gate.out" 2>&1 &
  gate_pid=$!
  for _ in $(seq 1 50); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' -m 1 "http://127.0.0.1:$gate/")" != 000 ] &&
      [ "$(curl -s -o /dev/null -w '%{http_code}' -m 1 "http://127.0.0.1:$up/")" != 000 ] && break
    sleep 0.2
  done

  check "porte : contrôles complets OK" quiet "$DEPLOY_DIR/home/check-ollama-gate.sh" "http://127.0.0.1:$gate" "$token"
  check "porte : sortie PORTE OK" grep -q "PORTE OK" "$TMP/quiet.out"
  # The check must catch an open Ollama: run it against the fake Ollama directly.
  check_fails "contrôle : détecte un Ollama sans porte" quiet "$DEPLOY_DIR/home/check-ollama-gate.sh" "http://127.0.0.1:$up" "$token"
  code="$(head -c 5000000 /dev/zero | curl -s -o /dev/null -w '%{http_code}' -m 10 -H "Authorization: Bearer $token" --data-binary @- "http://127.0.0.1:$gate/api/chat")"
  check "porte : corps de plus de 4 Mo refusé" eq "$code" 413
  # From here on, the fake Ollama log must hold only the one authorized chat.
  : >"$TMP/upstream.log"

  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $token" -d '{"model":"m"}' "http://127.0.0.1:$gate/api/chat")"
  check "porte : POST /api/chat avec secret transmis" eq "$code" 200
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -d '{"model":"m"}' "http://127.0.0.1:$gate/api/chat")"
  check "porte : POST /api/chat sans secret refusé" eq "$code" 401
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 --path-as-is -H "Authorization: Bearer $token" "http://127.0.0.1:$gate/api/tags/../pull")"
  check "porte : /api/tags/../pull refusé" eq "$code" 403
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $token" -d '{}' "http://127.0.0.1:$gate/api/chat/")"
  check "porte : /api/chat/ refusé" eq "$code" 403
  # Only the one authorized chat reached Ollama, without the secret (stripped by the gate).
  check "porte : seul le chat autorisé atteint Ollama, sans le secret" eq "$(grep -v '^POST /api/chat auth=None$' "$TMP/upstream.log" | head -1)" ""
  check "porte : un seul chat transmis" eq "$(grep -c '^POST /api/chat auth=None$' "$TMP/upstream.log")" 1
  check_fails "porte : secret absent de la sortie de Caddy" grep -qF "$token" "$TMP/gate.out"

  kill "$gate_pid" "$up_pid" 2>/dev/null
  wait "$gate_pid" "$up_pid" 2>/dev/null
  return 0
}
gate_test
```

- [ ] **Step 4: Run it to verify it fails**

Run: `deploy/tests/run.sh 2>&1 | grep -E "porte|lanceur|contrôle|ALL OK|échec"`
Expected: `FAIL` sur les tests `lanceur` et `porte` (fichiers absents).

- [ ] **Step 5: Write the runner**

`deploy/home/ollama-gate-run.sh` (chmod +x) :

```bash
#!/usr/bin/env bash
# Starts the Bije gate in front of Ollama (Caddy, ollama-gate.Caddyfile) after checking its settings.
# Run by bije-ollama-gate.service as /usr/local/bin/bije-ollama-gate, with /etc/bije/ollama-gate.env.
# An empty BIJE_AI_TOKEN would make Caddy accept "Authorization: Bearer ": refuse to start instead.
set -euo pipefail
CONFIG="${BIJE_GATE_CONFIG:-/etc/bije/ollama-gate.Caddyfile}"
[[ "${BIJE_AI_TOKEN:-}" =~ ^[0-9a-f]{64}$ ]] ||
  { echo "BIJE_AI_TOKEN absent ou mal formé (64 caractères hexadécimaux minuscules attendus)" >&2; exit 1; }
[ -n "${BIJE_GATE_ADDR:-}" ] || { echo "BIJE_GATE_ADDR absent (adresse Tailscale de tourllm)" >&2; exit 1; }
exec "${CADDY:-caddy}" run --config "$CONFIG" --adapter caddyfile
```

(Avec `CADDY=true`, le test vérifie seulement les contrôles : `true run --config …` réussit sans rien lancer.)

- [ ] **Step 6: Write the Caddyfile**

`deploy/home/ollama-gate.Caddyfile` (indentation par tabulations, comme le veut `caddy fmt`) :

```
# Bije: filtering gate in front of Ollama on tourllm (issue #18,
# docs/superpowers/specs/2026-10-04-ollama-gate-design.md). Started by ollama-gate-run.sh.
# Only the Bije server (shared secret) gets through, and only to POST /api/chat and GET /api/tags.
{
	admin off
	auto_https off
	persist_config off
}

http://{$BIJE_GATE_ADDR}:{$BIJE_GATE_PORT:11435} {
	bind {$BIJE_GATE_ADDR}

	# Access log without request headers: the secret never shows up in it.
	log {
		output stdout
		format filter {
			wrap json
			fields {
				request>headers delete
			}
		}
	}

	request_body {
		max_size 4MB
	}

	@unauthorized not header Authorization "Bearer {$BIJE_AI_TOKEN}"
	@allowed expression `({method} == "POST" && {path} == "/api/chat") || ({method} == "GET" && {path} == "/api/tags")`

	# route keeps the written order (Caddy would otherwise sort directives): secret, allow list, refusal.
	route {
		respond @unauthorized 401
		reverse_proxy @allowed {$BIJE_OLLAMA_UPSTREAM:127.0.0.1:11434} {
			# Ollama rejects unknown Host headers when it listens on loopback only.
			header_up Host {upstream_hostport}
			header_up -Authorization
		}
		respond 403
	}
}
```

Vérifier la syntaxe : `BIJE_AI_TOKEN=$(printf 'a%.0s' {1..64}) BIJE_GATE_ADDR=127.0.0.1 caddy validate --config deploy/home/ollama-gate.Caddyfile --adapter caddyfile` → `Valid configuration`. Si Caddy signale le bloc `fields` comme obsolète, mettre `request>headers delete` directement dans `format filter { … }` (sans `fields`).

- [ ] **Step 7: Write the check script**

`deploy/home/check-ollama-gate.sh` (chmod +x) :

```bash
#!/usr/bin/env bash
# Checks the Bije gate in front of Ollama from the outside. Never starts a generation.
#   check-ollama-gate.sh <url> [token]      e.g. http://100.64.0.10:11435
# Without a token, reads BIJE_AI_TOKEN from /etc/bije/ollama-gate.env (root on tourllm).
# The secret goes to curl through a 600 header file, never on the command line (visible in ps).
set -uo pipefail
URL="${1:?usage : check-ollama-gate.sh <url> [secret]}"
URL="${URL%/}"
TOKEN="${2:-}"
[ -n "$TOKEN" ] || TOKEN="$(sed -n 's/^BIJE_AI_TOKEN=//p' /etc/bije/ollama-gate.env 2>/dev/null)"
[ -n "$TOKEN" ] || { echo "KO   secret introuvable (argument ou /etc/bije/ollama-gate.env)"; exit 1; }
HDR="$(mktemp)"
trap 'rm -f "$HDR"' EXIT
chmod 600 "$HDR"
printf 'Authorization: Bearer %s\n' "$TOKEN" >"$HDR"

FAILS=0
pass() { echo "OK   $1"; }
fail() { echo "KO   $1"; FAILS=$((FAILS + 1)); }
# expect <code> <name> <method> <path> [curl args...]: the HTTP status must be <code> (000 = unreachable).
expect() {
  local want="$1" name="$2" method="$3" path="$4" got
  shift 4
  got="$(curl -s -o /dev/null -w '%{http_code}' -m 10 -X "$method" "$@" "$URL$path")"
  if [ "$got" = "$want" ]; then pass "$name ($got)"; else fail "$name : $got, attendu $want"; fi
}

expect 401 "sans secret, /api/tags refusé" GET /api/tags
expect 401 "mauvais secret, /api/tags refusé" GET /api/tags -H "Authorization: Bearer not-the-secret"
tags="$(curl -fsS -m 10 -H @"$HDR" "$URL/api/tags" 2>&1)"
if grep -q '"models"' <<<"$tags"; then pass "avec le secret, /api/tags répond"; else fail "avec le secret, /api/tags : $tags"; fi
expect 403 "avec le secret, POST /api/pull refusé" POST /api/pull -H @"$HDR" -d '{}'
expect 403 "avec le secret, DELETE /api/delete refusé" DELETE /api/delete -H @"$HDR" -d '{}'
expect 403 "avec le secret, POST /api/generate refusé" POST /api/generate -H @"$HDR" -d '{}'
expect 403 "avec le secret, GET /api/chat refusé" GET /api/chat -H @"$HDR"

if [ "$FAILS" -eq 0 ]; then echo "PORTE OK"; else echo "PORTE : $FAILS échec(s)"; exit 1; fi
```

- [ ] **Step 8: Run the tests and shellcheck**

Run: `deploy/tests/run.sh 2>&1 | grep -E "FAIL|skip|ALL OK|échec" ; shellcheck deploy/home/*.sh deploy/tests/ollama_gate_test.sh`
Expected: `ALL OK`, aucune ligne `FAIL`, shellcheck muet.

- [ ] **Step 9: Install Caddy in CI**

Dans `.github/workflows/server.yml`, job `test`, juste avant l'étape qui lance `deploy/tests/run.sh` :

```yaml
      - name: Install Caddy (Ollama gate test)
        run: |
          v=2.10.2
          cd "$RUNNER_TEMP"
          curl -fsSLO "https://github.com/caddyserver/caddy/releases/download/v$v/caddy_${v}_linux_amd64.tar.gz"
          curl -fsSLO "https://github.com/caddyserver/caddy/releases/download/v$v/caddy_${v}_checksums.txt"
          sha512sum -c --ignore-missing "caddy_${v}_checksums.txt"
          tar -xzf "caddy_${v}_linux_amd64.tar.gz" caddy
          sudo install caddy /usr/local/bin/caddy
          caddy version
```

GitHub Actions définit `CI=true` : sans Caddy, le test échouerait au lieu d'être sauté.

- [ ] **Step 10: Commit**

```bash
git add deploy/home deploy/checks/fake_ollama.py deploy/tests/ollama_gate_test.sh .github/workflows/server.yml
git commit -m "feat(deploy): Caddy gate in front of Ollama, tested against a fake Ollama"
```

---

### Task 3: Installation de la porte sur tourllm (service systemd + script)

**Files:**
- Create: `deploy/home/bije-ollama-gate.service`
- Create: `deploy/home/install-ollama-gate.sh`
- Modify: `deploy/README.md` (nouvelle section « Porte Ollama (tourllm) », après la section du préchargement `ollama-warmup`, vers la ligne 297)

**Interfaces:**
- Consumes: `deploy/home/ollama-gate.Caddyfile`, `ollama-gate-run.sh`, `check-ollama-gate.sh` (tâche 2) et leurs variables.
- Produces: sur tourllm, `/etc/bije/ollama-gate.env` (600, `BIJE_AI_TOKEN`, `BIJE_GATE_ADDR`), `/etc/bije/ollama-gate.Caddyfile`, `/usr/local/bin/bije-ollama-gate`, `/usr/local/bin/check-ollama-gate`, service `bije-ollama-gate`. Le secret, affiché une fois, est celui que `bootstrap.sh` demande (tâche 4).

Ce script exige root, apt et systemd : il n'a pas de test automatique. Il est vérifié par shellcheck ici, puis par son propre appel à `check-ollama-gate` lors de la mise en production.

- [ ] **Step 1: Write the systemd unit**

`deploy/home/bije-ollama-gate.service` :

```ini
[Unit]
Description=Bije: filtering gate in front of Ollama (POST /api/chat and GET /api/tags, shared secret)
Wants=network-online.target
After=network-online.target tailscaled.service ollama.service

[Service]
EnvironmentFile=/etc/bije/ollama-gate.env
Environment=HOME=/var/lib/bije-ollama-gate
ExecStart=/usr/local/bin/bije-ollama-gate
DynamicUser=yes
StateDirectory=bije-ollama-gate
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
# The Tailscale address may not exist yet at boot: Caddy fails to bind, systemd retries.
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
```

- [ ] **Step 2: Write the install script**

`deploy/home/install-ollama-gate.sh` (chmod +x) :

```bash
#!/usr/bin/env bash
# Installs or updates the Bije gate in front of Ollama on tourllm. Run as root from a copy of deploy/home/:
#   sudo ./install-ollama-gate.sh            install or update, keep the existing secret
#   sudo ./install-ollama-gate.sh --rotate   new secret (then deploy/bootstrap.sh --rewrite-env on the Mac)
# A new secret is printed once: store it in the password manager, bootstrap.sh asks for it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ENVF=/etc/bije/ollama-gate.env
PORT=11435
die() { echo "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "à lancer avec sudo"
case "${1:-}" in ""|--rotate) ;; *) die "usage : install-ollama-gate.sh [--rotate]" ;; esac
for f in ollama-gate.Caddyfile ollama-gate-run.sh check-ollama-gate.sh bije-ollama-gate.service; do
  [ -f "$HERE/$f" ] || die "fichier manquant : $HERE/$f"
done
addr="$(tailscale ip -4 | head -1)"
[ -n "$addr" ] || die "adresse Tailscale introuvable (tailscale ip -4)"

if ! command -v caddy >/dev/null 2>&1; then
  # Official Caddy apt repository (https://caddyserver.com/docs/install#debian-ubuntu-raspbian).
  apt-get install -y debian-keyring debian-archive-keyring apt-transport-https curl gnupg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/gpg.key |
    gpg --yes --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt >/etc/apt/sources.list.d/caddy-stable.list
  chmod o+r /usr/share/keyrings/caddy-stable-archive-keyring.gpg /etc/apt/sources.list.d/caddy-stable.list
  apt-get update
  apt-get install -y caddy
  # The package's own service serves a default site on :80; the gate has its own unit.
  systemctl disable --now caddy
fi

install -d -m 755 /etc/bije
new=0
if [ ! -s "$ENVF" ] || [ "${1:-}" = --rotate ]; then
  token="$(openssl rand -hex 32)"
  new=1
else
  token="$(sed -n 's/^BIJE_AI_TOKEN=//p' "$ENVF")"
fi
(umask 077 && printf 'BIJE_AI_TOKEN=%s\nBIJE_GATE_ADDR=%s\n' "$token" "$addr" >"$ENVF.new")
chmod 600 "$ENVF.new"
mv "$ENVF.new" "$ENVF"

install -m 644 "$HERE/ollama-gate.Caddyfile" /etc/bije/ollama-gate.Caddyfile
install -m 755 "$HERE/ollama-gate-run.sh" /usr/local/bin/bije-ollama-gate
install -m 755 "$HERE/check-ollama-gate.sh" /usr/local/bin/check-ollama-gate
install -m 644 "$HERE/bije-ollama-gate.service" /etc/systemd/system/bije-ollama-gate.service
# Validate with the real settings before (re)starting.
(set -a && . "$ENVF" && set +a && caddy validate --config /etc/bije/ollama-gate.Caddyfile --adapter caddyfile >/dev/null) ||
  die "configuration Caddy invalide : service non redémarré"

systemctl daemon-reload
systemctl enable bije-ollama-gate
systemctl restart bije-ollama-gate
for _ in $(seq 1 20); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' -m 2 "http://$addr:$PORT/")" != 000 ] && break
  sleep 0.5
done
/usr/local/bin/check-ollama-gate "http://$addr:$PORT" "$token"

if [ "$new" = 1 ]; then
  echo
  echo "Nouveau secret de la porte (affiché une seule fois, à ranger dans le gestionnaire de mots de passe) :"
  echo "  $token"
  echo "Puis sur le Mac : deploy/bootstrap.sh --rewrite-env (il le demande après le mot de passe PostgreSQL)."
fi
```

- [ ] **Step 3: Check the scripts**

Run: `shellcheck deploy/home/install-ollama-gate.sh && bash -n deploy/home/install-ollama-gate.sh && echo OK`
Expected: `OK`. Si `systemd-analyze` est disponible (Linux) : `systemd-analyze verify deploy/home/bije-ollama-gate.service` sans erreur autre que l'absence de `/usr/local/bin/bije-ollama-gate`.

- [ ] **Step 4: Document it in the deploy README**

Dans `deploy/README.md`, après le bloc `ollama-warmup` (ligne « Contrôle : `journalctl -u ollama-warmup -n 5` et `ollama ps`. ») :

```markdown
## Porte Ollama (tourllm)

La machine alwaysdata (`simplebo1`) est partagée avec d'autres comptes et son `127.0.0.1` aussi :
n'importe quel compte peut joindre le proxy Tailscale `127.0.0.1:8301`. Le nœud alwaysdata ne joint
donc pas Ollama directement, mais une porte Caddy sur tourllm (`<ip-tailscale>:11435`) qui exige le
secret (`AI_TOKEN` côté serveur) et ne transmet que `POST /api/chat` et `GET /api/tags` à
`127.0.0.1:11434`. Sans secret : 401 ; autre route : 403. Ollama reste ouvert aux membres du tailnet
sur 11434 (tests depuis le Mac). Spec : `docs/superpowers/specs/2026-10-04-ollama-gate-design.md`.

- Installation ou mise à jour (depuis le Mac, `HOME_SSH` de `deploy.env`) :
  `. deploy/deploy.env && scp deploy/home/{ollama-gate.Caddyfile,ollama-gate-run.sh,check-ollama-gate.sh,bije-ollama-gate.service,install-ollama-gate.sh} "$HOME_SSH":/tmp/`
  puis `ssh -t "$HOME_SSH" sudo /tmp/install-ollama-gate.sh`. Au premier passage, le script installe
  Caddy (dépôt apt officiel, son service par défaut est désactivé), génère le secret et **l'affiche une
  seule fois** : le ranger dans le gestionnaire de mots de passe.
- Fichiers : `/etc/bije/ollama-gate.env` (600 : `BIJE_AI_TOKEN`, `BIJE_GATE_ADDR`),
  `/etc/bije/ollama-gate.Caddyfile`, `/usr/local/bin/bije-ollama-gate` (vérifie le secret puis lance
  Caddy), `/usr/local/bin/check-ollama-gate`, service `bije-ollama-gate`.
- Contrôle : `sudo check-ollama-gate http://<ip-tailscale>:11435` sur tourllm (lit le secret dans
  `/etc/bije/ollama-gate.env`), `journalctl -u bije-ollama-gate -n 20`.
- Rotation du secret : `sudo /tmp/install-ollama-gate.sh --rotate` (après avoir recopié les fichiers),
  puis `deploy/bootstrap.sh --rewrite-env` sur le Mac, redémarrage du Service `bije` et
  `deploy/verify.sh`. Entre les deux, `@ia` répond « indisponible ».
```

- [ ] **Step 5: Commit**

```bash
git add deploy/home/bije-ollama-gate.service deploy/home/install-ollama-gate.sh deploy/README.md
git commit -m "feat(deploy): install the Ollama gate on tourllm as a systemd service"
```

---

### Task 4: Déploiement : `.env` avec le secret, vérifications distantes, politique Tailscale

**Files:**
- Modify: `deploy/lib.sh:189-212` (`render_env`)
- Modify: `deploy/bootstrap.sh:35-45` (demande du secret)
- Modify: `deploy/tests/lib_test.sh:43-57`
- Modify: `deploy/tests/bootstrap_test.sh`
- Modify: `deploy/remote/verify-remote.sh:55-69` (section Ollama)
- Modify: `deploy/tailscale/policy.sh`
- Modify: `deploy/README.md` (schéma lignes 8-16, section Tailscale lignes 248-252, repli lignes 260-285, risque accepté)

**Interfaces:**
- Consumes: `AI_TOKEN` côté serveur (tâche 1) ; la porte sur `:11435` avec 401/403 (tâches 2 et 3).
- Produces: `render_env <db_password> <ai_token>` (échoue, sans rien écrire, si le token ne correspond pas à `^[0-9a-f]{64}$`) ; `.env` de production avec `AI_URL=http://${OLLAMA_TS_IP}:11435` et `AI_TOKEN=<token>`.

- [ ] **Step 1: Write the failing `render_env` tests**

Dans `deploy/tests/lib_test.sh`, remplacer `ENV_OUT="$(render_env "p@ss:w/rd\$x'y")"` par :

```bash
TOK=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
ENV_OUT="$(render_env "p@ss:w/rd\$x'y" "$TOK")"
```

Remplacer la ligne `check "AI_URL via Tailscale" …` par :

```bash
check "AI_URL vers la porte Ollama (11435) via Tailscale" has_line "AI_URL=http://100.101.102.103:11435"
check "AI_TOKEN de la porte" has_line "AI_TOKEN=$TOK"
check_fails "render_env échoue sans secret de la porte" eval 'render_env secret >/dev/null 2>&1'
check_fails "render_env échoue sur un secret court" eval 'render_env secret abc123 >/dev/null 2>&1'
check_fails "render_env échoue sur un secret en majuscules" eval 'render_env secret "$(tr a-f A-F <<<"$TOK")" >/dev/null 2>&1'
check "render_env : secret mal formé, rien d'écrit" test -z "$(render_env secret abc 2>/dev/null)"
```

Dans les deux tests `nopython` qui suivent, ajouter `"$TOK"` comme second argument de `render_env` (`render_env secret "$TOK"`), pour qu'ils échouent bien à cause de python3 et pas du secret.

- [ ] **Step 2: Write the failing bootstrap tests**

Dans `deploy/tests/bootstrap_test.sh`, ajouter avant `run_bootstrap()` : `TOK=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef`. Dans `run_bootstrap`, remplacer `printf 's3cret\n'` par `printf 's3cret\n%s\n' "${BOOT_TOKEN-$TOK}"` et mettre à jour son commentaire (« types the password "s3cret" then the gate secret (BOOT_TOKEN, default $TOK) on stdin »). Après `check "bootstrap : .env écrit avec DATABASE_URL" …` :

```bash
check "bootstrap : .env avec le secret de la porte" grep -qx "AI_TOKEN=$TOK" "$envfile"
```

Et à la fin du fichier :

```bash
cp "$envfile" "$TMP/env.before"
check_fails "bootstrap : secret de la porte mal formé" eval 'BOOT_TOKEN=not-hex run_bootstrap -- --rewrite-env'
check "bootstrap : secret mal formé, message clair" grep -qF ".env non généré : rien n'a été modifié" "$TMP/boot.out"
check "bootstrap : secret mal formé, .env de production intact" cmp -s "$envfile" "$TMP/env.before"
check_fails "bootstrap : secret de la porte vide" eval 'BOOT_TOKEN= run_bootstrap -- --rewrite-env'
check "bootstrap : secret vide, .env de production intact" cmp -s "$envfile" "$TMP/env.before"
check_fails "bootstrap : secret absent du terminal" grep -qF "$TOK" "$TMP/boot.out"
```

- [ ] **Step 3: Run them to verify they fail**

Run: `deploy/tests/run.sh 2>&1 | grep -E "^FAIL" `
Expected: `FAIL` sur « AI_URL vers la porte », « AI_TOKEN de la porte », « render_env échoue sans secret … », « .env avec le secret de la porte », « secret de la porte mal formé ».

- [ ] **Step 4: Implement `render_env` and the bootstrap prompt**

Dans `deploy/lib.sh`, commentaire et début de `render_env` :

```bash
# render_env <db_password> <ai_token>: prints the production .env (uses REMOTE_ROOT DB_HOST DB_NAME DB_USER
# OLLAMA_TS_IP and SHUTDOWN_GRACE_SECS, default 30). The password is percent-encoded and the URL single-quoted
# (no `$` expansion by dotenvy). <ai_token> is the Ollama gate's secret (64 lowercase hex characters, printed by
# deploy/home/install-ollama-gate.sh). Fails, printing nothing, when the encoding fails or the secret is malformed.
render_env() {
  local pw
  [[ "${2:-}" =~ ^[0-9a-f]{64}$ ]] ||
    { echo "render_env : secret de la porte Ollama absent ou mal formé (64 caractères hexadécimaux)" >&2; return 1; }
```

(garder le reste du corps tel quel) et dans le heredoc, remplacer `AI_URL=http://${OLLAMA_TS_IP}:11434` par :

```
AI_URL=http://${OLLAMA_TS_IP}:11435
AI_TOKEN=$2
```

Dans `deploy/bootstrap.sh`, en-tête : remplacer « The DB password is typed here and never written on the Mac. » par « The DB password and the Ollama gate secret are typed here and never written on the Mac. » et « rewrite shared/.env (asks the password again) » par « rewrite shared/.env (asks the password and the gate secret again) ». Puis, dans la branche qui écrit le `.env` :

```bash
  read -rsp "Mot de passe PostgreSQL de $DB_USER : " DB_PASSWORD
  echo
  [ -n "$DB_PASSWORD" ] || die "mot de passe vide"
  read -rsp "Secret de la porte Ollama (affiché par install-ollama-gate.sh sur tourllm) : " AI_TOKEN
  echo
  # Built and checked in memory first: a failed render must never replace the production .env.
  content="$(render_env "$DB_PASSWORD" "$AI_TOKEN")" || die ".env non généré : rien n'a été modifié sur le serveur"
  unset DB_PASSWORD AI_TOKEN
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `deploy/tests/run.sh 2>&1 | tail -3 ; shellcheck deploy/lib.sh deploy/bootstrap.sh deploy/tests/*.sh`
Expected: `ALL OK`, shellcheck muet.

- [ ] **Step 6: Update the remote checks**

Dans `deploy/remote/verify-remote.sh`, remplacer le bloc qui va de `proxy="$(get AI_PROXY)"; …` jusqu'au `esac` du contrôle du port 22 par :

```bash
proxy="$(get AI_PROXY)"; ai_url="$(get AI_URL)"; model="$(get AI_MODEL)"; token="$(get AI_TOKEN)"
[ -n "$token" ] && pass "AI_TOKEN présent" || fail "AI_TOKEN absent (porte Ollama : deploy/bootstrap.sh --rewrite-env)"
# The secret goes to curl through a 600 header file, never on the command line (visible in ps).
hdr="$(mktemp)"
trap 'rm -f "$hdr"' EXIT
chmod 600 "$hdr"
printf 'Authorization: Bearer %s\n' "$token" >"$hdr"
tags="$(curl -fsS -m 10 -x "$proxy" -H @"$hdr" "$ai_url/api/tags" 2>&1)"
if python3 -c 'import json,sys; names=[m["name"] for m in json.loads(sys.argv[1])["models"]]; sys.exit(0 if sys.argv[2] in names else 1)' "$tags" "$model" 2>/dev/null; then
  pass "Ollama via la porte et le proxy Tailscale, $model présent"
else
  fail "Ollama via $proxy : $tags"
fi
code="$(curl -s -o /dev/null -w '%{http_code}' -m 10 -x "$proxy" "$ai_url/api/tags")"
[ "$code" = 401 ] && pass "porte Ollama : sans secret, refusé (401)" || fail "porte Ollama : sans secret, code $code (attendu 401)"
code="$(curl -s -o /dev/null -w '%{http_code}' -m 10 -x "$proxy" -H @"$hdr" -X POST -d '{}' "$ai_url/api/pull")"
[ "$code" = 403 ] && pass "porte Ollama : /api/pull refusé (403)" || fail "porte Ollama : /api/pull, code $code (attendu 403)"
host="${ai_url#http://}"; host="${host%%:*}"
for port in 22 11434; do
  curl -s -o /dev/null -m 5 -p -x "$proxy" "http://$host:$port/"
  rc=$?
  # 28 = timeout (packets dropped by the ACL), 56 = CONNECT tunnel refused: either way the port is closed to the node.
  case "$rc" in
    28|56) pass "port $port du serveur maison inaccessible depuis le nœud alwaysdata (curl $rc)" ;;
    *) fail "port $port du serveur maison : curl code $rc (joignable : ACL trop large ?)" ;;
  esac
done
```

Run: `shellcheck deploy/remote/verify-remote.sh && bash -n deploy/remote/verify-remote.sh && echo OK`
Expected: `OK`.

- [ ] **Step 7: Update the Tailscale policy snippet**

Dans `deploy/tailscale/policy.sh` : remplacer le commentaire « Le nœud alwaysdata, tagué, ne profite plus de « tout vers tout » et ne joint qu'Ollama. » par « Le nœud alwaysdata, tagué, ne profite plus de « tout vers tout » et ne joint que la porte Ollama (11435). », la règle `tag:llm` par :

```
    // Le nœud alwaysdata ne joint que la porte filtrante devant Ollama (deploy/home/ollama-gate.Caddyfile).
    {"src": ["tag:llm"], "dst": ["maison-gpu"], "ip": ["tcp:11435"]},
```

et le bloc `tests` par :

```
  "tests": [
    {"src": "tag:llm", "accept": ["maison-gpu:11435"], "deny": ["maison-gpu:11434", "maison-gpu:22", "maison-gpu:80"]},
  ],
```

Run: `deploy/tailscale/policy.sh | grep -E "1143[45]"` (lit `OLLAMA_TS_IP` dans `deploy/deploy.env`, local et ignoré par git)
Expected: la règle `tcp:11435` et le `deny` qui contient `maison-gpu:11434`.

- [ ] **Step 8: Update the deploy README**

Dans `deploy/README.md` :

1. Schéma (lignes 8-16) : remplacer la ligne `serveur maison 100.64.0.10:11434   Ollama` par
   `serveur maison 100.64.0.10:11435   porte Caddy (secret) ──▶ 127.0.0.1:11434 Ollama`.
2. Section Tailscale, point « Politique du tailnet » : « le nœud alwaysdata ne joint que le port 11434 du serveur maison » devient « le nœud alwaysdata ne joint que la porte Ollama, port 11435 du serveur maison (voir « Porte Ollama (tourllm) ») ».
3. Repli par tunnel SSH : dans l'unité `bije-tunnel`, `-R 127.0.0.1:8302:127.0.0.1:11434` devient `-R 127.0.0.1:8302:100.64.0.10:11435` ; après « `AI_URL=http://127.0.0.1:8302` et supprimer la ligne `AI_PROXY` », ajouter « (garder `AI_TOKEN` : `127.0.0.1:8302` est lui aussi joignable par les autres comptes de la machine, seul le secret protège Ollama) ».
4. À la fin de la section « Porte Ollama (tourllm) » (tâche 3), ajouter :

```markdown
- Risque accepté : un autre compte de la machine peut appeler `127.0.0.1:8300` en direct et y forger
  `X-Forwarded-For`. Cela ne touche que la limitation de débit par IP de `/auth` (la clé serait fausse),
  pas l'accès aux données, qui exige un jeton de session.
```

- [ ] **Step 9: Run everything and commit**

Run: `deploy/tests/run.sh 2>&1 | tail -2 ; shellcheck deploy/*.sh deploy/remote/*.sh deploy/tailscale/*.sh deploy/home/*.sh`
Expected: `ALL OK`, shellcheck muet.

```bash
git add deploy/
git commit -m "feat(deploy): production .env, checks and tailnet policy go through the Ollama gate"
```

---

## Mise en production (manuelle, avec Justin, après la fusion dans develop puis main)

Pas une tâche pour un sous-agent : chaque étape touche la production et attend Justin.

1. **Sortie serveur** (PR develop → main). `AI_TOKEN` n'est pas encore en production : rien ne change. Attendre l'installation automatique (~10 min) et `/health` public `"ai": "ok"`.
2. **tourllm** (Justin, sudo) : copier les fichiers et lancer `sudo /tmp/install-ollama-gate.sh` (README, « Porte Ollama »). `PORTE OK` attendu ; ranger le secret affiché. Depuis le Mac : `deploy/home/check-ollama-gate.sh http://100.64.0.10:11435 <secret>` → `PORTE OK`.
3. **Politique Tailscale, étape a** (admin Tailscale) : grant `tag:llm` avec `"ip": ["tcp:11434", "tcp:11435"]`, `tests` avec seulement `accept: ["maison-gpu:11434", "maison-gpu:11435"]` et `deny: ["maison-gpu:22", "maison-gpu:80"]`.
4. **alwaysdata** : `deploy/bootstrap.sh --rewrite-env` (mot de passe PostgreSQL puis secret), redémarrer le Service `bije`, `/health` public `"ai": "ok"`, un `@ia` de test dans une conversation.
5. **Politique Tailscale, étape b** : fusionner l'extrait final de `deploy/tailscale/policy.sh` (11435 seul, `deny` 11434).
6. `deploy/verify.sh` : tous les contrôles passent, dont « porte Ollama : sans secret, refusé (401) », « /api/pull refusé (403) » et « port 11434 … inaccessible ».
7. Fermer #18 avec un commentaire qui renvoie à la spec et au plan.

Retour arrière à chaque étape : `.env` avec `AI_URL=http://100.64.0.10:11434` sans `AI_TOKEN` (à la main sur le serveur, `chmod 600` conservé) et `tcp:11434` dans le grant si l'étape 5 est passée.

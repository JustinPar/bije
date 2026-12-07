# Déploiement automatique du serveur — plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** chaque push sur `main` qui touche `server/` ou `deploy/` est testé, compilé et publié par GitHub Actions, puis installé tout seul sur alwaysdata en moins de 5 minutes, avec retour arrière automatique.

**Architecture:** modèle « pull ». GitHub Actions (Linux, gratuit) lance `cargo test` et les tests des scripts, compile le binaire avec le `deploy/build.sh` existant, l'emballe (`deploy/package.sh`) et le publie comme release GitHub `server-<build id>`. Sur alwaysdata, une tâche planifiée lance toutes les 2 minutes `~/bije/current/autodeploy.sh`, qui interroge l'API GitHub avec un jeton en lecture seule, télécharge la release la plus récente qu'il n'a pas encore traitée, vérifie sa somme SHA-256 et l'active avec `release.sh` (même bascule, même attente de `/health`, même retour arrière que `deploy/deploy.sh`). GitHub n'a aucun accès au serveur.

**Tech Stack:** bash, curl, jq, GitHub Actions (`ubuntu-24.04`), `gh` CLI, cargo-zigbuild, Python 3 (faux serveur GitHub des tests).

**Spec:** `docs/superpowers/specs/2026-09-30-bijsender-design.md` (le déploiement y est décrit à haut niveau ; l'outillage existant fait foi : `deploy/README.md`, `deploy/deploy.sh`, `deploy/remote/release.sh`, `deploy/lib.sh`).

## Global Constraints

- Langue : messages, journaux et docs en français ; code, identifiants et commits en anglais.
- Aucun secret dans le repo ni sur une ligne de commande : le jeton GitHub passe par un fichier d'en-têtes (`curl -H @fichier`) ou par l'entrée standard (`-H @-`), jamais en argument (visible dans `ps` par les autres comptes de la machine).
- Fichiers secrets du serveur en `600` : `~/bije/shared/autodeploy.env`.
- alwaysdata : pas de sudo ; la sortie SSH peut commencer par une bannière (valeurs lues par `marked_value`, fichiers par `sftp -b`), voir `deploy/README.md`.
- Outils présents sur le serveur (vérifiés le 2026-10-03) : `jq`, `curl` 7.88.1, `python3`, `sha256sum`, `tar`, `gzip`, `flock`. Les scripts doivent aussi tourner sur le Mac pour les tests (pas de `flock`, `stat -f`, `shasum`).
- Compilation : Rust `1.98.1`, cible `x86_64-unknown-linux-gnu.2.36`, zig `0.16.0`, cargo-zigbuild `0.23.4`, pas d'OpenSSL (vérifié par `build.sh`).
- Nom de release : `server-<build id>` où `<build id>` = `git rev-parse --short=12` (12 caractères hexadécimaux) ; archive `bije-server-<build id>.tar.gz` et `bije-server-<build id>.tar.gz.sha256`.
- Migrations additives uniquement (`deploy/README.md`, « Migrations et retour arrière ») : un retour arrière relance le binaire N-1 sur le schéma N.
- Compte GitHub gratuit : 2000 minutes Linux par mois ; pas de validation manuelle des déploiements (fonction payante).

## Review Focus

1. **Release cassée réessayée en boucle** : une release qui échoue au health check est annulée une fois, puis ignorée ; seule une release plus récente est installée. (Task 2, test « pas de nouvel essai »)
2. **Jeton expiré ou révoqué** : un message clair dans le journal, une seule fois, pas toutes les 2 minutes. (Task 2, test « 401 journalisé une fois »)
3. **Deux déploiements en même temps** (tâche planifiée + `deploy/deploy.sh` à la main, ou deux tâches) : un verrou commun `~/bije/deploy.lock`, le second abandonne sans rien toucher. (Tasks 1 et 2, tests de verrou)
4. **Build manuel plus récent que `main`** (déployé avec `deploy/deploy.sh`) : `autodeploy.sh` ne le remplace pas par la dernière release de `main` déjà traitée. (Task 2, test « déploiement manuel respecté »)
5. **Jeton visible dans `ps`** : le jeton n'apparaît jamais dans les arguments de `curl`. (Task 2, test avec un faux `curl` qui journalise ses arguments)

---

## Fichiers

- Create `deploy/package.sh` : emballe `deploy/dist` en archive de release + `.sha256`.
- Modify `deploy/build.sh` : tourne aussi sous Linux (somme SHA-256 portable).
- Modify `deploy/deploy.sh` : envoie aussi `lib.sh` dans la release ; prend le verrou distant `deploy.lock`.
- Create `deploy/remote/autodeploy.sh` : le déploiement automatique côté serveur.
- Create `deploy/autodeploy-setup.sh` : depuis le Mac, vérifie le jeton et écrit `shared/autodeploy.env`.
- Modify `deploy/tests/fakes.sh` : faux serveur GitHub + `/health` (`start_api`).
- Create `deploy/tests/package_test.sh`, `deploy/tests/autodeploy_test.sh`, `deploy/tests/autodeploy_setup_test.sh`.
- Modify `deploy/tests/deploy_test.sh` : verrou distant.
- Create `.github/workflows/server.yml`.
- Modify `deploy/README.md` : section « Déploiement automatique ».

---

### Task 1: Archive de release, `build.sh` sous Linux, verrou de `deploy.sh`

**Files:**
- Create: `deploy/package.sh`
- Modify: `deploy/build.sh:61` (ligne `sha256=`)
- Modify: `deploy/deploy.sh` (fonction `upload`, début du `case`)
- Test: `deploy/tests/package_test.sh`, `deploy/tests/deploy_test.sh`

**Interfaces:**
- Consumes: `deploy/dist/{server,BUILD_ID,build-info.txt}` produits par `deploy/build.sh`.
- Produces: `deploy/package.sh` (variable d'environnement `DIST`, défaut `deploy/dist`) écrit `$DIST/bije-server-<id>.tar.gz` (à la racine de l'archive : `server`, `BUILD_ID`, `build-info.txt` s'il existe, `deploy/remote/*.sh`, `lib.sh`) et `$DIST/bije-server-<id>.tar.gz.sha256` (format `sha256sum`, nom de fichier seul), et affiche le chemin de l'archive sur stdout. Verrou de déploiement : le répertoire `$REMOTE_ROOT/deploy.lock` (créé par `mkdir`, supprimé à la fin ; plus vieux que 30 minutes = abandonné).

- [ ] **Step 1: Écrire le test de `package.sh`**

`deploy/tests/package_test.sh` :

```bash
# shellcheck shell=bash # sourced by run.sh
# Tests of deploy/package.sh on a fake dist directory (no build).
PD="$TMP/dist"
mkdir -p "$PD" "$TMP/x"
printf '#!/bin/sh\necho 0123456789ab\n' > "$PD/server"
chmod +x "$PD/server"
echo 0123456789ab > "$PD/BUILD_ID"
echo "build_id=0123456789ab" > "$PD/build-info.txt"

check "package : archive créée" env DIST="$PD" "$DEPLOY_DIR/package.sh"
A="$PD/bije-server-0123456789ab.tar.gz"
check "package : archive présente" test -f "$A"
check "package : somme présente" test -f "$A.sha256"
check "package : somme valide" sh -c "cd '$PD' && shasum -a 256 -c --status bije-server-0123456789ab.tar.gz.sha256"
check "package : somme au nom de fichier seul" grep -q '  bije-server-0123456789ab.tar.gz$' "$A.sha256"
tar -xzf "$A" -C "$TMP/x"
for f in server BUILD_ID build-info.txt release.sh autodeploy.sh lib.sh; do
  check "package : $f dans l'archive" test -f "$TMP/x/$f"
done
check "package : server exécutable" test -x "$TMP/x/server"
check "package : autodeploy.sh exécutable" test -x "$TMP/x/autodeploy.sh"
check "package : pas de fichier ._ (métadonnées macOS)" test -z "$(find "$TMP/x" -name '._*')"
echo 0123456789ab-dirty > "$PD/BUILD_ID"
check_fails "package : refuse un build -dirty" env DIST="$PD" "$DEPLOY_DIR/package.sh"
: > "$PD/BUILD_ID"
check_fails "package : refuse un BUILD_ID vide" env DIST="$PD" "$DEPLOY_DIR/package.sh"
```

Note : `autodeploy.sh` n'existe qu'à la Task 2. Pour la Task 1, créer `deploy/remote/autodeploy.sh` minimal (il sera remplacé à la Task 2) :

```bash
#!/usr/bin/env bash
# Automatic deploy of the Bije server (implemented in the next commit).
exit 0
```

- [ ] **Step 2: Lancer les tests et constater l'échec**

Run: `deploy/tests/run.sh`
Expected: `FAIL - package : archive créée` (package.sh absent), les autres fichiers de test restent `ok`.

- [ ] **Step 3: Écrire `deploy/package.sh`**

```bash
#!/usr/bin/env bash
# Packs deploy/dist (from deploy/build.sh) into the release archive that deploy/remote/autodeploy.sh installs.
# Output: $DIST/bije-server-<BUILD_ID>.tar.gz and $DIST/bije-server-<BUILD_ID>.tar.gz.sha256 (sha256sum
# format, file name only); prints the archive path. DIST defaults to deploy/dist.
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
DIST="${DIST:-$DEPLOY_DIR/dist}"
die() { echo "package.sh: $*" >&2; exit 1; }
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

[ -x "$DIST/server" ] || die "binaire absent : $DIST/server (lancer deploy/build.sh)"
id="$(cat "$DIST/BUILD_ID" 2>/dev/null || true)"
[ -n "$id" ] || die "BUILD_ID absent ou vide dans $DIST"
case "$id" in *-dirty) die "build $id : on ne publie pas le build d'un arbre modifié" ;; esac

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$DIST/server" "$DIST/BUILD_ID" "$stage/"
if [ -f "$DIST/build-info.txt" ]; then cp "$DIST/build-info.txt" "$stage/"; fi
cp "$DEPLOY_DIR"/remote/*.sh "$DEPLOY_DIR/lib.sh" "$stage/"
chmod 750 "$stage/server" "$stage"/*.sh
name="bije-server-$id.tar.gz"
# COPYFILE_DISABLE: no AppleDouble ._ files when packing on the Mac.
COPYFILE_DISABLE=1 tar -czf "$DIST/$name" -C "$stage" .
(cd "$DIST" && sha256 "$name" > "$name.sha256")
echo "$DIST/$name"
```

`chmod +x deploy/package.sh deploy/remote/autodeploy.sh`

- [ ] **Step 4: `build.sh` sous Linux**

Dans `deploy/build.sh`, ajouter après `vsort()` :

```bash
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
```

et remplacer la ligne `echo "sha256=$(shasum -a 256 "$DIST/server" | cut -d' ' -f1)"` par :

```bash
  echo "sha256=$(sha256 "$DIST/server" | cut -d' ' -f1)"
```

Remplacer aussi le message `die "zig manquant : brew install zig"` par `die "zig manquant : brew install zig (Mac) ou action setup-zig (CI)"`.

- [ ] **Step 5: `deploy.sh` envoie `lib.sh` et prend le verrou**

Dans `upload()`, la boucle `for f in ...` devient :

```bash
    for f in "$DEPLOY_DIR/dist/server" "$DEPLOY_DIR/dist/BUILD_ID" "$DEPLOY_DIR"/remote/*.sh "$DEPLOY_DIR/lib.sh"; do
```

Juste avant `case "$MODE" in`, ajouter :

```bash
# One deploy at a time on the server: deploy/remote/autodeploy.sh takes the same lock. A lock older than
# 30 minutes is the leftover of an interrupted deploy.
take_lock() {
  local got
  got="$(remote_value lock "if mkdir '$REMOTE_ROOT/deploy.lock' 2>/dev/null; then echo ok;
    elif [ -n \"\$(find '$REMOTE_ROOT/deploy.lock' -maxdepth 0 -mmin +30)\" ]; then rm -rf '$REMOTE_ROOT/deploy.lock' && mkdir '$REMOTE_ROOT/deploy.lock' && echo ok;
    else echo busy; fi" "${SSH[@]}")" || die "verrou de déploiement illisible sur le serveur"
  [ "$got" = ok ] || die "un autre déploiement est en cours ($REMOTE_ROOT/deploy.lock) : réessayer dans quelques minutes"
  trap '"${SSH[@]}" "rm -rf '"'"'$REMOTE_ROOT/deploy.lock'"'"'" >/dev/null 2>&1 || true' EXIT
}
```

et appeler `take_lock` en première ligne des branches `stage)` et `deploy)` (pas `check)`, qui ne modifie rien).

- [ ] **Step 6: Tests du verrou dans `deploy/tests/deploy_test.sh`**

Lire `deploy/tests/deploy_test.sh` pour reprendre sa façon de lancer `deploy.sh` (variables, faux `ssh`, arbre distant `$...ROOT`), puis ajouter à la fin, avec ces noms de vérification et ce comportement :

```bash
# Lock: a deploy in progress (fresh lock) makes a second one stop before touching anything.
mkdir -p "<REMOTE_ROOT du test>/deploy.lock"
before="$(readlink "<REMOTE_ROOT du test>/current")"
check_fails "deploy : refusé quand deploy.lock est pris" <commande de déploiement du test>
check "deploy : verrou pris, current inchangé" eq "$(readlink "<REMOTE_ROOT du test>/current")" "$before"
check "deploy : verrou d'un autre déploiement conservé" test -d "<REMOTE_ROOT du test>/deploy.lock"
# A stale lock (older than 30 minutes) is taken over, and released at the end.
touch -t 202001010000 "<REMOTE_ROOT du test>/deploy.lock"
check "deploy : verrou abandonné repris" <commande de déploiement du test>
check "deploy : verrou libéré après le déploiement" test ! -e "<REMOTE_ROOT du test>/deploy.lock"
check "deploy : lib.sh envoyé dans la release" test -f "<REMOTE_ROOT du test>/current/lib.sh"
```

(`<…>` = les noms exacts du fichier de test existant ; le contenu des vérifications est imposé.)

- [ ] **Step 7: Lancer les tests**

Run: `deploy/tests/run.sh`
Expected: `ALL OK`. Puis `shellcheck deploy/package.sh deploy/build.sh deploy/deploy.sh` (si installé) sans erreur.

- [ ] **Step 8: Commit**

```bash
git add deploy/package.sh deploy/build.sh deploy/deploy.sh deploy/remote/autodeploy.sh deploy/tests/package_test.sh deploy/tests/deploy_test.sh
git commit -m "feat(deploy): release archive, Linux build and a shared deploy lock"
```

---

### Task 2: `autodeploy.sh` côté serveur

**Files:**
- Modify: `deploy/remote/autodeploy.sh` (remplace la version minimale de la Task 1)
- Modify: `deploy/tests/fakes.sh` (ajoute `start_api` / `stop_api`)
- Test: `deploy/tests/autodeploy_test.sh`

**Interfaces:**
- Consumes: `lib.sh` à côté du script (`wait_for_restart`, `wait_for_old_exit`, `marked_value`, `space_probe_snippet`, `space_ok`, `health_field`) ; `release.sh activate|rollback|prune` de la release ; `deploy/package.sh` (Task 1) pour fabriquer les archives des tests ; verrou `$BIJE_ROOT/deploy.lock` (Task 1).
- Produces: `~/bije/current/autodeploy.sh` (aucun argument ; `BIJE_ROOT` défaut `~/bije`). Config `$BIJE_ROOT/shared/autodeploy.env` (600) : `GITHUB_REPO`, `GITHUB_TOKEN`, optionnels `GITHUB_API` (défaut `https://api.github.com`), `HEALTH_URL` (défaut `http://127.0.0.1:8300/health`), `HEALTH_TIMEOUT_SECS` (150), `SHUTDOWN_GRACE_SECS` (30), `KEEP_RELEASES` (5), `MIN_FREE_MB` (1024). État dans `$BIJE_ROOT/autodeploy/` : `last-tag`, `last-error`, `autodeploy.log`, et le fichier `disabled` qui met en pause. Code de sortie 0 = rien à faire ou déployé, 1 = échec (journalisé).

- [ ] **Step 1: Faux serveur GitHub dans `deploy/tests/fakes.sh`**

Ajouter à la fin de `fakes.sh` :

```bash
# start_api <dir> <token>: fake GitHub API and /health on a free loopback port; sets API_PORT and API_PID.
# GET /<path> serves the file <dir>/<path> (query string ignored, 404 when absent). Every path but
# /health needs "Authorization: Bearer <token>" (401 otherwise). With FAKE_LOG set, each request is
# logged in $FAKE_LOG/api-calls as "<path> <auth|noauth>".
start_api() {
  API_PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  python3 - "$1" "$2" "$API_PORT" "${FAKE_LOG:-}" >/dev/null 2>&1 <<'EOF' &
import http.server, os, sys
root, token, port, log = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?", 1)[0]
        authed = self.headers.get("Authorization") == "Bearer " + token
        if log:
            with open(os.path.join(log, "api-calls"), "a") as f:
                f.write("%s %s\n" % (path, "auth" if authed else "noauth"))
        if path != "/health" and not authed:
            self.send_response(401); self.end_headers(); return
        p = os.path.join(root, path.lstrip("/"))
        if not os.path.isfile(p):
            self.send_response(404); self.end_headers(); return
        with open(p, "rb") as f:
            data = f.read()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *args):
        pass
http.server.ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
EOF
  API_PID=$!
  for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$API_PORT/health" && break; sleep 0.1; done
}
stop_api() { kill "$API_PID" 2>/dev/null; wait "$API_PID" 2>/dev/null; }
```

- [ ] **Step 2: Écrire le test**

`deploy/tests/autodeploy_test.sh` :

```bash
# shellcheck shell=bash disable=SC2016 # sourced by run.sh
# Tests of deploy/remote/autodeploy.sh against a fake ~/bije tree and a fake GitHub API (fakes.sh).
# shellcheck source=SCRIPTDIR/fakes.sh
. "$DEPLOY_DIR/tests/fakes.sh"
AROOT="$TMP/bije"
WWW="$TMP/www"
FAKE_LOG="$TMP/log"
TOKEN="tok-$$-secret"
mkdir -p "$AROOT/releases" "$AROOT/shared" "$WWW/repos/o/r" "$WWW/assets" "$FAKE_LOG" "$TMP/curlbin"
start_api "$WWW" "$TOKEN"
API="http://127.0.0.1:$API_PORT"

# A curl wrapper that logs its arguments: the token must never be one of them.
REAL_CURL="$(command -v curl)"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/curl-args"\nexec "%s" "$@"\n' "$FAKE_LOG" "$REAL_CURL" > "$TMP/curlbin/curl"
chmod +x "$TMP/curlbin/curl"

# Restart of the fake server: /health then reports the build `current` points at, with a new start
# time, unless that build is listed in $TMP/broken (it then never answers).
cat > "$TMP/restart.sh" <<EOF
#!/usr/bin/env bash
id="\$(cat "$AROOT/current/BUILD_ID")"
n=\$(( \$(cat "$TMP/n" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "$TMP/n"
if grep -qx "\$id" "$TMP/broken" 2>/dev/null; then rm -f "$WWW/health"
else printf '{"status":"ok","version":"%s","started_at":"t%s"}' "\$id" "\$n" > "$WWW/health"; fi
EOF
chmod +x "$TMP/restart.sh"

# make_pkg <build id in the archive> <asset number>: packs a fake release with deploy/package.sh and
# serves the archive as asset <n> and its sha256 as asset <n>.sha256.
make_pkg() {
  local d="$TMP/dist-$2"
  mkdir -p "$d"
  printf '#!/bin/sh\n[ "$1" = version ] && echo %s\n' "$1" > "$d/server"
  chmod +x "$d/server"
  echo "$1" > "$d/BUILD_ID"
  DIST="$d" "$DEPLOY_DIR/package.sh" >/dev/null
  cp "$d/bije-server-$1.tar.gz" "$WWW/assets/$2"
  cp "$d/bije-server-$1.tar.gz.sha256" "$WWW/assets/$2.sha256"
}
# rel_json <tag id> <created_at> <asset number>: one release of the fake list.
rel_json() {
  printf '{"tag_name":"server-%s","draft":false,"created_at":"%s","assets":[{"name":"bije-server-%s.tar.gz","url":"%s/assets/%s"},{"name":"bije-server-%s.tar.gz.sha256","url":"%s/assets/%s.sha256"}]}' \
    "$1" "$2" "$1" "$API" "$3" "$1" "$API" "$3"
}
# releases <json...>: writes the fake release list (in the given order).
releases() { local IFS=,; printf '[%s]\n' "$*" > "$WWW/repos/o/r/releases"; }
ad() {
  env PATH="$TMP/curlbin:$PATH" BIJE_ROOT="$AROOT" BIJE_RESTART_CMD="$TMP/restart.sh" HEALTH_POLL_SECS=0.2 \
    "$AROOT/current/autodeploy.sh" 2>>"$TMP/ad.err"
}
cur() { cat "$AROOT/current/BUILD_ID"; }
alog() { cat "$AROOT/autodeploy/autodeploy.log" 2>/dev/null; }
calls() { grep -c "$1" "$FAKE_LOG/api-calls" 2>/dev/null || echo 0; }

A=aaaaaaaaaaaa B=bbbbbbbbbbbb C=cccccccccccc D=dddddddddddd E=eeeeeeeeeeee F=ffffffffffff
# Initial tree: release A in place (as deploy/deploy.sh leaves it), /health reports A.
make_pkg "$A" 1
mkdir -p "$AROOT/releases/20260101T000000Z-$A"
tar -xzf "$WWW/assets/1" -C "$AROOT/releases/20260101T000000Z-$A"
ln -s "releases/20260101T000000Z-$A" "$AROOT/current"
printf '{"status":"ok","version":"%s","started_at":"t0"}' "$A" > "$WWW/health"
releases

printf 'GITHUB_REPO=o/r\nGITHUB_TOKEN=%s\nGITHUB_API=%s\nHEALTH_URL=%s/health\nHEALTH_TIMEOUT_SECS=4\nSHUTDOWN_GRACE_SECS=1\nMIN_FREE_MB=1\n' \
  "$TOKEN" "$API" "$API" > "$AROOT/shared/autodeploy.env"
chmod 644 "$AROOT/shared/autodeploy.env"
check_fails "autodeploy : refuse un autodeploy.env lisible par d'autres" ad
check "autodeploy : message 600" grep -q "600" "$AROOT/autodeploy/autodeploy.log"
chmod 600 "$AROOT/shared/autodeploy.env"

check "autodeploy : aucune release serveur, rien à faire" ad
check "autodeploy : aucune release, current inchangé" eq "$(cur)" "$A"
check "autodeploy : le jeton est envoyé" test "$(calls '/repos/o/r/releases auth')" -ge 1

# Token refused: logged once, not at every run.
sed -i.bak "s/^GITHUB_TOKEN=.*/GITHUB_TOKEN=mauvais/" "$AROOT/shared/autodeploy.env"
check_fails "autodeploy : jeton refusé" ad
check_fails "autodeploy : jeton refusé (2e passage)" ad
check "autodeploy : 401 journalisé une fois" eq "$(grep -c 'HTTP 401' "$AROOT/autodeploy/autodeploy.log")" 1
sed -i.bak "s/^GITHUB_TOKEN=.*/GITHUB_TOKEN=$TOKEN/" "$AROOT/shared/autodeploy.env"
chmod 600 "$AROOT/shared/autodeploy.env"

# A new release B: installed, health checked, recorded.
make_pkg "$B" 2
releases "$(rel_json "$B" 2026-10-03T10:00:00Z 2)"
check "autodeploy : release B déployée" ad
check "autodeploy : current = B" eq "$(cur)" "$B"
check "autodeploy : /health annonce B" grep -q "\"version\":\"$B\"" "$WWW/health"
check "autodeploy : last-tag = server-B" eq "$(cat "$AROOT/autodeploy/last-tag")" "server-$B"
check "autodeploy : journal « Déployé »" grep -q "Déployé : .*-$B" "$AROOT/autodeploy/autodeploy.log"
check "autodeploy : verrou libéré" test ! -e "$AROOT/deploy.lock"
check "autodeploy : pas de dossier temporaire restant" test -z "$(find "$AROOT/autodeploy" -name 'tmp.*')"
n_assets="$(calls '/assets/')"
check "autodeploy : 2e passage sans rien télécharger" ad
check "autodeploy : 2e passage, aucun téléchargement" eq "$(calls '/assets/')" "$n_assets"

# A broken release C (listed after B but created later: the newest by created_at wins): rolled back once,
# never retried.
make_pkg "$C" 3
echo "$C" > "$TMP/broken"
releases "$(rel_json "$B" 2026-10-03T10:00:00Z 2)" "$(rel_json "$C" 2026-10-03T11:00:00Z 3)"
check_fails "autodeploy : release C en échec" ad
check "autodeploy : retour à B" eq "$(cur)" "$B"
check "autodeploy : /health annonce B après le retour" grep -q "\"version\":\"$B\"" "$WWW/health"
check "autodeploy : journal « retour arrière OK »" grep -q "retour arrière OK" "$AROOT/autodeploy/autodeploy.log"
n_assets="$(calls '/assets/')"
check "autodeploy : pas de nouvel essai de C" ad
check "autodeploy : C pas retéléchargée" eq "$(calls '/assets/')" "$n_assets"
check "autodeploy : toujours B" eq "$(cur)" "$B"

# Corrupted archive D: refused before any switch, retried later (not recorded).
make_pkg "$D" 4
printf 'corrompu' >> "$WWW/assets/4"
releases "$(rel_json "$D" 2026-10-03T12:00:00Z 4)"
check_fails "autodeploy : archive D corrompue refusée" ad
check "autodeploy : D corrompue, toujours B" eq "$(cur)" "$B"
check "autodeploy : D corrompue, message SHA-256" grep -q "SHA-256" "$AROOT/autodeploy/autodeploy.log"
check "autodeploy : D corrompue, aucune release D installée" test -z "$(find "$AROOT/releases" -maxdepth 1 -name "*-$D")"

# Archive whose BUILD_ID does not match its tag: refused.
make_pkg "$E" 5
releases "$(rel_json "$F" 2026-10-03T13:00:00Z 5)"
check_fails "autodeploy : BUILD_ID différent du tag refusé" ad
check "autodeploy : BUILD_ID différent, toujours B" eq "$(cur)" "$B"

# A manual deploy (deploy/deploy.sh) of a newer local build: the already handled main release is not
# put back over it.
make_pkg "$E" 6
releases "$(rel_json "$E" 2026-10-03T14:00:00Z 6)"
check "autodeploy : release E déployée" ad
mkdir -p "$AROOT/releases/20261003T150000Z-$F"
tar -xzf "$WWW/assets/1" -C "$AROOT/releases/20261003T150000Z-$F"
echo "$F" > "$AROOT/releases/20261003T150000Z-$F/BUILD_ID"
ln -sfn "releases/20261003T150000Z-$F" "$AROOT/current"
check "autodeploy : déploiement manuel respecté" ad
check "autodeploy : déploiement manuel toujours en place" eq "$(cur)" "$F"

# Pause and lock.
make_pkg "$D" 7
releases "$(rel_json "$D" 2026-10-03T16:00:00Z 7)"
touch "$AROOT/autodeploy/disabled"
n_api="$(calls '/repos/')"
check "autodeploy : en pause, sort sans erreur" ad
check "autodeploy : en pause, aucun appel GitHub" eq "$(calls '/repos/')" "$n_api"
rm "$AROOT/autodeploy/disabled"
mkdir "$AROOT/deploy.lock"
check "autodeploy : verrou pris, sort sans erreur" ad
check "autodeploy : verrou pris, aucun appel GitHub" eq "$(calls '/repos/')" "$n_api"
check "autodeploy : verrou d'un autre déploiement conservé" test -d "$AROOT/deploy.lock"
rmdir "$AROOT/deploy.lock"

check "autodeploy : le jeton n'apparaît jamais dans les arguments de curl" test -z "$(grep -F "$TOKEN" "$FAKE_LOG/curl-args")"
check "autodeploy : prune garde au plus KEEP_RELEASES + current + previous" test "$(find "$AROOT/releases" -mindepth 1 -maxdepth 1 -type d | wc -l)" -le 7
stop_api
```

- [ ] **Step 3: Lancer les tests et constater l'échec**

Run: `deploy/tests/run.sh`
Expected: des `FAIL - autodeploy : …` (le script de la Task 1 sort toujours 0 sans rien faire), les autres fichiers `ok`.

- [ ] **Step 4: Écrire `deploy/remote/autodeploy.sh`**

```bash
#!/usr/bin/env bash
# Automatic deploy of the Bije server on alwaysdata, run every 2 minutes by an alwaysdata scheduled task.
# Installs, once, the newest GitHub release "server-<build id>" published by .github/workflows/server.yml:
# download with a read-only token, SHA-256 check, release.sh activate, health wait, rollback on failure.
# A release is tried once: after a failure (rolled back), only a newer release gets installed.
# Config $BIJE_ROOT/shared/autodeploy.env (chmod 600, written by deploy/autodeploy-setup.sh):
#   GITHUB_REPO, GITHUB_TOKEN; optional GITHUB_API, HEALTH_URL, HEALTH_TIMEOUT_SECS, SHUTDOWN_GRACE_SECS,
#   KEEP_RELEASES, MIN_FREE_MB.
# State in $BIJE_ROOT/autodeploy/: last-tag, last-error, autodeploy.log; a file `disabled` pauses it.
set -euo pipefail
ROOT="${BIJE_ROOT:-$HOME/bije}"
export BIJE_ROOT="$ROOT"
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../lib.sh
. "$HERE/lib.sh"
STATE="$ROOT/autodeploy"
CONF="$ROOT/shared/autodeploy.env"
LOG="$STATE/autodeploy.log"
umask 077
mkdir -p "$STATE"
[ ! -e "$STATE/disabled" ] || exit 0

# Lock shared with deploy/deploy.sh: one deploy at a time. A lock older than 30 minutes is the leftover
# of an interrupted deploy.
if ! mkdir "$ROOT/deploy.lock" 2>/dev/null; then
  [ -n "$(find "$ROOT/deploy.lock" -maxdepth 0 -mmin +30)" ] || exit 0
  rm -rf "$ROOT/deploy.lock"
  mkdir "$ROOT/deploy.lock" || exit 0
fi
tmp=""
trap 'rm -rf "$ROOT/deploy.lock" ${tmp:+"$tmp"}' EXIT

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >> "$LOG"; echo "autodeploy: $*" >&2; }
# fail <message>: logs the message unless it repeats the previous failure (a revoked token would
# otherwise be logged every 2 minutes), then exits 1.
fail() {
  if [ "$(cat "$STATE/last-error" 2>/dev/null || true)" != "$1" ]; then
    log "ÉCHEC : $1"
    printf '%s\n' "$1" > "$STATE/last-error"
  fi
  exit 1
}
sha256_check() { if command -v sha256sum >/dev/null 2>&1; then sha256sum -c --status "$1"; else shasum -a 256 -c --status "$1"; fi; }
file_mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

if [ -f "$LOG" ] && [ "$(wc -l < "$LOG")" -gt 5000 ]; then tail -n 2000 "$LOG" > "$LOG.new" && mv "$LOG.new" "$LOG"; fi

[ -f "$CONF" ] || fail "configuration absente : $CONF (lancer deploy/autodeploy-setup.sh depuis le Mac)"
mode="$(file_mode "$CONF")"
[ "$mode" = 600 ] || fail "$CONF doit être en 600 (actuellement $mode) : il contient le jeton GitHub"
set -a
# shellcheck source=/dev/null
. "$CONF"
set +a
[ -n "${GITHUB_REPO:-}" ] && [ -n "${GITHUB_TOKEN:-}" ] || fail "GITHUB_REPO ou GITHUB_TOKEN manquant dans $CONF"
API="${GITHUB_API:-https://api.github.com}"
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:8300/health}"
HEALTH_TIMEOUT_SECS="${HEALTH_TIMEOUT_SECS:-150}"
STOP_TIMEOUT_SECS=$((${SHUTDOWN_GRACE_SECS:-30} + 30))

tmp="$(mktemp -d "$STATE/tmp.XXXXXX")"
# The token reaches curl through a header file, never a command line (visible to other accounts in ps).
printf 'Authorization: Bearer %s\n' "$GITHUB_TOKEN" > "$tmp/auth"

# gh_get <url> <output file> <accept> <max seconds>: GET with the token; prints the HTTP status (000 when
# the request did not complete). curl drops Authorization when a redirect leaves the host (asset storage).
gh_get() {
  curl -sS -L -m "$4" -o "$2" -w '%{http_code}' -H @"$tmp/auth" -H "Accept: $3" \
    -H 'X-GitHub-Api-Version: 2022-11-28' "$1" 2>/dev/null || true
}

code="$(gh_get "$API/repos/$GITHUB_REPO/releases?per_page=20" "$tmp/releases.json" application/vnd.github+json 30)"
case "$code" in
  200) ;;
  401 | 403 | 404) fail "GitHub refuse l'accès aux releases de $GITHUB_REPO (HTTP $code) : jeton expiré, révoqué ou sans accès au repo ? Nouveau jeton : deploy/autodeploy-setup.sh" ;;
  *) fail "liste des releases GitHub illisible (HTTP $code)" ;;
esac
pick="$(jq -r '
  [ .[] | select(.draft | not) | select(.tag_name | startswith("server-")) ]
  | sort_by(.created_at) | reverse
  | map(. as $r | ($r.tag_name | ltrimstr("server-")) as $id
        | { tag: $r.tag_name, id: $id,
            tar: ([$r.assets[] | select(.name == "bije-server-\($id).tar.gz") | .url][0]),
            sha: ([$r.assets[] | select(.name == "bije-server-\($id).tar.gz.sha256") | .url][0]) }
        | select(.tar != null and .sha != null))
  | first // empty
  | "\(.tag) \(.id) \(.tar) \(.sha)"' "$tmp/releases.json")" || fail "réponse GitHub illisible (releases)"
[ -n "$pick" ] || exit 0
read -r tag id tar_url sha_url <<<"$pick"
[[ "$id" =~ ^[0-9a-f]{12}$ ]] || fail "release $tag : build id inattendu « $id »"

# Each release is handled once (installed, already in place, or failed and rolled back).
if [ "$tag" = "$(cat "$STATE/last-tag" 2>/dev/null || true)" ]; then rm -f "$STATE/last-error"; exit 0; fi
cur_id="$(cat "$ROOT/current/BUILD_ID" 2>/dev/null || true)"
if [ "$id" = "$cur_id" ]; then
  printf '%s\n' "$tag" > "$STATE/last-tag"
  log "$tag déjà en place"
  exit 0
fi
log "nouvelle release $tag (en place : ${cur_id:-aucune})"

eval "$(space_probe_snippet)"
out="$(bije_space_probe "$ROOT" "")"
space_ok "$(marked_value probe <<<"$out" || true)" "$(marked_value avail <<<"$out" || true)" "${MIN_FREE_MB:-1024}" 2>>"$LOG" ||
  fail "espace disque insuffisant pour installer $tag"

archive="bije-server-$id.tar.gz"
code="$(gh_get "$tar_url" "$tmp/$archive" application/octet-stream 300)"
[ "$code" = 200 ] || fail "téléchargement de $tag impossible (HTTP $code)"
code="$(gh_get "$sha_url" "$tmp/$archive.sha256" application/octet-stream 60)"
[ "$code" = 200 ] || fail "téléchargement de la somme de $tag impossible (HTTP $code)"
(cd "$tmp" && sha256_check "$archive.sha256") || fail "somme SHA-256 de $tag incorrecte : archive refusée"

mkdir "$tmp/release"
tar -xzf "$tmp/$archive" -C "$tmp/release" || fail "archive de $tag illisible"
[ "$(cat "$tmp/release/BUILD_ID" 2>/dev/null || true)" = "$id" ] || fail "archive de $tag : son BUILD_ID n'est pas $id"
for f in server release.sh lib.sh autodeploy.sh; do
  [ -f "$tmp/release/$f" ] || fail "archive de $tag : $f absent"
done
rel="$(date -u +%Y%m%dT%H%M%SZ)-$id"
mkdir -p "$ROOT/releases"
chmod 750 "$tmp/release"
mv "$tmp/release" "$ROOT/releases/$rel"

# roll_back <reason>: back to the previous release, confirmed by /health; exits 1.
roll_back() {
  local prev_id
  log "$1 : retour à la release précédente"
  prev_id="$("$ROOT/releases/$rel/release.sh" rollback 2>>"$LOG" | marked_value build_id)" ||
    fail "$1, et retour arrière impossible : intervention manuelle (deploy/README.md)"
  if wait_for_restart "$HEALTH_URL" "$prev_id" "" "$((STOP_TIMEOUT_SECS + HEALTH_TIMEOUT_SECS))" 2>>"$LOG"; then
    fail "$1 ; retour arrière OK sur $prev_id"
  fi
  fail "$1 ; retour arrière NON confirmé sur $prev_id : intervention manuelle"
}

# Recorded before the switch: a release that fails is not retried at every run.
printf '%s\n' "$tag" > "$STATE/last-tag"
old_started="$(health_field "$(curl -fsS -m 10 "$HEALTH_URL" 2>/dev/null || true)" started_at)"
if ! "$ROOT/releases/$rel/release.sh" activate "$rel" 2>>"$LOG"; then
  if [ "$(readlink "$ROOT/current")" = "releases/$rel" ]; then roll_back "$tag : activation interrompue après la bascule"; fi
  fail "$tag : activation refusée (détail dans $LOG), current inchangé"
fi
if wait_for_old_exit "$HEALTH_URL" "$old_started" "$STOP_TIMEOUT_SECS" 2>>"$LOG" &&
  wait_for_restart "$HEALTH_URL" "$id" "$old_started" "$HEALTH_TIMEOUT_SECS" 2>>"$LOG"; then
  "$ROOT/current/release.sh" prune "${KEEP_RELEASES:-5}" 2>>"$LOG" || log "prune échoué (sans gravité)"
  rm -f "$STATE/last-error"
  log "Déployé : $rel"
else
  roll_back "$tag : health check en échec"
fi
```

- [ ] **Step 5: Lancer les tests**

Run: `deploy/tests/run.sh`
Expected: `ALL OK`. Puis `shellcheck deploy/remote/autodeploy.sh deploy/tests/autodeploy_test.sh deploy/tests/fakes.sh` (si installé) sans erreur.

- [ ] **Step 6: Commit**

```bash
git add deploy/remote/autodeploy.sh deploy/tests/fakes.sh deploy/tests/autodeploy_test.sh
git commit -m "feat(deploy): server-side automatic deploy from GitHub releases"
```

---

### Task 3: `autodeploy-setup.sh` (jeton, depuis le Mac)

**Files:**
- Create: `deploy/autodeploy-setup.sh`
- Test: `deploy/tests/autodeploy_setup_test.sh`

**Interfaces:**
- Consumes: `deploy/deploy.env` (`DEPLOY_HOST`, `DEPLOY_USER`, `REMOTE_ROOT`) via `load_env` ; `start_api` (Task 2) ; `make_fakes` (faux `ssh` qui exécute localement).
- Produces: `deploy/autodeploy-setup.sh` : demande le jeton (ou lit `GITHUB_TOKEN` dans l'environnement), le vérifie contre `GET $GITHUB_API/repos/<repo>/releases?per_page=1`, écrit `$REMOTE_ROOT/shared/autodeploy.env` en 600 via l'entrée standard de SSH, puis lance une fois `$REMOTE_ROOT/current/autodeploy.sh` et affiche la fin de son journal. `GITHUB_REPO` défaut : déduit de `git remote get-url origin`.

- [ ] **Step 1: Écrire le test**

`deploy/tests/autodeploy_setup_test.sh` :

```bash
# shellcheck shell=bash # sourced by run.sh
# Test of deploy/autodeploy-setup.sh with the fakes (ssh runs locally) and the fake GitHub API.
# shellcheck source=SCRIPTDIR/fakes.sh
. "$DEPLOY_DIR/tests/fakes.sh"
SD="$TMP/deploy"
SBIN="$TMP/bin"
SROOT="$TMP/home/bije"
FAKE_LOG="$TMP/log"
STOKEN="tok-setup-$$"
mkdir -p "$SD" "$SROOT/current" "$TMP/www/repos/o/r" "$FAKE_LOG"
cp "$DEPLOY_DIR/autodeploy-setup.sh" "$DEPLOY_DIR/lib.sh" "$SD/"
make_fakes "$SBIN"
echo '[]' > "$TMP/www/repos/o/r/releases"
printf '#!/bin/sh\necho "autodeploy lancé" >&2\n' > "$SROOT/current/autodeploy.sh"
chmod +x "$SROOT/current/autodeploy.sh"
start_api "$TMP/www" "$STOKEN"
cat > "$SD/deploy.env" <<EOF
DEPLOY_HOST=localhost
DEPLOY_USER=nobody
REMOTE_ROOT=$SROOT
EOF
setup() {
  env PATH="$SBIN:$PATH" FAKE_LOG="$FAKE_LOG" GITHUB_API="http://127.0.0.1:$API_PORT" GITHUB_REPO=o/r \
    GITHUB_TOKEN="$1" "$SD/autodeploy-setup.sh" >"$TMP/setup.out" 2>&1
}
conf="$SROOT/shared/autodeploy.env"

check_fails "setup : jeton refusé par GitHub" setup mauvais
check "setup : jeton refusé, rien d'écrit" test ! -e "$conf"
check "setup : jeton refusé, message clair" grep -q "GitHub refuse ce jeton" "$TMP/setup.out"
check "setup : jeton accepté" setup "$STOKEN"
check "setup : autodeploy.env en 600" eq "$(stat -f %Lp "$conf")" 600
check "setup : repo écrit" grep -qx "GITHUB_REPO=o/r" "$conf"
check "setup : jeton écrit" grep -qx "GITHUB_TOKEN=$STOKEN" "$conf"
check "setup : jeton jamais dans une commande ssh" test -z "$(grep -F "$STOKEN" "$FAKE_LOG/ssh-calls")"
check "setup : autodeploy lancé une fois" grep -q "autodeploy lancé" "$TMP/setup.out"
check "setup : pas de fichier .new restant" test ! -e "$conf.new"
stop_api
```

- [ ] **Step 2: Lancer les tests et constater l'échec**

Run: `deploy/tests/run.sh`
Expected: `FAIL - setup : jeton accepté` (script absent).

- [ ] **Step 3: Écrire `deploy/autodeploy-setup.sh`**

```bash
#!/usr/bin/env bash
# Configures the automatic deploy on the server (deploy/remote/autodeploy.sh), from the Mac.
# Asks for the GitHub token (fine-grained, read-only on this repo, "Contents: Read-only"), checks it can
# list the releases, writes $REMOTE_ROOT/shared/autodeploy.env in 600 through the SSH stdin (never on a
# command line), then runs autodeploy.sh once. GITHUB_TOKEN / GITHUB_REPO / GITHUB_API may come from
# the environment.
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=SCRIPTDIR/lib.sh
. "$DEPLOY_DIR/lib.sh"
load_env "$DEPLOY_DIR/deploy.env" DEPLOY_HOST DEPLOY_USER REMOTE_ROOT
SSH=(ssh -o BatchMode=yes "$DEPLOY_USER@$DEPLOY_HOST")
API="${GITHUB_API:-https://api.github.com}"
repo="${GITHUB_REPO:-$(git -C "$DEPLOY_DIR" remote get-url origin | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##')}"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "repo GitHub illisible : « $repo » (GITHUB_REPO=propriétaire/nom)"

if [ -n "${GITHUB_TOKEN:-}" ]; then
  token="$GITHUB_TOKEN"
else
  read -rsp "Jeton GitHub (lecture seule sur $repo) : " token
  echo >&2
fi
[ -n "$token" ] || die "jeton vide"

code="$(printf 'Authorization: Bearer %s\n' "$token" |
  curl -sS -m 30 -o /dev/null -w '%{http_code}' -H @- -H 'Accept: application/vnd.github+json' \
    "$API/repos/$repo/releases?per_page=1" 2>/dev/null || true)"
[ "$code" = 200 ] || die "GitHub refuse ce jeton pour $repo (HTTP $code) : accès au repo et droit « Contents: Read-only » ?"

printf 'GITHUB_REPO=%s\nGITHUB_TOKEN=%s\n' "$repo" "$token" |
  "${SSH[@]}" "umask 077; mkdir -p '$REMOTE_ROOT/shared' && cat > '$REMOTE_ROOT/shared/autodeploy.env.new' && chmod 600 '$REMOTE_ROOT/shared/autodeploy.env.new' && mv '$REMOTE_ROOT/shared/autodeploy.env.new' '$REMOTE_ROOT/shared/autodeploy.env'" >/dev/null ||
  die "écriture de $REMOTE_ROOT/shared/autodeploy.env impossible"
echo "autodeploy.env écrit sur le serveur (600)." >&2

echo "Premier passage de autodeploy.sh :" >&2
"${SSH[@]}" "BIJE_ROOT='$REMOTE_ROOT' '$REMOTE_ROOT/current/autodeploy.sh'" >/dev/null || true
"${SSH[@]}" "tail -n 5 '$REMOTE_ROOT/autodeploy/autodeploy.log' 2>/dev/null | sed 's/^/__BIJE__log=/'" |
  sed -n 's/.*__BIJE__log=//p' >&2 || true
```

`chmod +x deploy/autodeploy-setup.sh`

- [ ] **Step 4: Lancer les tests**

Run: `deploy/tests/run.sh`
Expected: `ALL OK`.

- [ ] **Step 5: Commit**

```bash
git add deploy/autodeploy-setup.sh deploy/tests/autodeploy_setup_test.sh
git commit -m "feat(deploy): autodeploy-setup.sh writes the server token config from the Mac"
```

---

### Task 4: Workflow GitHub Actions et documentation

**Files:**
- Create: `.github/workflows/server.yml`
- Modify: `deploy/README.md` (nouvelle section après « Déployer »)

**Interfaces:**
- Consumes: `deploy/build.sh`, `deploy/package.sh` (Task 1), `deploy/tests/run.sh`, `server/` (`cargo test` avec `TEST_DATABASE_URL`).
- Produces: à chaque push sur `main` touchant `server/**`, `deploy/**` ou le workflow : release GitHub `server-<id>` avec les deux fichiers ; 10 releases `server-*` gardées au plus.

- [ ] **Step 1: Écrire `.github/workflows/server.yml`**

```yaml
name: server

on:
  push:
    branches: [main]
    paths: ["server/**", "deploy/**", ".github/workflows/server.yml"]
  pull_request:
    branches: [main]
    paths: ["server/**", "deploy/**", ".github/workflows/server.yml"]
  workflow_dispatch:

permissions:
  contents: read

concurrency:
  group: server-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  test:
    runs-on: ubuntu-24.04
    services:
      postgres:
        image: postgres:16
        env:
          POSTGRES_PASSWORD: postgres
        ports: ["5432:5432"]
        options: >-
          --health-cmd pg_isready --health-interval 5s --health-timeout 5s --health-retries 10
    env:
      TEST_DATABASE_URL: postgres://postgres:postgres@localhost:5432/postgres
    steps:
      - uses: actions/checkout@v4
      - run: rustup toolchain install 1.98.1 --profile minimal && rustup default 1.98.1
      - uses: Swatinem/rust-cache@v2
        with:
          workspaces: server
      - name: cargo test
        working-directory: server
        run: cargo test --locked
      - name: deploy script tests
        run: deploy/tests/run.sh

  release:
    needs: test
    if: github.event_name != 'pull_request' && github.ref == 'refs/heads/main'
    runs-on: ubuntu-24.04
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@v4
      - uses: mlugg/setup-zig@v2
        with:
          version: 0.16.0
      - uses: taiki-e/install-action@v2
        with:
          tool: cargo-zigbuild@0.23.4
      - uses: Swatinem/rust-cache@v2
        with:
          workspaces: server
          key: zigbuild
      - name: build
        run: deploy/build.sh
      - name: package
        run: deploy/package.sh
      - name: publish
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          id="$(cat deploy/dist/BUILD_ID)"
          if gh release view "server-$id" >/dev/null 2>&1; then
            echo "server-$id existe déjà"
            exit 0
          fi
          gh release create "server-$id" \
            "deploy/dist/bije-server-$id.tar.gz" "deploy/dist/bije-server-$id.tar.gz.sha256" \
            --target "$GITHUB_SHA" --title "Serveur $id" --notes "Build automatique de $GITHUB_SHA" --latest
      - name: prune old releases
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          gh release list --limit 100 --json tagName,createdAt \
            --jq '[.[] | select(.tagName | startswith("server-"))] | sort_by(.createdAt) | reverse | .[10:] | .[].tagName' |
            while read -r t; do gh release delete "$t" --yes --cleanup-tag; done
```

- [ ] **Step 2: Vérifier le workflow**

Run: `actionlint .github/workflows/server.yml` (installer avec `brew install actionlint` s'il manque).
Expected: aucune sortie. Si `deploy/tests/run.sh` contient des vérifications propres au Mac (`stat -f`), les rendre portables dans le même commit avec un helper `file_mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }` dans `run.sh`, utilisé par les tests à la place de `stat -f %Lp`, et relancer `deploy/tests/run.sh` (`ALL OK`).

- [ ] **Step 3: Documenter dans `deploy/README.md`**

Ajouter après la section « Déployer » :

````markdown
## Déploiement automatique (GitHub → alwaysdata)

Chaque push sur `main` qui touche `server/` ou `deploy/` lance `.github/workflows/server.yml` :
`cargo test` (PostgreSQL 16 de test), tests des scripts, compilation (`deploy/build.sh`), archive
(`deploy/package.sh`), puis release GitHub `server-<build id>` (10 gardées). Les pull requests sont
testées mais jamais publiées.

Sur le serveur, la tâche planifiée lance `~/bije/current/autodeploy.sh` toutes les 2 minutes : il
installe une seule fois la release `server-*` la plus récente (téléchargement avec un jeton en lecture
seule, somme SHA-256, `release.sh activate`, attente de `/health`, retour arrière automatique). GitHub
n'a aucun accès au serveur.

- Journal : `~/bije/autodeploy/autodeploy.log` (`tail -f` pour suivre un déploiement).
- Pause : `touch ~/bije/autodeploy/disabled` ; reprise : `rm ~/bije/autodeploy/disabled`.
- Une release en échec est annulée puis ignorée ; seule une release plus récente est installée. Pour la
  retenter : `rm ~/bije/autodeploy/last-tag`.
- `deploy/deploy.sh` reste utilisable à la main ; les deux partagent le verrou `~/bije/deploy.lock`. Un
  build manuel plus récent n'est pas remplacé par une release déjà traitée.
- Jeton : GitHub > Settings > Developer settings > Fine-grained tokens, repo `bijsender` seul,
  permission « Contents: Read-only », expiration 1 an. Installer ou renouveler : `deploy/autodeploy-setup.sh`.
  Jeton expiré : le journal le dit une fois (« GitHub refuse l'accès… »).

Tâche planifiée (admin alwaysdata, Avancé > Tâches planifiées > Ajouter) :

- Type : exécuter une commande
- Commande : `/home/moncompte/bije/current/autodeploy.sh`
- Fréquence : `*/2 * * * *` (si l'admin refuse 2 minutes : la plus courte proposée)
````

- [ ] **Step 4: Commit**

```bash
git add .github/workflows/server.yml deploy/README.md deploy/tests
git commit -m "ci(server): test, build and publish a release on every server push to main"
```

---

### Task 5: Mise en service (avec Justin)

**Runs on:** Mac, GitHub, alwaysdata admin. Pas de code nouveau ; corriger dans un commit `fix(deploy): …` ce que les vérifications révèlent.

- [ ] **Step 1: Pousser sur `main`** [Justin donne le go ; le push déclenche le workflow]

```bash
git push origin <branche>:main
gh run watch "$(gh run list --workflow server.yml --limit 1 --json databaseId --jq '.[0].databaseId')"
gh release list --limit 3
```
Expected: jobs `test` et `release` verts ; une release `server-<id>` avec `bije-server-<id>.tar.gz` et `.sha256`.

- [ ] **Step 2: Installer la release courante à la main** [Mac]

`current` sur le serveur ne contient pas encore `autodeploy.sh` ni `lib.sh`. Depuis le même commit :

```bash
deploy/deploy.sh
```
Expected: `Déployé : <date>-<id>` avec le même `<id>` que la release GitHub.

- [ ] **Step 3: Créer le jeton** [Justin, github.com]

Settings > Developer settings > Personal access tokens > Fine-grained tokens > Generate new token :
nom `bije-autodeploy`, expiration 1 an, Repository access : Only select repositories → `bijsender`,
Permissions > Repository > Contents : Read-only. Rien d'autre.

- [ ] **Step 4: Configurer le serveur** [Justin colle le jeton à l'invite, rien n'est affiché]

```bash
deploy/autodeploy-setup.sh
```
Expected: `autodeploy.env écrit sur le serveur (600).` puis une ligne de journal `server-<id> déjà en place`.

- [ ] **Step 5: Tâche planifiée** [Justin, admin alwaysdata] — voir la section du README (Task 4 Step 3).

- [ ] **Step 6: Vérification de bout en bout** [Mac]

Modifier un commentaire dans `server/README.md`, commit `docs(server): …`, push sur `main` (go de Justin). Puis :

```bash
. deploy/deploy.env
gh run watch "$(gh run list --workflow server.yml --limit 1 --json databaseId --jq '.[0].databaseId')"
sleep 240
curl -fsS "$HEALTH_URL" | jq -r .version
ssh -o BatchMode=yes "$DEPLOY_USER@$DEPLOY_HOST" "tail -n 5 ~/bije/autodeploy/autodeploy.log | sed 's/^/__BIJE__log=/'" | sed -n 's/.*__BIJE__log=//p'
```
Expected: `/health` annonce le nouveau build id ; le journal montre `nouvelle release server-<id>` puis `Déployé : …-<id>`, moins de 5 minutes après la fin du workflow.

- [ ] **Step 7: Ledger** — noter la mise en service, la fréquence réellement acceptée par l'admin et la date d'expiration du jeton.

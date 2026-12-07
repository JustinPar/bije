#!/usr/bin/env bash
# Automatic deploy of the Bije server on alwaysdata, run every 2 minutes by an alwaysdata scheduled task.
# Installs, once, the newest GitHub release "server-<build id>" published by .github/workflows/server.yml:
# download with a read-only token, SHA-256 check, release.sh activate, health wait, rollback on failure.
# A release is tried once: after a failure (rolled back), only a newer release gets installed.
# Config $BIJE_ROOT/shared/autodeploy.env (chmod 600, written by deploy/autodeploy-setup.sh):
#   GITHUB_REPO, GITHUB_TOKEN; optional GITHUB_API, HEALTH_URL, HEALTH_TIMEOUT_SECS, SHUTDOWN_GRACE_SECS,
#   KEEP_RELEASES, MIN_FREE_MB, NOTIFY_CMD (shell command that gets each event line on stdin).
# State in $BIJE_ROOT/autodeploy/: last-tag, last-seen, last-error, autodeploy.log; a file `disabled`
# pauses it. Output: a run that changes nothing prints nothing; each event prints one line on stderr, so
# the scheduled task's output is the event stream.
set -euo pipefail
ROOT="${BIJE_ROOT:-$HOME/bije}"
# Normalize (repeated and trailing slashes, e.g. HOME=/home/x/) so release.sh's restart pattern matches.
ROOT="$(printf '%s' "$ROOT" | tr -s /)"
ROOT="${ROOT%/}"
export BIJE_ROOT="$ROOT"
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=SCRIPTDIR/../lib.sh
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

# log <message>: one event. Appended to the log, printed on stderr and, when NOTIFY_CMD is set, passed to
# it on stdin (60 s at most where `timeout` exists, without GITHUB_TOKEN in its environment). Never fails:
# a full disk or a broken NOTIFY_CMD must not stop a rollback.
log() {
  local msg="autodeploy: $*"
  { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >> "$LOG"; } 2>/dev/null || true
  printf '%s\n' "$msg" >&2 || true
  if [ -n "${NOTIFY_CMD:-}" ]; then
    local limit=()
    if command -v timeout >/dev/null 2>&1; then limit=(timeout 60); fi
    { printf '%s\n' "$msg" | env -u GITHUB_TOKEN ${limit[@]+"${limit[@]}"} bash -c "$NOTIFY_CMD" >/dev/null 2>&1; } 2>/dev/null || true
  fi
}
# fail <message>: logs the message unless it repeats the previous failure (a revoked token would
# otherwise be logged every 2 minutes), then exits 1.
fail() {
  if [ "$(cat "$STATE/last-error" 2>/dev/null || true)" != "$1" ]; then
    log "ÉCHEC : $1"
    { printf '%s\n' "$1" > "$STATE/last-error"; } 2>/dev/null || true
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
  | "\(.tag) \(.id) \(.tar) \(.sha)"' "$tmp/releases.json" 2>>"$LOG")" || fail "réponse GitHub illisible (releases)"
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
# Announced once per tag: a release that keeps failing before activation (bad archive, full disk) is
# retried at every run, silently (its failure is deduplicated by fail).
if [ "$tag" != "$(cat "$STATE/last-seen" 2>/dev/null || true)" ]; then
  log "nouvelle release $tag (en place : ${cur_id:-aucune})"
  { printf '%s\n' "$tag" > "$STATE/last-seen"; } 2>/dev/null || true
fi

eval "$(space_probe_snippet)"
out="$(bije_space_probe "$ROOT" "" 2>>"$LOG")"
space_ok "$(marked_value probe <<<"$out" || true)" "$(marked_value avail <<<"$out" || true)" "${MIN_FREE_MB:-1024}" 2>>"$LOG" ||
  fail "espace disque insuffisant pour installer $tag"

archive="bije-server-$id.tar.gz"
code="$(gh_get "$tar_url" "$tmp/$archive" application/octet-stream 300)"
[ "$code" = 200 ] || fail "téléchargement de $tag impossible (HTTP $code)"
code="$(gh_get "$sha_url" "$tmp/$archive.sha256" application/octet-stream 60)"
[ "$code" = 200 ] || fail "téléchargement de la somme de $tag impossible (HTTP $code)"
(cd "$tmp" && sha256_check "$archive.sha256" 2>>"$LOG") || fail "somme SHA-256 de $tag incorrecte : archive refusée"

mkdir "$tmp/release"
tar -xzf "$tmp/$archive" -C "$tmp/release" 2>>"$LOG" || fail "archive de $tag illisible"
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
if ! "$ROOT/releases/$rel/release.sh" activate "$rel" >>"$LOG" 2>&1; then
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

# shellcheck shell=bash disable=SC2016 # sourced by run.sh; single-quoted code runs in the fakes
# End-to-end test of deploy/deploy.sh on the Mac: a copy of deploy/ with a fake build.sh, the fakes of
# fakes.sh (ssh prints the account banner on stdout, then runs locally against a fake ~/bije tree; sftp
# copies locally; rsync always fails), and a local HTTP server standing in for /health.
# shellcheck source=SCRIPTDIR/fakes.sh
. "$DEPLOY_DIR/tests/fakes.sh"
D="$TMP/deploy"
FAKEBIN="$TMP/bin"
WWW="$TMP/www-deploy"
BIJE="$TMP/bije-deploy"
mkdir -p "$D/remote" "$WWW" "$BIJE/releases"
cp "$DEPLOY_DIR/deploy.sh" "$DEPLOY_DIR/lib.sh" "$D/"
cp "$DEPLOY_DIR/remote/release.sh" "$D/remote/"
make_fakes "$FAKEBIN"

# Fake build: a "binary" that prints FAKE_VERSION (default FAKE_BUILD_ID) for `version`.
cat > "$D/build.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
dist="$(dirname "$0")/dist"
mkdir -p "$dist"
printf '#!/bin/sh\n[ "$1" = version ] && echo %s\n' "${FAKE_VERSION:-$FAKE_BUILD_ID}" > "$dist/server"
chmod +x "$dist/server"
printf '%s\n' "$FAKE_BUILD_ID" > "$dist/BUILD_ID"
mkdir -p "$dist/ai"
echo '// ai' > "$dist/ai/bridge.mjs"
echo "$FAKE_BUILD_ID" >> "$FAKE_LOG/builds"
EOF
chmod +x "$D/build.sh"

# Fake Service restart: the "new process" publishes /health for the build `current` points at, with a
# new start time. FAKE_BAD_BUILD starts with its database down; FAKE_RESTART_FAIL fails the restart
# itself after the switch (like an SSH drop in the middle of activate).
cat > "$TMP/fake-restart.sh" <<'EOF'
#!/usr/bin/env bash
id="$(cat "$BIJE_ROOT/current/BUILD_ID")"
[ "$id" = "${FAKE_RESTART_FAIL:-}" ] && exit 1
status=ok; [ "$id" = "${FAKE_BAD_BUILD:-}" ] && status=down
printf '{"status":"%s","version":"%s","started_at":"%s"}' "$status" "$id" "$(date +%s)-$RANDOM" > "$FAKE_WWW/health"
EOF
chmod +x "$TMP/fake-restart.sh"

start_http "$WWW"
cat > "$D/deploy.env" <<EOF
DEPLOY_HOST=localhost
DEPLOY_USER=nobody
REMOTE_ROOT=$BIJE
MIN_FREE_MB=1024
HEALTH_URL=http://127.0.0.1:$HTTP_PORT/health
HEALTH_TIMEOUT_SECS=3
SHUTDOWN_GRACE_SECS=1
RESTART_MODE=signal
EOF

# run_deploy <build id> [VAR=value...]: runs the copied deploy.sh with the fakes; its output goes to
# $TMP/last.out (and is appended to $TMP/deploy.out).
run_deploy() {
  local id="$1" rc=0
  shift
  env PATH="$FAKEBIN:$PATH" FAKE_BUILD_ID="$id" FAKE_LOG="$TMP" FAKE_WWW="$WWW" HEALTH_POLL_SECS=1 \
    BIJE_RESTART_CMD="'$TMP/fake-restart.sh'" "$@" "$D/deploy.sh" deploy >"$TMP/last.out" 2>&1 </dev/null || rc=$?
  cat "$TMP/last.out" >> "$TMP/deploy.out"
  return "$rc"
}
current_build() { cat "$BIJE/current/BUILD_ID"; }
served_build() { jq -r .version "$WWW/health"; }
builds() { wc -l < "$TMP/builds" | tr -d ' '; }
said() { grep -qF "$1" "$TMP/last.out"; }

check "premier déploiement (b1)" run_deploy b1
check "current = b1" eq "$(current_build)" b1
check "health sert b1" eq "$(served_build)" b1
check "envoi par sftp -b (pas de rsync)" grep -q '^put ".*/dist/server" ".*/releases/[^/]*-b1/server"$' "$TMP/sftp-calls"
check "envoi : scripts distants inclus" grep -q '/release.sh"$' "$TMP/sftp-calls"
check "envoi : programme d'IA à côté du binaire" test -f "$BIJE/current/ai/bridge.mjs"
check "envoi : binaire en 750 (chmod par ssh)" eq "$(file_mode "$BIJE/current/server")" 750
check "envoi : release.sh exécutable" test -x "$BIJE/current/release.sh"
check "deuxième déploiement (b2)" run_deploy b2
check "current = b2" eq "$(current_build)" b2

check_fails "échec simulé : deploy.sh échoue" run_deploy b3 DEPLOY_SIMULATE_FAILURE=1
check "échec simulé : retour à b2" eq "$(current_build)" b2
check "échec simulé : health sert de nouveau b2" eq "$(served_build)" b2
check "échec simulé : retour arrière confirmé malgré la bannière" said "Retour arrière OK : b2"

check_fails "binaire qui démarre sans base : deploy.sh échoue" run_deploy b4 FAKE_BAD_BUILD=b4
check "base absente : retour à b2" eq "$(current_build)" b2
check "base absente : health sert de nouveau b2" eq "$(served_build)" b2

check_fails "activate refusée (binaire d'une autre version) : deploy.sh échoue" run_deploy b5 FAKE_VERSION=autre
check "activate refusée : message clair" said "activation refusée, current inchangé"
check "activate refusée : current reste b2" eq "$(current_build)" b2
check "activate refusée : pas de retour arrière" test -z "$(grep -F "retour à la release précédente" "$TMP/last.out")"

check_fails "activate interrompue après la bascule : deploy.sh échoue" run_deploy b6 FAKE_RESTART_FAIL=b6
check "activate interrompue : retour arrière annoncé" said "Activation interrompue après la bascule"
check "activate interrompue : retour à b2" eq "$(current_build)" b2
check "activate interrompue : health sert de nouveau b2" eq "$(served_build)" b2
check "activate interrompue : retour arrière confirmé" said "Retour arrière OK : b2"

check_fails "écriture de test refusée : déploiement refusé" run_deploy b7 FAKE_PROBE=fail
check "écriture de test refusée : message clair" said "espace disque insuffisant"
check "écriture de test refusée : rien n'est construit" eq "$(builds)" 6
check_fails "quota renseigné et presque plein : déploiement refusé" run_deploy b7 QUOTA_MB=10240 FAKE_USED_MB=9800
check "quota presque plein : rien n'est construit" eq "$(builds)" 6
check "quota presque plein : current reste b2" eq "$(current_build)" b2

check "prune en échec : le déploiement reste un succès" run_deploy b8 FAKE_PRUNE_FAIL=1
check "prune en échec : signalé sans gravité" said "prune échoué (sans gravité)"
check "prune en échec : current = b8" eq "$(current_build)" b8

check_fails "envoi SFTP en échec : déploiement refusé" run_deploy b9 FAKE_SFTP_FAIL=1
check "envoi SFTP en échec : message clair" said "envoi SFTP de la release"
check "envoi SFTP en échec : current reste b8" eq "$(current_build)" b8

# Lock: a deploy in progress (fresh lock) makes a second one stop before touching anything.
mkdir -p "$BIJE/deploy.lock"
before="$(readlink "$BIJE/current")"
check_fails "deploy : refusé quand deploy.lock est pris" run_deploy b10
check "deploy : verrou pris, current inchangé" eq "$(readlink "$BIJE/current")" "$before"
check "deploy : verrou d'un autre déploiement conservé" test -d "$BIJE/deploy.lock"
# A stale lock (older than 30 minutes) is taken over, and released at the end.
touch -t 202001010000 "$BIJE/deploy.lock"
check "deploy : verrou abandonné repris" run_deploy b10
check "deploy : verrou libéré après le déploiement" test ! -e "$BIJE/deploy.lock"
check "deploy : lib.sh envoyé dans la release" test -f "$BIJE/current/lib.sh"

# check: reads current/BUILD_ID through the banner and waits for /health to serve it.
run_check() {
  env PATH="$FAKEBIN:$PATH" FAKE_LOG="$TMP" HEALTH_POLL_SECS=1 "$D/deploy.sh" check >"$TMP/last.out" 2>&1 </dev/null
}
check "check : health sert la release de current (b8)" run_check
printf '{"status":"ok","version":"autre","started_at":"x"}' > "$WWW/health"
check_fails "check : health sert un autre build" run_check
stop_http

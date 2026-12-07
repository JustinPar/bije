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
# Fake autodeploy.sh: logs one line, and one on stderr (must not reach the Mac: detached run).
# shellcheck disable=SC2016 # expanded by the fake, not here
printf '#!/bin/sh\nmkdir -p "$BIJE_ROOT/autodeploy"\necho "autodeploy lancé" >> "$BIJE_ROOT/autodeploy/autodeploy.log"\necho "sortie du lancement" >&2\n' > "$SROOT/current/autodeploy.sh"
chmod +x "$SROOT/current/autodeploy.sh"
start_api "$TMP/www" "$STOKEN"
cat > "$SD/deploy.env" <<EOF
DEPLOY_HOST=localhost
DEPLOY_USER=nobody
REMOTE_ROOT=$SROOT
EOF
setup() {
  env PATH="$SBIN:$PATH" FAKE_LOG="$FAKE_LOG" GITHUB_API="http://127.0.0.1:$API_PORT" GITHUB_REPO=o/r \
    GITHUB_TOKEN="$1" SETUP_WAIT_SECS=1 "$SD/autodeploy-setup.sh" >"$TMP/setup.out" 2>&1
}
conf="$SROOT/shared/autodeploy.env"

check_fails "setup : jeton refusé par GitHub" setup mauvais
check "setup : jeton refusé, rien d'écrit" test ! -e "$conf"
check "setup : jeton refusé, message clair" grep -q "GitHub refuse ce jeton" "$TMP/setup.out"
check "setup : jeton accepté" setup "$STOKEN"
check "setup : autodeploy.env en 600" eq "$(file_mode "$conf")" 600
check "setup : repo écrit" grep -qx "GITHUB_REPO=o/r" "$conf"
check "setup : jeton écrit" grep -qx "GITHUB_TOKEN=$STOKEN" "$conf"
check "setup : jeton jamais dans une commande ssh" test -z "$(grep -F "$STOKEN" "$FAKE_LOG/ssh-calls")"
check "setup : autodeploy lancé, fin du journal affichée" grep -q "autodeploy lancé" "$TMP/setup.out"
check "setup : autodeploy détaché (nohup, en arrière-plan)" grep -q "nohup .*autodeploy.sh' </dev/null >/dev/null 2>&1 &$" "$FAKE_LOG/ssh-calls"
check "setup : sortie de autodeploy hors du canal SSH" test -z "$(grep "sortie du lancement" "$TMP/setup.out")"
check "setup : pas de fichier .new restant" test ! -e "$conf.new"
stop_api

# shellcheck shell=bash disable=SC2016 # sourced by run.sh; single-quoted code runs in the fakes
# Test of deploy/bootstrap.sh on the Mac with the fakes of fakes.sh (ssh runs locally on a fake home):
# a good run writes shared/.env (600), a failing render never replaces the production .env.
# shellcheck source=SCRIPTDIR/fakes.sh
. "$DEPLOY_DIR/tests/fakes.sh"
BD="$TMP/deploy"
BBIN="$TMP/bin"
BROOT="$TMP/home/bije"
mkdir -p "$BD" "$TMP/nopython"
cp "$DEPLOY_DIR/bootstrap.sh" "$DEPLOY_DIR/lib.sh" "$BD/"
make_fakes "$BBIN"
printf '#!/bin/sh\nexit 1\n' > "$TMP/nopython/python3"
chmod +x "$TMP/nopython/python3"
echo "fake-p8" > "$TMP/AuthKey.p8"
cat > "$BD/deploy.env" <<EOF
DEPLOY_HOST=localhost
DEPLOY_USER=nobody
REMOTE_ROOT=$BROOT
DB_HOST=postgresql-famille.alwaysdata.net
DB_NAME=famille_bije
DB_USER=famille_bije
OLLAMA_TS_IP=100.101.102.103
EOF

TOK=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
# run_bootstrap [VAR=value...] -- [args]: types the password "s3cret" then the gate secret (BOOT_TOKEN,
# default $TOK) on stdin.
run_bootstrap() {
  local envs=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done
  [ "${1:-}" = -- ] && shift
  printf 's3cret\n%s\n' "${BOOT_TOKEN-$TOK}" | env PATH="$BBIN:$PATH" FAKE_LOG="$TMP" APNS_KEY_LOCAL="$TMP/AuthKey.p8" ${envs[@]+"${envs[@]}"} \
    "$BD/bootstrap.sh" "$@" >"$TMP/boot.out" 2>&1
}
envfile="$BROOT/shared/.env"

check "bootstrap : premier passage" run_bootstrap
check "bootstrap : .env écrit avec DATABASE_URL" grep -q "^DATABASE_URL='postgres://famille_bije:s3cret@" "$envfile"
check "bootstrap : .env avec le secret de la porte" grep -qx "AI_TOKEN=$TOK" "$envfile"
check "bootstrap : .env en 600" eq "$(file_mode "$envfile")" 600
check "bootstrap : clé APNs copiée en 600" eq "$(file_mode "$BROOT/shared/secrets/AuthKey_S52CQLGGRK.p8")" 600
cp "$envfile" "$TMP/env.before"
check_fails "bootstrap : rendu du .env en échec (python3 absent)" run_bootstrap PATH="$TMP/nopython:$BBIN:$PATH" -- --rewrite-env
check "bootstrap : rendu en échec, message clair" grep -qF ".env non généré : rien n'a été modifié" "$TMP/boot.out"
check "bootstrap : rendu en échec, .env de production intact" cmp -s "$envfile" "$TMP/env.before"
check "bootstrap : rendu en échec, pas de .env.new" test ! -e "$BROOT/shared/.env.new"
check "bootstrap : clé APNs envoyée par sftp -b" grep -q '^put ".*/AuthKey.p8" ".*/secrets/AuthKey_S52CQLGGRK.p8.new"$' "$TMP/sftp-calls"
check "bootstrap : clé APNs identique" cmp -s "$TMP/AuthKey.p8" "$BROOT/shared/secrets/AuthKey_S52CQLGGRK.p8"
check "bootstrap : pas de clé .new restante" test ! -e "$BROOT/shared/secrets/AuthKey_S52CQLGGRK.p8.new"
# A copy that arrives altered (checksum read back by marker) never replaces the production .env.
mkdir -p "$TMP/badsha"
printf '#!/bin/sh\necho 0000  "$1"\n' > "$TMP/badsha/sha256sum"
chmod +x "$TMP/badsha/sha256sum"
check_fails "bootstrap : .env reçu altéré" run_bootstrap PATH="$TMP/badsha:$BBIN:$PATH" -- --rewrite-env
check "bootstrap : .env altéré, message clair" grep -qF ".env reçu altéré sur le serveur" "$TMP/boot.out"
check "bootstrap : .env altéré, .env de production intact" cmp -s "$envfile" "$TMP/env.before"
check "bootstrap : .env altéré, pas de .env.new" test ! -e "$BROOT/shared/.env.new"
check_fails "bootstrap : écriture de test refusée" run_bootstrap FAKE_PROBE=fail -- --rewrite-env
check "bootstrap : écriture refusée, .env intact" cmp -s "$envfile" "$TMP/env.before"
cp "$envfile" "$TMP/env.before"
check_fails "bootstrap : secret de la porte mal formé" eval 'BOOT_TOKEN=not-hex run_bootstrap -- --rewrite-env'
check "bootstrap : secret mal formé, message clair" grep -qF ".env non généré : rien n'a été modifié" "$TMP/boot.out"
check "bootstrap : secret mal formé, .env de production intact" cmp -s "$envfile" "$TMP/env.before"
check_fails "bootstrap : secret de la porte vide" eval 'BOOT_TOKEN= run_bootstrap -- --rewrite-env'
check "bootstrap : secret vide, .env de production intact" cmp -s "$envfile" "$TMP/env.before"
check_fails "bootstrap : secret absent du terminal" grep -qF "$TOK" "$TMP/boot.out"

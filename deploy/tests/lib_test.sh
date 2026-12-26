# shellcheck shell=bash disable=SC2034,SC2016,SC2012 # sourced by run.sh; fixtures read by lib.sh
# Tests of deploy/lib.sh (sourced by run.sh): wait_for_restart and wait_for_old_exit against a local
# HTTP server, render_env, space_ok, check_remote_space (fake ssh/dd/df/du).
# shellcheck source=SCRIPTDIR/../lib.sh
. "$DEPLOY_DIR/lib.sh"
# shellcheck source=SCRIPTDIR/fakes.sh
. "$DEPLOY_DIR/tests/fakes.sh"
mkdir -p "$TMP/nopython"
printf '#!/bin/sh\nexit 1\n' > "$TMP/nopython/python3"
chmod +x "$TMP/nopython/python3"

PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
mkdir -p "$TMP/www"
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$TMP/www" >/dev/null 2>&1 &
HTTP_PID=$!
for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && break; sleep 0.1; done
URL="http://127.0.0.1:$PORT/health"
export HEALTH_POLL_SECS=1

printf '%s' '{"status":"ok","db":"ok","ai":"ok","version":"b2","started_at":"t2"}' > "$TMP/www/health"
check "nouvelle version et nouveau démarrage" wait_for_restart "$URL" b2 t1 3 2>/dev/null
check "premier déploiement (pas d'ancien started_at)" wait_for_restart "$URL" b2 "" 3 2>/dev/null
check_fails "même started_at : c'est encore l'ancien processus" wait_for_restart "$URL" b2 t2 2 2>/dev/null
check_fails "mauvaise version" wait_for_restart "$URL" b1 "" 2 2>/dev/null
check "ancien processus parti (autre started_at)" wait_for_old_exit "$URL" t1 2 2>/dev/null
check "pas d'ancien processus à attendre" wait_for_old_exit "$URL" "" 1 2>/dev/null
check_fails "l'ancien processus répond encore après le délai de grâce" wait_for_old_exit "$URL" t2 2 2>/dev/null
printf '%s' '{"status":"degraded","db":"ok","ai":"down","version":"b2","started_at":"t3"}' > "$TMP/www/health"
check "status degraded (IA absente) : pas de retour arrière" wait_for_restart "$URL" b2 t1 3 2>/dev/null
printf '%s' '{"status":"down","db":"down","version":"b2","started_at":"t3"}' > "$TMP/www/health"
check_fails "status down" wait_for_restart "$URL" b2 t1 2 2>/dev/null
rm -f "$TMP/www/health"
check_fails "aucune réponse" wait_for_restart "$URL" b2 "" 2 2>/dev/null
check "ancien processus arrêté (plus de réponse)" wait_for_old_exit "$URL" t2 2 2>/dev/null
kill "$HTTP_PID" 2>/dev/null; wait "$HTTP_PID" 2>/dev/null

# A neutral account name: the scripts must work for any alwaysdata account.
REMOTE_ROOT=/home/famille/bije
DB_HOST=postgresql-famille.alwaysdata.net
DB_NAME=famille_bije
DB_USER=famille_bije
OLLAMA_TS_IP=100.101.102.103
TOK=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
ENV_OUT="$(render_env "p@ss:w/rd\$x'y" "$TOK")"
has_line() { grep -qxF "$1" <<<"$ENV_OUT"; }
check "DATABASE_URL entre apostrophes, mot de passe encodé" has_line "DATABASE_URL='postgres://famille_bije:p%40ss%3Aw%2Frd%24x%27y@postgresql-famille.alwaysdata.net:5432/famille_bije'"
check "BIND_ADDR loopback 8300" has_line "BIND_ADDR=127.0.0.1:8300"
check "PUBLIC_URL" has_line "PUBLIC_URL=https://bije.pariente.org"
check "MEDIA_DIR dans le home" has_line "MEDIA_DIR=/home/famille/bije/shared/media"
check "AI_URL vers la porte Ollama (11435) via Tailscale" has_line "AI_URL=http://100.101.102.103:11435"
check "AI_TOKEN de la porte" has_line "AI_TOKEN=$TOK"
check_fails "render_env échoue sans secret de la porte" eval 'render_env secret >/dev/null 2>&1'
check_fails "render_env échoue sur un secret court" eval 'render_env secret abc123 >/dev/null 2>&1'
check_fails "render_env échoue sur un secret en majuscules" eval 'render_env secret "$(tr a-f A-F <<<"$TOK")" >/dev/null 2>&1'
check "render_env : secret mal formé, rien d'écrit" test -z "$(render_env secret abc 2>/dev/null)"
check "AI_PROXY Tailscale" has_line "AI_PROXY=http://127.0.0.1:8301"
check "APNS_SANDBOX=false (TestFlight)" has_line "APNS_SANDBOX=false"
check "SHUTDOWN_GRACE_SECS=30 par défaut" has_line "SHUTDOWN_GRACE_SECS=30"
check "clé APNs hors web" has_line "APNS_KEY_PATH=/home/famille/bije/shared/secrets/AuthKey_S52CQLGGRK.p8"
check "aucun HTTP_PROXY global" test -z "$(grep -E '^(HTTP_PROXY|HTTPS_PROXY|ALL_PROXY)=' <<<"$ENV_OUT")"
check "render_env : WHISPER_URL par la porte" grep -q '^WHISPER_URL=http://.*:11435/whisper/inference$' <<<"$ENV_OUT"
check "render_env : délai de Whisper" grep -qx 'WHISPER_TIMEOUT_SECS=300' <<<"$ENV_OUT"
check "render_env : audio gardé par défaut" grep -qx 'VOICE_AUDIO_RETENTION_DAYS=' <<<"$ENV_OUT"
check "render_env : seuil de l'alerte disque" grep -qx 'DISK_ALERT_GB=12' <<<"$ENV_OUT"
check "render_env : pas de clé Klipy par défaut" grep -qx 'KLIPY_API_KEY=' <<<"$(unset KLIPY_API_KEY; render_env secret "$TOK")"
check "render_env : clé Klipy reprise de l'environnement" grep -qx 'KLIPY_API_KEY=klipy-test-123' <<<"$(KLIPY_API_KEY=klipy-test-123 render_env secret "$TOK")"
check "render_env : pas d'exploitant par défaut" grep -qx "OPERATOR_NAME=''" <<<"$(unset OPERATOR_NAME; render_env secret "$TOK")"
check "render_env : exploitant repris de l'environnement" grep -qx "OPERATOR_NAME='Les Amis du Nord'" <<<"$(OPERATOR_NAME='Les Amis du Nord' render_env secret "$TOK")"
check "render_env : contact repris de l'environnement" grep -qx "OPERATOR_CONTACT='contact@exemple.fr'" <<<"$(OPERATOR_CONTACT=contact@exemple.fr render_env secret "$TOK")"
check_fails "render_env refuse une apostrophe droite dans l'exploitant" eval 'OPERATOR_NAME="L'"'"'Amicale" render_env secret "$TOK" >/dev/null 2>&1'

check_fails "render_env échoue si l'encodage échoue (python3 absent)" eval 'PATH="$TMP/nopython:$PATH" render_env secret "$TOK" >/dev/null 2>&1'
check "render_env échoue sans rien écrire" test -z "$(PATH="$TMP/nopython:$PATH" render_env secret "$TOK" 2>/dev/null)"

# space_ok <probe> <df_avail_mb> <min_free_mb> [<used_mb> <quota_mb>]
check "espace : écriture de test OK, sans quota (sonde seule)" space_ok ok 500000 1024 2>/dev/null
check_fails "espace : écriture de test refusée (quota plein)" space_ok fail 500000 1024 2>/dev/null
check_fails "espace : sonde sans réponse" space_ok "" 500000 1024 2>/dev/null
check_fails "espace : disque partagé presque plein" space_ok ok 800 1024 2>/dev/null
check "espace : 3 Go libres sur le quota" space_ok ok 500000 1024 7000 10240 2>/dev/null
check_fails "espace : quota presque plein (estimation du)" space_ok ok 500000 1024 9800 10240 2>/dev/null
check_fails "espace : estimation du illisible" space_ok ok 500000 1024 "" 10240 2>/dev/null

# check_remote_space runs the real remote command through the fake ssh (bash -c) with fake dd/df/du.
make_fakes "$TMP/fakebin"
REMOTE_ROOT="$TMP/remote-root"
crs() ( env PATH="$TMP/fakebin:$PATH" FAKE_LOG="$TMP" "$@" bash -c 'check_remote_space ssh host' 2>"$TMP/crs.err" )
export -f check_remote_space space_ok die space_probe_snippet marked_value
export REMOTE_ROOT
check "sonde : espace suffisant" crs QUOTA_MB= MIN_FREE_MB=1024
check "sonde : QUOTA_MB vide, pas d'estimation du" test ! -e "$TMP/du-calls"
check "sonde : QUOTA_MB vide, quota du ignoré" crs QUOTA_MB= FAKE_USED_MB=999999
check_fails "sonde : écriture de test refusée" crs QUOTA_MB= FAKE_PROBE=fail
check "sonde : message clair" grep -q "écriture de test de 64 Mo a échoué" "$TMP/crs.err"
check "sonde : fichier de test supprimé" test ! -e "$REMOTE_ROOT/.space-probe"
check_fails "sonde : disque presque plein" crs QUOTA_MB= FAKE_AVAIL_MB=500
check "sonde + quota : marge du suffisante" crs QUOTA_MB=10240 FAKE_USED_MB=2000
check "sonde + quota : du appelé" test -s "$TMP/du-calls"
check_fails "sonde + quota : marge du insuffisante" crs QUOTA_MB=10240 FAKE_USED_MB=9800
export -n REMOTE_ROOT

# Marked values (the fake ssh prints a banner with decoys, its last line without a newline).
BANNER_OUT="$(printf 'BOT SORARE\nprobe=fail\n__BIJE__other=x\nhelp line __BIJE__v=one\n__BIJE__v=two words\n')"
check "marked_value : dernière valeur du marqueur" eq "$(marked_value v <<<"$BANNER_OUT")" "two words"
check "marked_value : marqueur collé à une ligne de bannière" eq "$(printf 'banner tail __BIJE__k=b1\n' | marked_value k)" b1
check "marked_value : valeur vide acceptée" eq "$(printf '__BIJE__k=\n' | marked_value k)" ""
check_fails "marked_value : pas de marqueur, échec" marked_value probe <<<"$BANNER_OUT"
SSHF=(env PATH="$TMP/fakebin:$PATH" ssh -o BatchMode=yes host)
check "remote_value à travers la bannière" eq "$(remote_value build_id "echo b42" "${SSHF[@]}")" b42
check "remote_value : sortie de readlink" eq "$(mkdir -p "$TMP/rv/releases/r1" && ln -sfn releases/r1 "$TMP/rv/current" &&
  remote_value current "readlink '$TMP/rv/current'" "${SSHF[@]}")" releases/r1
check_fails "remote_value : commande distante en échec" remote_value x "false" "${SSHF[@]}"
check_fails "remote_value : readlink d'un lien absent" remote_value x "readlink '$TMP/rv/absent'" "${SSHF[@]}"
check "sftp_quote : guillemets et barres obliques inverses" eq "$(sftp_quote 'a "b"\c d')" '"a \"b\"\\c d"'

# Rate limit of verify.sh: per-client key read from the Service log by verify-remote.sh rate-limit-key.
LOGS="$TMP/logs/services"
mkdir -p "$LOGS/2026"
printf '%s\n' '[01/Oct/2026:00:00:00 +0200] [12345] STDOUT: {"level":"INFO","fields":{"message":"rate_limited key=127.0.0.1"}}' > "$LOGS/2026/30617-2026-01-01.log"
touch -t 202601010000 "$LOGS/2026/30617-2026-01-01.log"
rk() { env PATH="$TMP/fakebin:$PATH" BIJE_SERVICE_LOGS="$LOGS" ssh host "'$DEPLOY_DIR/remote/verify-remote.sh' rate-limit-key"; }
RK0="$(rk)"
check "rate-limit-key : compte lu par marqueur" eq "$(marked_value count <<<"$RK0")" 1
printf '%s\n' '[01/Oct/2026:12:00:00 +0200] [12346] STDOUT: {"fields":{"message":"listening"}}' '[01/Oct/2026:12:01:00 +0200] [12346] STDOUT: {"level":"INFO","fields":{"message":"rate_limited key=198.51.100.50"}}' > "$LOGS/2026/30617-2026-10-01.log"
printf '%s\n' '[01/Oct/2026:12:02:00 +0200] [12347] STDOUT: {"msg":"tailscaled"}' > "$LOGS/2026/30618-2026-10-01.log"
RK1="$(rk)"
check "rate-limit-key : dernière clé du fichier le plus récent qui en a une" eq "$(marked_value key <<<"$RK1")" 198.51.100.50
check "rate-limit-key : nouveau compte" eq "$(marked_value count <<<"$RK1")" 2
check "rate-limit-key : pas de journal, compte 0" eq "$(env BIJE_SERVICE_LOGS="$TMP/none" "$DEPLOY_DIR/remote/verify-remote.sh" rate-limit-key | marked_value count)" 0
rlv() { rate_limit_verdict "$@" >/dev/null; }
check "verdict : 429 et clé = IP publique du Mac" rlv " 401 429" "$RK0" "$RK1" 198.51.100.50
check_fails "verdict : clé 127.0.0.1 (seau unique)" rlv " 401 429" "$RK0" "$(printf '__BIJE__count=2\n__BIJE__key=127.0.0.1\n')" 198.51.100.50
check_fails "verdict : aucun 429" rlv " 401 401" "$RK0" "$RK1" 198.51.100.50
check_fails "verdict : aucune nouvelle ligne journalisée" rlv " 429" "$RK1" "$RK1" 198.51.100.50
check_fails "verdict : journal illisible" rlv " 429" "BOT SORARE" "$RK1" 198.51.100.50
check_fails "verdict : IP du Mac inconnue" rlv " 429" "$RK0" "$RK1" ""
check "verdict : message sans X-Real-IP" test -z "$(rate_limit_verdict " 401" "$RK0" "$RK1" 1.2.3.4 | grep -i real-ip)"

check "aucun compte alwaysdata en dur dans les scripts" \
  test -z "$(grep -ln moncompte "$DEPLOY_DIR"/*.sh "$DEPLOY_DIR"/remote/*.sh 2>/dev/null)"

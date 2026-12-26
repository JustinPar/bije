# shellcheck shell=bash
# Shared helpers of the deploy scripts. Sourced, never executed.

die() { echo "$(basename "$0"): $*" >&2; exit 1; }

# load_env <file> <required var...>: exports the variables of deploy.env and checks the listed ones.
load_env() {
  local file="$1" v
  shift
  [ -f "$file" ] || die "fichier absent : $file (cp deploy/deploy.env.example deploy/deploy.env, puis l'ajuster)"
  set -a
  # shellcheck source=/dev/null
  . "$file"
  set +a
  for v in "$@"; do
    [ -n "${!v:-}" ] || die "$v manquant dans $file"
  done
}

# health_field <json> <field>: prints .<field> of a /health body, empty when absent or not JSON.
health_field() { jq -r ".$2 // empty" <<<"$1" 2>/dev/null || true; }

# Remote output is never parsed as a whole: the account's dotfiles may print a banner on stdout for
# every SSH session, even non-interactive ones. A value the Mac reads is printed on the server as a
# marked line "__BIJE__<key>=<value>" (single-line values) and extracted by its marker only.

# marked_value <key>: reads remote output on stdin and prints the value of the LAST
# "__BIJE__<key>=" marker, which may follow other text on its line. Fails when there is none.
marked_value() {
  awk -v m="__BIJE__$1=" '(i = index($0, m)) { v = substr($0, i + length(m)); found = 1 } END { if (!found) exit 1; print v }'
}

# remote_value <key> <remote command> <ssh command...>: runs <remote command> on the server (its
# stdout, one line, is the value) and prints that value, extracted by its marker. Fails when the
# command fails or no marker comes back.
remote_value() {
  local key="$1" cmd="$2" out
  shift 2
  out="$("$@" "v=\$($cmd) || exit \$?; printf '__BIJE__%s=%s\n' '$key' \"\$v\"")" || return
  marked_value "$key" <<<"$out"
}

# rate_limit_verdict <http codes> <before> <after> <operator ip>: verdict of verify.sh's rate-limit
# step. <before>/<after> are the outputs of `verify-remote.sh rate-limit-key` around the burst
# (__BIJE__count, __BIJE__key). Passes when a 429 came back AND the server logged a new 429 whose key
# is <operator ip>, the Mac's public address: per-client keying, not one bucket for everyone behind the
# proxy (127.0.0.1). Prints the verdict; fails with the reason.
rate_limit_verdict() {
  local codes="$1" ip="$4" n0 n1 key
  n0="$(marked_value count <<<"$2" || true)"
  n1="$(marked_value count <<<"$3" || true)"
  key="$(marked_value key <<<"$3" || true)"
  case "$codes" in
    *429*) ;;
    *) echo "aucun 429 en 15 essais avec en-têtes forgés :$codes (le proxy ajoute-t-il l'IP du client à droite de X-Forwarded-For ?)"; return 1 ;;
  esac
  if ! [[ "$n0" =~ ^[0-9]+$ && "$n1" =~ ^[0-9]+$ ]]; then
    echo "journal du Service illisible (verify-remote.sh rate-limit-key : « $3 »)"
    return 1
  fi
  if [ "$n1" -le "$n0" ]; then
    echo "429 reçu mais aucune nouvelle ligne « rate_limited key= » dans ~/admin/logs/services/<YYYY>/ (RUST_LOG=info ?)"
    return 1
  fi
  if [ -z "$ip" ]; then
    echo "adresse publique du Mac inconnue (api.ipify.org injoignable : relancer avec OPERATOR_IP=<adresse>)"
    return 1
  fi
  if [ "$key" != "$ip" ]; then
    echo "clé de limitation « $key », attendu l'adresse publique du Mac « $ip » (127.0.0.1 = un seul seau pour tous)"
    return 1
  fi
  echo "limitation par client : 429 sur la clé $key (adresse publique du Mac), en-têtes forgés ignorés :$codes"
}

# File transfers use SFTP (the subsystem's stream stays clean whatever the dotfiles print), never rsync
# or a plain SSH stream. sftp_quote <path>: the path as a double-quoted sftp batch argument.
sftp_quote() {
  local s="${1//\\/\\\\}"
  printf '"%s"' "${s//\"/\\\"}"
}

# sftp_batch <user@host>: runs the sftp batch read on stdin, stopping at the first failing command
# (a leading "-" tolerates a failure). Its command echo is dropped, errors stay on stderr.
sftp_batch() { sftp -b - -o BatchMode=yes "$1" >/dev/null; }

# wait_for_restart <url> <version> <old_started_at> <timeout_secs>
# Succeeds once <url> answers 2xx JSON with .version == <version>, .started_at != <old_started_at>
# and .status != "down" ("degraded", the AI being unreachable, is a success). Pass "" as
# <old_started_at> when any start time will do. Each request may take 10 s (the AI probe takes up to 2 s).
wait_for_restart() {
  local url="$1" want="$2" old="$3" timeout="$4" body="" version="" started="" status=""
  local deadline=$((SECONDS + timeout))
  while [ "$SECONDS" -lt "$deadline" ]; do
    body="$(curl -fsS -m 10 "$url" 2>/dev/null || true)"
    if [ -n "$body" ]; then
      version="$(health_field "$body" version)"
      started="$(health_field "$body" started_at)"
      status="$(health_field "$body" status)"
      if [ "$version" = "$want" ] && [ -n "$started" ] && [ "$started" != "$old" ] && [ "$status" != "down" ]; then
        echo "health OK : $body" >&2
        return 0
      fi
    fi
    sleep "${HEALTH_POLL_SECS:-3}"
  done
  echo "health KO après ${timeout} s, dernière réponse : ${body:-aucune}" >&2
  return 1
}

# wait_for_old_exit <url> <old_started_at> <timeout_secs>
# Succeeds once <url> no longer reports <old_started_at>: the old process has stopped (no answer while
# it drains) or a new one answers. Fails when the old process still answers after <timeout_secs>,
# i.e. the restart did not happen within the shutdown grace period. "" as <old_started_at> succeeds at once.
wait_for_old_exit() {
  local url="$1" old="$2" timeout="$3" body=""
  local deadline=$((SECONDS + timeout))
  [ -n "$old" ] || return 0
  while [ "$SECONDS" -lt "$deadline" ]; do
    body="$(curl -fsS -m 10 "$url" 2>/dev/null || true)"
    if [ "$(health_field "$body" started_at)" != "$old" ]; then
      echo "ancien processus (démarré à $old) arrêté" >&2
      return 0
    fi
    sleep "${HEALTH_POLL_SECS:-3}"
  done
  echo "l'ancien processus (démarré à $old) répond encore après ${timeout} s : redémarrage non effectué" >&2
  return 1
}

# space_ok <probe> <df_avail_mb> <min_free_mb> [<used_mb> <quota_mb>]
# <probe> is "ok" when a 64 MB test write succeeded on the server: that is the authoritative check,
# because du cannot see unreadable directories (protected logs) nor the databases counted in the quota.
# The filesystem must keep <min_free_mb> free; when <quota_mb> is set, so must the du estimate (quota - used).
space_ok() {
  local probe="$1" avail="$2" min="$3" used="${4:-}" quota="${5:-}" n
  if [ "$probe" != ok ]; then
    echo "espace disque insuffisant : l'écriture de test de 64 Mo a échoué sur le serveur (quota plein ?). Fais de la place ou augmente le quota dans l'admin alwaysdata" >&2
    return 1
  fi
  for n in "$avail" "$min"; do
    case "$n" in '' | *[!0-9]*) echo "espace disque : mesure illisible (disponible « $avail », minimum « $min »)" >&2; return 1 ;; esac
  done
  echo "espace disque : écriture de test OK, ${avail} Mo disponibles sur le disque" >&2
  if [ "$avail" -lt "$min" ]; then
    echo "espace disque insuffisant : ${avail} Mo disponibles sur le disque, il en faut au moins ${min}" >&2
    return 1
  fi
  [ -n "$quota" ] || return 0
  for n in "$used" "$quota"; do
    case "$n" in '' | *[!0-9]*) echo "espace disque : mesure illisible (utilisé « $used », quota « $quota »)" >&2; return 1 ;; esac
  done
  echo "espace disque : ${used} Mo utilisés (estimation du) sur ${quota} Mo de quota, $((quota - used)) Mo libres" >&2
  if [ $((quota - used)) -lt "$min" ]; then
    echo "espace disque insuffisant : $((quota - used)) Mo libres sur le quota, il en faut au moins ${min} (augmente le quota dans l'admin alwaysdata ou fais de la place)" >&2
    return 1
  fi
}

# space_probe_snippet: prints shell code defining bije_space_probe <dir> <quota_mb> for the server. It
# writes a 64 MB test file in <dir> (probe=ok|fail, the authoritative check), then prints avail=<free MB
# of the filesystem holding $HOME> and, when <quota_mb> is not empty, used=<du estimate of $HOME in MB>,
# each as a marked line (__BIJE__probe=ok...) read back with marked_value.
# Shared by check_remote_space and deploy/probe.sh: the measurement is defined once.
space_probe_snippet() {
  cat <<'EOS'
bije_space_probe() {
  mkdir -p "$1" && if dd if=/dev/zero of="$1/.space-probe" bs=1M count=64 2>/dev/null; then echo __BIJE__probe=ok; else echo __BIJE__probe=fail; fi
  rm -f "$1/.space-probe"
  echo __BIJE__avail=$(df -Pm "$HOME" | awk 'NR==2 {print $4}')
  if [ -n "$2" ]; then echo __BIJE__used=$(du -sm "$HOME" 2>/dev/null | cut -f1); fi
}
EOS
}

# check_remote_space <ssh command...>: in one SSH call, runs bije_space_probe on REMOTE_ROOT (64 MB test
# write, df free space and, when QUOTA_MB is set, the du estimate of the home). Applies space_ok with
# MIN_FREE_MB (default 1024). Dies when space is short.
check_remote_space() {
  local out probe avail used=""
  out="$("$@" "$(space_probe_snippet); bije_space_probe '$REMOTE_ROOT' '${QUOTA_MB:-}'")" \
    || die "impossible de mesurer l'espace disque distant"
  probe="$(marked_value probe <<<"$out" || true)"
  avail="$(marked_value avail <<<"$out" || true)"
  if [ -n "${QUOTA_MB:-}" ]; then used="$(marked_value used <<<"$out" || true)"; fi
  space_ok "$probe" "$avail" "${MIN_FREE_MB:-1024}" "$used" "${QUOTA_MB:-}" || die "déploiement refusé : espace disque insuffisant"
}

# render_env <db_password> <ai_token>: prints the production .env (uses REMOTE_ROOT DB_HOST DB_NAME DB_USER
# OLLAMA_TS_IP and SHUTDOWN_GRACE_SECS, default 30; KLIPY_API_KEY (empty: no GIF search; never written to the repo);
# OPERATOR_NAME and OPERATOR_CONTACT (the operator on the legal pages; empty: none; single-quoted, so no `'` in them,
# never written to the repo)). The password is percent-encoded and the URL single-quoted
# (no `$` expansion by dotenvy). <ai_token> is the Ollama gate's secret (64 lowercase hex characters, printed by
# deploy/home/install-ollama-gate.sh). Fails, printing nothing, when the encoding fails or the secret is malformed.
render_env() {
  local pw
  [[ "${2:-}" =~ ^[0-9a-f]{64}$ ]] ||
    { echo "render_env : secret de la porte Ollama absent ou mal formé (64 caractères hexadécimaux)" >&2; return 1; }
  pw="$(printf '%s' "$1" | python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.stdin.read(), safe=""))')" ||
    { echo "render_env : encodage du mot de passe impossible" >&2; return 1; }
  [ -n "$pw" ] || { echo "render_env : mot de passe vide" >&2; return 1; }
  case "${OPERATOR_NAME:-}${OPERATOR_CONTACT:-}" in
    *"'"*) echo "render_env : apostrophe droite (') dans OPERATOR_NAME ou OPERATOR_CONTACT : utiliser ’" >&2; return 1 ;;
  esac
  cat <<EOF
# Bije, production (alwaysdata). Écrit par deploy/bootstrap.sh. chmod 600. Jamais commité.
DATABASE_URL='postgres://${DB_USER}:${pw}@${DB_HOST}:5432/${DB_NAME}'
BIND_ADDR=127.0.0.1:8300
PUBLIC_URL=https://bije.pariente.org
MEDIA_DIR=${REMOTE_ROOT}/shared/media
RUST_LOG=info
SHUTDOWN_GRACE_SECS=${SHUTDOWN_GRACE_SECS:-30}
AI_PROVIDER=ollama
AI_URL=http://${OLLAMA_TS_IP}:11435
AI_TOKEN=$2
AI_PROXY=http://127.0.0.1:8301
AI_MODEL=gemma4:31b
AI_CONCURRENCY=1
AI_TIMEOUT_SECS=120
AI_NUM_CTX=16384
WHISPER_URL=http://${OLLAMA_TS_IP}:11435/whisper/inference
WHISPER_TIMEOUT_SECS=300
VOICE_AUDIO_RETENTION_DAYS=
DISK_ALERT_GB=12
APNS_KEY_PATH=${REMOTE_ROOT}/shared/secrets/AuthKey_S52CQLGGRK.p8
APNS_KEY_ID=S52CQLGGRK
APNS_TEAM_ID=L4P667F5UD
APNS_BUNDLE_ID=com.riento.bije
APNS_SANDBOX=false
FCM_SERVICE_ACCOUNT_PATH=${REMOTE_ROOT}/shared/secrets/fcm-service-account.json
AUTH_RATE_BURST=10
AUTH_RATE_REFILL_SECS=6
EVENT_RETENTION_DAYS=90
KLIPY_API_KEY=${KLIPY_API_KEY:-}
OPERATOR_NAME='${OPERATOR_NAME:-}'
OPERATOR_CONTACT='${OPERATOR_CONTACT:-}'
EOF
}

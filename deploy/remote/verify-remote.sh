#!/usr/bin/env bash
# On-server checks for the live Bije setup (run over SSH, after the first deploy):
#   ssh user@host '~/bije/current/verify-remote.sh'     (BIJE_ROOT overrides ~/bije)
#   verify-remote.sh rate-limit-key   read by deploy/verify.sh around its rate-limit burst: prints the
#     marked lines __BIJE__count=<"rate_limited key=" lines in the Service logs> and __BIJE__key=<key of
#     the latest one, empty when none>. Logs: BIJE_SERVICE_LOGS, default ~/admin/logs/services/YYYY/ (year subdirs).
set -uo pipefail
ROOT="${BIJE_ROOT:-$HOME/bije}"

if [ "${1:-}" = rate-limit-key ]; then
  logs="${BIJE_SERVICE_LOGS:-$HOME/admin/logs/services}"
  count=0
  key=""
  if [ -d "$logs" ]; then
    # Count all rate_limited lines, stripping the [date] [pid] STDOUT: prefix if present.
    count="$(find "$logs" -type f -name '*.log' 2>/dev/null -exec grep -h 'rate_limited key=' {} \; | sed 's/^\[.*\] \[[0-9]*\] STDOUT: //' | wc -l | tr -d ' ')"
    # Newest file first: the latest line is the last match of the newest file that has one.
    # Find the newest file with a rate_limited line and extract the key from it.
    while IFS= read -r f; do
      line="$(grep -h 'rate_limited key=' "$f" 2>/dev/null | tail -1 | sed 's/^\[.*\] \[[0-9]*\] STDOUT: //')"
      if [ -n "$line" ]; then
        key="${line##*rate_limited key=}"
        key="${key%%[ \"\\]*}"
        break
      fi
    done < <(find "$logs" -type f -name '*.log' 2>/dev/null -exec ls -t {} +)
  fi
  echo "__BIJE__count=$count"
  echo "__BIJE__key=$key"
  exit 0
fi

ENV="$ROOT/shared/.env"
FAILS=0
pass() { echo "OK   $1"; }
fail() { echo "KO   $1"; FAILS=$((FAILS + 1)); }
get() { sed -n "s/^$1=//p" "$ENV" | tail -1 | sed "s/^'\(.*\)'\$/\1/"; }

[ -f "$ENV" ] || { echo "KO   $ENV absent"; exit 1; }
[ "$(stat -c %a "$ENV")" = 600 ] && pass ".env en 600" || fail ".env : droits $(stat -c %a "$ENV")"
key="$(get APNS_KEY_PATH)"
[ -f "$key" ] && [ "$(stat -c %a "$key")" = 600 ] && pass "clé APNs présente, 600" || fail "clé APNs : $key"
fcm="$(get FCM_SERVICE_ACCOUNT_PATH)"
[ -n "$fcm" ] && [ -f "$fcm" ] && [ "$(stat -c %a "$fcm")" = 600 ] && pass "clé FCM présente, 600" || fail "clé FCM : ${fcm:-FCM_SERVICE_ACCOUNT_PATH absent} (push Android)"
# Web Push key: created by the server at its first start (relative paths: from shared/, its working
# directory). Absent before that: said, not a failure.
vapid="$(get WEB_PUSH_KEY_PATH)"; vapid="${vapid:-secrets/web-push-vapid.pem}"
case "$vapid" in /*) ;; *) vapid="$ROOT/shared/$vapid" ;; esac
if [ -f "$vapid" ]; then
  [ "$(stat -c %a "$vapid")" = 600 ] && pass "clé Web Push présente, 600" || fail "clé Web Push : droits $(stat -c %a "$vapid") ($vapid)"
else
  echo "--   clé Web Push absente ($vapid) : le serveur la crée à son démarrage"
fi
# The key that seals the AI provider's (« Mon serveur »): created when the first one is saved.
aikey="$(get AI_SETTINGS_KEY_PATH)"; aikey="${aikey:-secrets/ai-settings.key}"
case "$aikey" in /*) ;; *) aikey="$ROOT/shared/$aikey" ;; esac
if [ -f "$aikey" ]; then
  [ "$(stat -c %a "$aikey")" = 600 ] && pass "clé des réglages de l'IA présente, 600" || fail "clé des réglages de l'IA : droits $(stat -c %a "$aikey") ($aikey)"
else
  echo "--   clé des réglages de l'IA absente ($aikey) : le serveur la crée quand une clé est enregistrée dans « Mon serveur »"
fi
aicheck="$(cd "$ROOT/shared" && "$ROOT/current/server" ai-check 2>&1)" && pass "programme d'IA (Node.js) : $aicheck" || fail "programme d'IA : $aicheck"
[ "$(get APNS_SANDBOX)" = false ] && pass "APNS_SANDBOX=false" || fail "APNS_SANDBOX=$(get APNS_SANDBOX) (TestFlight exige false)"
[ "$(get PUBLIC_URL)" = https://bije.pariente.org ] && pass "PUBLIC_URL" || fail "PUBLIC_URL=$(get PUBLIC_URL)"
grep -qE '^(HTTP_PROXY|HTTPS_PROXY|ALL_PROXY)=' "$ENV" && fail "proxy global dans .env" || pass "pas de proxy global"

bind="$(get BIND_ADDR)"
live="$(curl -fsS -m 3 "http://$bind/health/live" 2>/dev/null)" && pass "live : $live" || fail "http://$bind/health/live ne répond pas"
n="$(pgrep -u "$(id -u)" -f "^$ROOT/current/server\$" | wc -l)"
[ "$n" = 1 ] && pass "un seul processus serveur" || fail "$n processus $ROOT/current/server"

out="$(curl -sS --http2 -o /dev/null -w '%{http_version} %{http_code}' -m 10 -X POST https://api.push.apple.com/3/device/0 2>&1)"
case "$out" in 2\ *) pass "APNs joignable en HTTP/2 ($out)" ;; *) fail "APNs : $out" ;; esac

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

pub="$(curl -fsS -m 15 "$(get PUBLIC_URL)/health" 2>&1)"
[ "$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("ai"))' "$pub" 2>/dev/null)" = ok ] && pass "/health public : $pub" || fail "/health public : $pub"
df -h "$ROOT" | tail -1
du -sh "$ROOT/shared/media" 2>/dev/null

[ "$FAILS" -eq 0 ] && echo "REMOTE OK" || { echo "REMOTE : $FAILS échec(s)"; exit 1; }

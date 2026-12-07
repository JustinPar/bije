#!/usr/bin/env bash
# Live checks against the public server, from the Mac. Creates a throwaway user "Sonde <timestamp>"
# and deletes it at the end. Sends a voice message and waits for its transcript (skipped when /health
# says transcription off). Takes about 7 minutes (WebSocket soak).
# Env: BIJE_URL (default https://bije.pariente.org), WS_MINUTES (6), WS_INTERVAL (30),
#      EXPECT_AI (ok), SKIP_RATE_LIMIT=1 (without a proxy), INVITE_CMD / CLEANUP_CMD / RATE_KEY_CMD
#      (local runs), OPERATOR_IP (public address of the Mac, default asked to api.ipify.org).
# The rate-limit step (last) locks the operator's address on /auth for about 1 minute.
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$DEPLOY_DIR/lib.sh"
BIJE_URL="${BIJE_URL:-https://bije.pariente.org}"
if [ -z "${INVITE_CMD:-}" ] || [ -z "${CLEANUP_CMD:-}" ] ||
  { [ "${SKIP_RATE_LIMIT:-0}" != 1 ] && [ -z "${RATE_KEY_CMD:-}" ]; }; then
  load_env "$DEPLOY_DIR/deploy.env" DEPLOY_HOST DEPLOY_USER REMOTE_ROOT
fi
INVITE_CMD="${INVITE_CMD:-$DEPLOY_DIR/invite.sh 1 1}"
CLEANUP_CMD="${CLEANUP_CMD:-ssh -o BatchMode=yes $DEPLOY_USER@$DEPLOY_HOST BIJE_ROOT=$REMOTE_ROOT $REMOTE_ROOT/current/delete-probe-user.sh}"
TMP="$(mktemp -d)"
USER_ID=""
CLEANUP_FAILED=0
MEDIA_UPLOADED=0
# Deletes the probe user and its media (delete-probe-user.sh prints the marked lines __BIJE__media=<n>
# and __BIJE__user=<name>, read by marker: the SSH stdout may start with the account banner). A failed
# cleanup, or one that deleted nothing, fails the run even after VERIFY OK.
cleanup() {
  local rc=$? out="" media="" user=""
  if [ -n "$USER_ID" ]; then
    # shellcheck disable=SC2086
    out="$($CLEANUP_CMD "$USER_ID" 2>&1)" || true
    media="$(marked_value media <<<"$out" || true)"
    user="$(marked_value user <<<"$out" || true)"
    if [ -z "$user" ]; then
      CLEANUP_FAILED=1
    elif [ "$MEDIA_UPLOADED" = 1 ] && ! [[ "$media" =~ ^[1-9][0-9]*$ ]]; then
      CLEANUP_FAILED=1
    fi
    if [ "$CLEANUP_FAILED" = 0 ]; then
      echo "--   sonde supprimée (« $user », ${media:-0} média)"
    else
      echo "ATTENTION : sonde $USER_ID et ses médias PAS supprimés (sortie : ${out:-vide}). À supprimer à la main." >&2
    fi
  fi
  rm -rf "$TMP"
  if [ "$CLEANUP_FAILED" = 1 ] && [ "$rc" -eq 0 ]; then exit 1; fi
}
trap cleanup EXIT
FAILS=0
pass() { echo "OK   $1"; }
fail() { echo "KO   $1" >&2; FAILS=$((FAILS + 1)); }

# 1. Health, cache headers
health="$(curl -fsS -m 15 -D "$TMP/health.headers" "$BIJE_URL/health")" || { echo "KO   $BIJE_URL/health injoignable" >&2; exit 1; }
if [ "$(jq -r .db <<<"$health")" = ok ]; then pass "base de données"; else fail "base : $health"; fi
if [ "$(jq -r .ai <<<"$health")" = "${EXPECT_AI:-ok}" ]; then pass "IA : $(jq -r .ai <<<"$health")"; else fail "IA : $health (Tailscale, Ollama ?)"; fi
if grep -qi '^cache-control: no-store' "$TMP/health.headers"; then pass "Cache-Control: no-store"; else fail "Cache-Control absent sur /health"; fi
echo "--   version $(jq -r .version <<<"$health"), démarré $(jq -r .started_at <<<"$health")"
# The web app (served next to the API since 2026-10, #68): a browser navigation gets the page.
if curl -fsS -m 15 -H 'Accept: text/html' "$BIJE_URL/" 2>/dev/null | grep -q '<title>Bije</title>'; then pass "site web"; else fail "site web absent de $BIJE_URL/ (web/ manquant dans la release ?)"; fi
# AI agents (MCP, 2026-10-14): the discovery document names this server, /mcp asks for a token and says
# where to get one. Skipped when MCP_ENABLED=false (404).
as_status="$(curl -sS -m 15 -o "$TMP/as.json" -w '%{http_code}' "$BIJE_URL/.well-known/oauth-authorization-server")" || as_status=000
if [ "$as_status" = 404 ]; then
  echo "--   agents IA désactivés (MCP_ENABLED=false)"
elif [ "$as_status" = 200 ] && [ "$(jq -r .issuer "$TMP/as.json")" = "$BIJE_URL" ]; then
  pass "agents IA : métadonnées OAuth (issuer $BIJE_URL)"
  mcp_status="$(curl -sS -m 15 -o /dev/null -D "$TMP/mcp.headers" -w '%{http_code}' -X POST "$BIJE_URL/mcp" \
    -H 'content-type: application/json' -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}')" || mcp_status=000
  if [ "$mcp_status" = 401 ] && grep -qi '^www-authenticate: Bearer .*resource_metadata=' "$TMP/mcp.headers"; then
    pass "agents IA : /mcp demande un jeton"
  else
    fail "agents IA : /mcp sans jeton a répondu $mcp_status (attendu 401 avec WWW-Authenticate)"
  fi
else
  fail "agents IA : métadonnées OAuth ($as_status, issuer « $(jq -r .issuer "$TMP/as.json" 2>/dev/null) », PUBLIC_URL ?)"
fi

# 2. Throwaway user
link="$(bash -c "$INVITE_CMD")"
code="${link##*/invite/}"
[ -n "$code" ] || { echo "KO   invitation (« $link »)" >&2; exit 1; }
NAME="Sonde $(date +%s)"
PASSWORD="$(openssl rand -hex 16)"
reg="$(curl -sS -m 15 -X POST "$BIJE_URL/auth/register" -H 'content-type: application/json' \
  -d "$(jq -n --arg c "$code" --arg n "$NAME" --arg p "$PASSWORD" '{invite_code: $c, display_name: $n, password: $p, device_name: "verify.sh"}')")"
TOKEN="$(jq -r '.token // empty' <<<"$reg")"
USER_ID="$(jq -r '.user.id // empty' <<<"$reg")"
[ -n "$TOKEN" ] || { echo "KO   inscription : $reg" >&2; exit 1; }
pass "inscription de « $NAME »"

# 3. A real PNG of about 19.75 MiB (padded with an ancillary chunk, under the 20 MiB limit, over 19.5)
# goes through the proxy, the decoder and the media store. The server re-encodes it, so only a small
# JPEG and its thumbnail are stored; cleanup deletes them with the probe user.
echo "--   envoi d'un PNG de 19,75 Mio (le serveur ne garde qu'un JPEG réduit, supprimé en fin de vérification)"
python3 "$DEPLOY_DIR/checks/make_png.py" "$TMP/big.png" $((20 * 1024 * 1024 - 256 * 1024))
status="$(curl -sS -m 600 -o "$TMP/upload.json" -w '%{http_code}' -H "authorization: Bearer $TOKEN" \
  -F "file=@$TMP/big.png;type=image/png" "$BIJE_URL/media" || true)"
media_id="$(jq -r '.id // empty' "$TMP/upload.json" 2>/dev/null || true)"
if [[ "$status" =~ ^2 ]] && [ -n "$media_id" ]; then
  MEDIA_UPLOADED=1
  pass "PNG de 19,75 Mio accepté ($status, média $media_id)"
else
  fail "envoi de 19,75 Mio : $status $(head -c 200 "$TMP/upload.json" 2>/dev/null) (une page HTML 413 = limite du proxy)"
fi

# 3b. A voice message goes through the proxy, the gate and Whisper on tourllm (#14), at most 60 s.
# Skipped when the server has no WHISPER_URL. The group and the recording go with the probe user.
transcription="$(jq -r '.transcription // "absent"' <<<"$health")"
if [ "$transcription" = off ] || [ "$transcription" = absent ]; then
  echo "--   vocal non testé (transcription : $transcription)"
else
  VOICE_FILE="$DEPLOY_DIR/../server/tests/fixtures/voice-2s.m4a"
  group="$(curl -sS -m 15 -H "authorization: Bearer $TOKEN" -H 'content-type: application/json' \
    -d '{"kind":"group","title":"Sonde vocal","member_ids":[]}' "$BIJE_URL/conversations" | jq -r '.conversation.id // empty' || true)"
  voice_id="$(curl -sS -m 60 -H "authorization: Bearer $TOKEN" -F purpose=voice -F "file=@$VOICE_FILE;type=audio/mp4" \
    "$BIJE_URL/media" | jq -r '.id // empty' || true)"
  [ -n "$voice_id" ] && MEDIA_UPLOADED=1
  sent=""
  if [ -n "$group" ] && [ -n "$voice_id" ]; then
    sent="$(curl -sS -m 15 -H "authorization: Bearer $TOKEN" -H 'content-type: application/json' \
      -d "$(jq -n --arg m "$voice_id" '{client_id: "verify-voice", kind: "voice", media_id: $m}')" \
      "$BIJE_URL/conversations/$group/messages" || true)"
  fi
  msg_seq=""
  [ -z "$sent" ] || msg_seq="$(jq -r '.seq // empty' <<<"$sent" 2>/dev/null || true)"
  if [ -z "$msg_seq" ]; then
    fail "vocal : envoi impossible (groupe ${group:-?}, média ${voice_id:-?}, réponse $(head -c 200 <<<"$sent"))"
  else
    voice_status=pending
    for _ in $(seq 1 20); do
      sleep 3
      voice_status="$(curl -sS -m 15 -H "authorization: Bearer $TOKEN" \
        "$BIJE_URL/conversations/$group/messages?before=$((msg_seq + 1))&limit=1" | jq -r '.messages[0].voice.status // "absent"' || true)"
      [ "$voice_status" = pending ] || break
    done
    if [ "$voice_status" = "done" ]; then pass "vocal transcrit par la tour"; else fail "vocal : transcription « $voice_status » après 60 s (bije-whisper, porte, WHISPER_URL ?)"; fi
  fi
fi

# 4. WebSocket held open with 30 s pings
ws_url="$(sed -e 's#^https://#wss://#' -e 's#^http://#ws://#' <<<"$BIJE_URL")/ws"
if python3 "$DEPLOY_DIR/checks/ws_soak.py" --url "$ws_url" --token "$TOKEN" --minutes "${WS_MINUTES:-6}" --interval "${WS_INTERVAL:-30}"; then
  pass "WebSocket tenu ${WS_MINUTES:-6} min"
else
  fail "WebSocket coupé (voir ci-dessus)"
fi

# 5. Rate limit keyed on THIS client, despite forged headers: a 429 must appear, and the key the server
# logged for it (verify-remote.sh rate-limit-key reads the Service log) must be the Mac's public address,
# not 127.0.0.1 (one bucket shared by everyone behind the proxy). Last step on purpose: it locks the
# operator's address on /auth/login and /auth/register for about 1 minute (burst 10, one try back every 6 s).
if [ "${SKIP_RATE_LIMIT:-0}" = 1 ]; then
  echo "--   limitation non testée (SKIP_RATE_LIMIT=1)"
else
  echo "--   limitation : 15 connexions ratées, ton adresse sera bloquée sur /auth pendant environ 1 minute"
  RATE_KEY_CMD="${RATE_KEY_CMD:-ssh -o BatchMode=yes $DEPLOY_USER@$DEPLOY_HOST BIJE_ROOT=$REMOTE_ROOT $REMOTE_ROOT/current/verify-remote.sh rate-limit-key}"
  # The address the proxy sees: bije.pariente.org has only an A record, so the Mac's public IPv4.
  my_ip="${OPERATOR_IP:-$(curl -4 -fsS -m 10 https://api.ipify.org 2>/dev/null || true)}"
  # shellcheck disable=SC2086
  before="$($RATE_KEY_CMD 2>&1)" || true
  codes=""
  for i in $(seq 1 15); do
    c="$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -X POST "$BIJE_URL/auth/login" -H 'content-type: application/json' \
      -H "X-Forwarded-For: 203.0.113.$i" -H "X-Real-IP: 198.51.100.$i" \
      -d "$(jq -n --arg n "$NAME" '{display_name: $n, password: "wrong"}')")"
    codes="$codes $c"
  done
  sleep "${RATE_LOG_WAIT_SECS:-2}"
  # shellcheck disable=SC2086
  after="$($RATE_KEY_CMD 2>&1)" || true
  if verdict="$(rate_limit_verdict "$codes" "$before" "$after" "$my_ip" 2>&1)"; then pass "$verdict"; else fail "$verdict"; fi
fi

if [ "$FAILS" -eq 0 ]; then echo "VERIFY OK"; else echo "VERIFY : $FAILS échec(s)" >&2; exit 1; fi

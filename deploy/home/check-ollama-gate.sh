#!/usr/bin/env bash
# Checks the Bije gate in front of Ollama from the outside. Never starts a generation; transcribes one second of silence.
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
WAV="$(mktemp)"
trap 'rm -f "$HDR" "$WAV"' EXIT
chmod 600 "$HDR"
printf 'Authorization: Bearer %s\n' "$TOKEN" >"$HDR"
# One second of silence, 16 kHz mono: whisper-server (--convert) reads WAV too.
python3 - "$WAV" <<'PY'
import sys, wave
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(16000)
    w.writeframes(b"\0\0" * 16000)
PY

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

# Whisper (voice messages, #14), behind the same secret.
expect 401 "sans secret, Whisper refusé" POST /whisper/inference -F "file=@$WAV" -F response_format=json
expect 403 "avec le secret, GET /whisper/inference refusé" GET /whisper/inference -H @"$HDR"
expect 403 "avec le secret, POST /inference sans préfixe refusé" POST /inference -H @"$HDR" -F "file=@$WAV"
expect 200 "avec le secret, santé de Whisper" GET /whisper/health -H @"$HDR"
text="$(curl -sS -m 120 -H @"$HDR" -F "file=@$WAV" -F response_format=json "$URL/whisper/inference" 2>&1)"
if grep -q '"text"' <<<"$text"; then pass "avec le secret, Whisper transcrit"; else fail "avec le secret, Whisper : $text"; fi

if [ "$FAILS" -eq 0 ]; then echo "PORTE OK"; else echo "PORTE : $FAILS échec(s)"; exit 1; fi

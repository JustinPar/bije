#!/usr/bin/env bash
# End-to-end smoke test against a running server (default http://localhost:8080).
# Needs: curl, jq, and the server started with `cargo run` from server/.
set -euo pipefail
BASE="${BASE:-http://localhost:8080}"
cd "$(dirname "$0")/.."

fail() { echo "FAIL: $*" >&2; exit 1; }

curl -fsS "$BASE/health" | jq -e '.db == "ok"' >/dev/null || fail "health"

# Tracing logs may share stdout with the subcommand output: keep only the invite link.
invite() {
  local code
  code=$(cargo run -q -- invite 1 1 2>/dev/null | grep '/invite/' | tail -1 | sed 's#.*/invite/##') || true
  [ -n "$code" ] || fail "invite (is cargo in PATH?)"
  echo "$code"
}
suffix=$RANDOM
register() {
  curl -fsS -X POST "$BASE/auth/register" -H 'content-type: application/json' \
    -d "{\"invite_code\":\"$(invite)\",\"display_name\":\"$1$suffix\",\"password\":\"correct horse\"}"
}
A=$(register alice); B=$(register bob)
TA=$(jq -r .token <<<"$A"); TB=$(jq -r .token <<<"$B"); BID=$(jq -r .user.id <<<"$B")

C0=$(curl -fsS "$BASE/sync?since=0" -H "authorization: Bearer $TB" | jq .cursor)
CONV=$(curl -fsS -X POST "$BASE/conversations" -H "authorization: Bearer $TA" -H 'content-type: application/json' \
  -d "{\"kind\":\"group\",\"title\":\"Smoke\",\"member_ids\":[\"$BID\"]}" | jq -r .conversation.id)
curl -fsS -X POST "$BASE/conversations/$CONV/messages" -H "authorization: Bearer $TA" -H 'content-type: application/json' \
  -d '{"client_id":"smoke-1","kind":"text","body":"hello from smoke"}' | jq -e '.seq == 1' >/dev/null || fail "send"
curl -fsS "$BASE/sync?since=$C0" -H "authorization: Bearer $TB" \
  | jq -e '[.events[] | select(.type == "message.new")] | length == 1' >/dev/null || fail "sync"
status=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/conversations/$CONV/ai/summary" -H "authorization: Bearer $TB")
echo "summary status: $status (200 with Ollama, 503 with AI_PROVIDER=none)"
echo "SMOKE OK"

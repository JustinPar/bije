#!/usr/bin/env bash
# Loads the Bije model into Ollama at boot, so the first @ia after a reboot does not pay the ~95 s
# cold load. Same num_ctx and keep_alive as the server, otherwise Ollama reloads on the first request.
set -euo pipefail
URL="${OLLAMA_URL:-http://127.0.0.1:11434}"
MODEL="${BIJE_MODEL:-gemma4:31b}"
NUM_CTX="${BIJE_NUM_CTX:-16384}"
for _ in $(seq 1 150); do
  if curl -fsS -m 2 "$URL/api/tags" >/dev/null 2>&1; then break; fi
  sleep 2
done
start=$(date +%s)
# An empty prompt only loads the model.
curl -fsS -m 600 "$URL/api/generate" \
  -d "{\"model\":\"$MODEL\",\"keep_alive\":\"30m\",\"options\":{\"num_ctx\":$NUM_CTX}}" >/dev/null
echo "$MODEL chargé en $(( $(date +%s) - start )) s (num_ctx $NUM_CTX)"
curl -fsS -m 5 "$URL/api/ps"
echo

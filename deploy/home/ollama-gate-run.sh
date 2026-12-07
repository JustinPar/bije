#!/usr/bin/env bash
# Starts the Bije gate in front of Ollama (Caddy, ollama-gate.Caddyfile) after checking its settings.
# Run by bije-ollama-gate.service as /usr/local/bin/bije-ollama-gate, with /etc/bije/ollama-gate.env.
# An empty BIJE_AI_TOKEN would make Caddy accept "Authorization: Bearer ": refuse to start instead.
set -euo pipefail
CONFIG="${BIJE_GATE_CONFIG:-/etc/bije/ollama-gate.Caddyfile}"
[[ "${BIJE_AI_TOKEN:-}" =~ ^[0-9a-f]{64}$ ]] ||
  { echo "BIJE_AI_TOKEN absent ou mal formé (64 caractères hexadécimaux minuscules attendus)" >&2; exit 1; }
[ -n "${BIJE_GATE_ADDR:-}" ] || { echo "BIJE_GATE_ADDR absent (adresse Tailscale de tourllm)" >&2; exit 1; }
exec "${CADDY:-caddy}" run --config "$CONFIG" --adapter caddyfile

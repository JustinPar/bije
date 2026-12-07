#!/bin/sh
# Starts the Bije server in its image (Dockerfile). With TS_AUTHKEY, first joins a Tailscale tailnet in userspace
# (no root network rights or /dev/net/tun needed, like on alwaysdata), so the server can reach an Ollama or a
# whisper-server on a machine of the tailnet through the HTTP proxy 127.0.0.1:8301 (AI_PROXY).
# Without TS_AUTHKEY: the server alone. Guide: deploy/railway.md, section « Une IA sur une machine de son tailnet ».
set -eu

if [ -n "${TS_AUTHKEY:-}" ]; then
  state_dir="${TS_STATE_DIR:-/data/tailscale}"
  socket=/tmp/tailscaled.sock
  mkdir -p "$state_dir"
  tailscaled --tun=userspace-networking --state="$state_dir/tailscaled.state" --socket="$socket" --port=0 \
    --outbound-http-proxy-listen=127.0.0.1:8301 &
  # The node keeps its identity in the volume: the key only counts the first time (or after the node is removed).
  i=0
  until tailscale --socket="$socket" up --auth-key="$TS_AUTHKEY" --hostname="${TS_HOSTNAME:-bije-railway}" \
      ${TS_TAGS:+--advertise-tags="$TS_TAGS"}; do
    i=$((i + 1))
    [ "$i" -lt 10 ] || { echo "docker-entrypoint: tailscale up failed" >&2; exit 1; }
    sleep 2
  done
  export AI_PROXY="${AI_PROXY:-http://127.0.0.1:8301}"
fi

exec /app/server "$@"

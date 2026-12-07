#!/usr/bin/env bash
# Chooses, over SSH, the group where the AI posts the disk alert (#187), or shows the current one.
# Usage: deploy/alert-group.sh [<group name or id> | off]      e.g. deploy/alert-group.sh "Tech"
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$DEPLOY_DIR/lib.sh"
load_env "$DEPLOY_DIR/deploy.env" DEPLOY_HOST DEPLOY_USER REMOTE_ROOT
arg=""
[[ $# -gt 0 ]] && arg="$(printf '%q' "$*")"
# The SSH output may start with the account banner, and the server logs JSON lines: only its answer
# (« Alerte disque : … ») or its error (« Error: … ») is kept.
status=0
out="$(ssh -o BatchMode=yes "$DEPLOY_USER@$DEPLOY_HOST" \
  "cd '$REMOTE_ROOT/shared' && '$REMOTE_ROOT/current/server' alert-group $arg 2>&1")" || status=$?
answer="$(grep -E '^(Alerte disque|Error: )' <<<"$out" | tail -1 || true)"
[[ -n "$answer" ]] || die "pas de réponse du serveur (code $status)"
echo "$answer"
exit "$status"

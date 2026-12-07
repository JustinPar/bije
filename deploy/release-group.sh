#!/usr/bin/env bash
# Chooses, over SSH, the group where the AI posts each new version's notes, or shows the current one.
# Usage: deploy/release-group.sh [<group name or id> | off]      e.g. deploy/release-group.sh "Improve Bije"
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$DEPLOY_DIR/lib.sh"
load_env "$DEPLOY_DIR/deploy.env" DEPLOY_HOST DEPLOY_USER REMOTE_ROOT
arg=""
[[ $# -gt 0 ]] && arg="$(printf '%q' "$*")"
# The SSH output may start with the account banner, and the server logs JSON lines: only its answer
# (« Annonce des versions : … ») or its error (« Error: … ») is kept.
status=0
out="$(ssh -o BatchMode=yes "$DEPLOY_USER@$DEPLOY_HOST" \
  "cd '$REMOTE_ROOT/shared' && '$REMOTE_ROOT/current/server' release-group $arg 2>&1")" || status=$?
answer="$(grep -E '^(Annonce des versions|Error: )' <<<"$out" | tail -1 || true)"
[[ -n "$answer" ]] || die "pas de réponse du serveur (code $status)"
echo "$answer"
exit "$status"

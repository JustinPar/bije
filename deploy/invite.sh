#!/usr/bin/env bash
# Creates an invite on the production server over SSH and prints the link.
# Usage: deploy/invite.sh <uses> <days>      e.g. deploy/invite.sh 1 7
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$DEPLOY_DIR/lib.sh"
load_env "$DEPLOY_DIR/deploy.env" DEPLOY_HOST DEPLOY_USER REMOTE_ROOT
uses="${1:-1}"
days="${2:-7}"
[[ "$uses" =~ ^[0-9]+$ && "$days" =~ ^[0-9]+$ ]] || die "usage : deploy/invite.sh <utilisations> <jours>"
# The link comes back by marker (lib.sh): the SSH stdout may start with the account banner.
link="$(remote_value invite "cd '$REMOTE_ROOT/shared' && '$REMOTE_ROOT/current/server' invite $uses $days | grep '/invite/' | tail -1" \
  ssh -o BatchMode=yes "$DEPLOY_USER@$DEPLOY_HOST")" || die "invitation non créée"
[[ "$link" == */invite/* ]] || die "invitation non créée (réponse « $link »)"
echo "$link"

#!/usr/bin/env bash
# Runs deploy/remote/probe.sh on the server over SSH, with the disk measurement from lib.sh prepended
# so the probe reports free space exactly as deploy.sh checks it.
# Usage: deploy/probe.sh
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$DEPLOY_DIR/lib.sh"
load_env "$DEPLOY_DIR/deploy.env" DEPLOY_HOST DEPLOY_USER
{ space_probe_snippet; cat "$DEPLOY_DIR/remote/probe.sh"; } | ssh -o BatchMode=yes "$DEPLOY_USER@$DEPLOY_HOST" 'bash -s'

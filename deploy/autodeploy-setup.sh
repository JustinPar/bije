#!/usr/bin/env bash
# Configures the automatic deploy on the server (deploy/remote/autodeploy.sh), from the Mac.
# Asks for the GitHub token (fine-grained, read-only on this repo, "Contents: Read-only"), checks it can
# list the releases, writes $REMOTE_ROOT/shared/autodeploy.env in 600 through the SSH stdin (never on a
# command line), then starts autodeploy.sh once, detached from the SSH session (a disconnect or Ctrl-C
# must not kill a deploy halfway, before its rollback), and shows the end of its log after
# SETUP_WAIT_SECS (default 5). GITHUB_TOKEN / GITHUB_REPO / GITHUB_API may come from the environment.
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=SCRIPTDIR/lib.sh
. "$DEPLOY_DIR/lib.sh"
load_env "$DEPLOY_DIR/deploy.env" DEPLOY_HOST DEPLOY_USER REMOTE_ROOT
SSH=(ssh -o BatchMode=yes "$DEPLOY_USER@$DEPLOY_HOST")
API="${GITHUB_API:-https://api.github.com}"
repo="${GITHUB_REPO:-$(git -C "$DEPLOY_DIR" remote get-url origin | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##')}"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "repo GitHub illisible : « $repo » (GITHUB_REPO=propriétaire/nom)"

if [ -n "${GITHUB_TOKEN:-}" ]; then
  token="$GITHUB_TOKEN"
else
  read -rsp "Jeton GitHub (lecture seule sur $repo) : " token
  echo >&2
fi
[ -n "$token" ] || die "jeton vide"

code="$(printf 'Authorization: Bearer %s\n' "$token" |
  curl -sS -m 30 -o /dev/null -w '%{http_code}' -H @- -H 'Accept: application/vnd.github+json' \
    "$API/repos/$repo/releases?per_page=1" 2>/dev/null || true)"
[ "$code" = 200 ] || die "GitHub refuse ce jeton pour $repo (HTTP $code) : accès au repo et droit « Contents: Read-only » ?"

printf 'GITHUB_REPO=%s\nGITHUB_TOKEN=%s\n' "$repo" "$token" |
  "${SSH[@]}" "umask 077; mkdir -p '$REMOTE_ROOT/shared' && cat > '$REMOTE_ROOT/shared/autodeploy.env.new' && chmod 600 '$REMOTE_ROOT/shared/autodeploy.env.new' && mv '$REMOTE_ROOT/shared/autodeploy.env.new' '$REMOTE_ROOT/shared/autodeploy.env'" >/dev/null ||
  die "écriture de $REMOTE_ROOT/shared/autodeploy.env impossible"
echo "autodeploy.env écrit sur le serveur (600)." >&2

wait_secs="${SETUP_WAIT_SECS:-5}"
echo "Premier passage de autodeploy.sh, lancé en arrière-plan sur le serveur ; journal dans ${wait_secs} s :" >&2
"${SSH[@]}" "BIJE_ROOT='$REMOTE_ROOT' nohup '$REMOTE_ROOT/current/autodeploy.sh' </dev/null >/dev/null 2>&1 &" >/dev/null ||
  echo "lancement de autodeploy.sh impossible (la tâche planifiée le lancera)" >&2
sleep "$wait_secs"
"${SSH[@]}" "tail -n 5 '$REMOTE_ROOT/autodeploy/autodeploy.log' 2>/dev/null | sed 's/^/__BIJE__log=/'" |
  sed -n 's/.*__BIJE__log=//p' >&2 || true
echo "Suite (un déploiement prend jusqu'à environ 3 min) : ssh $DEPLOY_USER@$DEPLOY_HOST 'tail -f $REMOTE_ROOT/autodeploy/autodeploy.log'" >&2

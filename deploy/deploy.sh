#!/usr/bin/env bash
# Deploys the Bije server to alwaysdata from the Mac.
#   deploy/deploy.sh          build, upload, switch, restart, health check, automatic rollback
#   deploy/deploy.sh stage    build, upload and switch without restarting (first deploy, before the Service exists)
#   deploy/deploy.sh check    wait until the public /health serves the release `current` points at
# DEPLOY_SIMULATE_FAILURE=1 skips the health wait and rolls back (rollback drill).
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=SCRIPTDIR/lib.sh
. "$DEPLOY_DIR/lib.sh"
load_env "$DEPLOY_DIR/deploy.env" DEPLOY_HOST DEPLOY_USER REMOTE_ROOT HEALTH_URL HEALTH_TIMEOUT_SECS
MODE="${1:-deploy}"
RESTART_MODE="${RESTART_MODE:-signal}"
# The old process drains for up to SHUTDOWN_GRACE_SECS before exiting; the margin covers the Service restart.
STOP_TIMEOUT_SECS=$((${SHUTDOWN_GRACE_SECS:-30} + 30))
SSH=(ssh -o BatchMode=yes "$DEPLOY_USER@$DEPLOY_HOST")
# The SSH stdout may start with the account's banner (deploy/README.md): remote() drops it, release.sh
# writing its messages on stderr; values come back through remote_value / marked_value (lib.sh).
remote() { "${SSH[@]}" "BIJE_ROOT='$REMOTE_ROOT' $*" >/dev/null; }

upload() {
  local dir f
  check_remote_space "${SSH[@]}"
  "$DEPLOY_DIR/build.sh"
  BUILD_ID="$(cat "$DEPLOY_DIR/dist/BUILD_ID")"
  [ -n "$BUILD_ID" ] || die "BUILD_ID vide dans $DEPLOY_DIR/dist"
  RELEASE="$(date -u +%Y%m%dT%H%M%SZ)-$BUILD_ID"
  dir="$REMOTE_ROOT/releases/$RELEASE"
  # SFTP, not rsync: rsync runs its protocol over the SSH stdout, which the banner corrupts.
  {
    echo "-mkdir $(sftp_quote "$REMOTE_ROOT/releases")"
    echo "mkdir $(sftp_quote "$dir")"
    for f in "$DEPLOY_DIR/dist/server" "$DEPLOY_DIR/dist/BUILD_ID" "$DEPLOY_DIR"/remote/*.sh "$DEPLOY_DIR/lib.sh"; do
      echo "put $(sftp_quote "$f") $(sftp_quote "$dir/$(basename "$f")")"
    done
    # The AI process, flat: one program and its licences.
    echo "mkdir $(sftp_quote "$dir/ai")"
    for f in "$DEPLOY_DIR"/dist/ai/*; do
      echo "put $(sftp_quote "$f") $(sftp_quote "$dir/ai/$(basename "$f")")"
    done
  } | sftp_batch "$DEPLOY_USER@$DEPLOY_HOST" || die "envoi SFTP de la release $RELEASE impossible"
  "${SSH[@]}" "chmod 750 '$dir' '$dir'/*" >/dev/null || die "chmod de la release $RELEASE impossible"
  echo "release envoyée : $RELEASE" >&2
}

manual_restart_prompt() {
  if [ "$RESTART_MODE" = manual ]; then
    read -rp "Redémarre le Service « bije » dans l'admin alwaysdata, puis appuie sur Entrée. " _
  fi
}

# new_release_healthy <old_started_at>: the old process stops within the grace period, then /health
# serves BUILD_ID with a new start time.
new_release_healthy() {
  [ "${DEPLOY_SIMULATE_FAILURE:-0}" != 1 ] || { echo "DEPLOY_SIMULATE_FAILURE=1 : échec simulé" >&2; return 1; }
  wait_for_old_exit "$HEALTH_URL" "$1" "$STOP_TIMEOUT_SECS" &&
    wait_for_restart "$HEALTH_URL" "$BUILD_ID" "$1" "$HEALTH_TIMEOUT_SECS"
}

# roll_back <reason>: points `current` back at the previous release, restarts, confirms it, exits 1.
roll_back() {
  local prev_id
  echo "$1 : retour à la release précédente" >&2
  # release.sh rollback prints the restored build as the marked line __BIJE__build_id=<id>.
  prev_id="$("${SSH[@]}" "BIJE_ROOT='$REMOTE_ROOT' $restart_env '$REMOTE_ROOT/releases/$RELEASE/release.sh' rollback" |
    marked_value build_id)" || die "retour arrière impossible : voir ~/admin/logs/services/<YYYY>/ sur le serveur"
  manual_restart_prompt
  if wait_for_restart "$HEALTH_URL" "$prev_id" "" "$((STOP_TIMEOUT_SECS + HEALTH_TIMEOUT_SECS))"; then
    echo "Retour arrière OK : $prev_id" >&2
  else
    echo "Retour arrière NON confirmé : voir ~/admin/logs/services/<YYYY>/ sur le serveur" >&2
  fi
  exit 1
}

# One deploy at a time on the server: deploy/remote/autodeploy.sh takes the same lock. A lock older than
# 30 minutes is the leftover of an interrupted deploy.
take_lock() {
  local got
  got="$(remote_value lock "if mkdir '$REMOTE_ROOT/deploy.lock' 2>/dev/null; then echo ok;
    elif [ -n \"\$(find '$REMOTE_ROOT/deploy.lock' -maxdepth 0 -mmin +30)\" ]; then rm -rf '$REMOTE_ROOT/deploy.lock' && mkdir '$REMOTE_ROOT/deploy.lock' && echo ok;
    else echo busy; fi" "${SSH[@]}")" || die "verrou de déploiement illisible sur le serveur"
  [ "$got" = ok ] || die "un autre déploiement est en cours ($REMOTE_ROOT/deploy.lock) : réessayer dans quelques minutes"
  trap '"${SSH[@]}" "rm -rf '"'"'$REMOTE_ROOT/deploy.lock'"'"'" >/dev/null 2>&1 || true' EXIT
}

case "$MODE" in
  stage)
    take_lock
    upload
    remote "BIJE_RESTART_CMD=true '$REMOTE_ROOT/releases/$RELEASE/release.sh' activate '$RELEASE'"
    echo "Release $RELEASE en place (current). Crée le Service « bije » (deploy/README.md), puis : deploy/deploy.sh check"
    ;;
  check)
    id="$(remote_value build_id "cat '$REMOTE_ROOT/current/BUILD_ID'" "${SSH[@]}")" ||
      die "current/BUILD_ID illisible sur le serveur"
    wait_for_restart "$HEALTH_URL" "$id" "" "$HEALTH_TIMEOUT_SECS"
    ;;
  deploy)
    take_lock
    upload
    old_started="$(curl -fsS -m 10 "$HEALTH_URL" 2>/dev/null | jq -r '.started_at // empty' 2>/dev/null || true)"
    restart_env=""
    if [ "$RESTART_MODE" = manual ]; then restart_env="BIJE_RESTART_CMD=true"; fi
    if ! remote "$restart_env '$REMOTE_ROOT/releases/$RELEASE/release.sh' activate '$RELEASE'"; then
      # Refused before the switch, or failed after it (SSH drop, restart error): `current` tells which.
      live="$(remote_value current "readlink '$REMOTE_ROOT/current'" "${SSH[@]}")" ||
        die "activation interrompue et current illisible : vérifier sur le serveur, puis deploy/deploy.sh check"
      [ "$live" = "releases/$RELEASE" ] || die "activation refusée, current inchangé ($live)"
      roll_back "Activation interrompue après la bascule"
    fi
    manual_restart_prompt
    if new_release_healthy "$old_started"; then
      remote "'$REMOTE_ROOT/current/release.sh' prune 5" || echo "prune échoué (sans gravité)" >&2
      echo "Déployé : $RELEASE"
    else
      roll_back "Échec du health check"
    fi
    ;;
  *) die "usage : deploy/deploy.sh [deploy|stage|check]" ;;
esac

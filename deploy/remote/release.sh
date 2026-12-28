#!/usr/bin/env bash
# Release switch for Bije on alwaysdata. Shipped inside every release directory.
#   release.sh activate <release>   check the binary runs here, point `current` at it, restart
#   release.sh rollback             point `current` back at the previous release, restart; prints __BIJE__build_id=<id>
#   release.sh prune <keep>         delete old releases, keeping the newest <keep>, current and previous
#   release.sh restart              restart the running server
# BIJE_ROOT (default ~/bije) is the tree; BIJE_RESTART_CMD replaces the restart (tests, manual mode).
set -euo pipefail
ROOT="${BIJE_ROOT:-$HOME/bije}"
# Normalize (repeated and trailing slashes, e.g. HOME=/home/x/) so the restart pattern equals the real process path.
ROOT="$(printf '%s' "$ROOT" | tr -s /)"
ROOT="${ROOT%/}"

die() { echo "release.sh: $*" >&2; exit 1; }

current_release() {
  if [ -L "$ROOT/current" ]; then basename "$(readlink "$ROOT/current")"; fi
}

# flip <release>: points `current` at releases/<release> atomically (rename of a new symlink over the old one).
flip() {
  ln -sfn "releases/$1" "$ROOT/.current.new"
  if [ "$(uname -s)" = Linux ]; then
    mv -Tf "$ROOT/.current.new" "$ROOT/current"
  else
    # BSD mv has no -T and would move the link into the directory `current` points at (test host only).
    python3 -c 'import os, sys; os.replace(sys.argv[1], sys.argv[2])' "$ROOT/.current.new" "$ROOT/current"
  fi
}

restart() {
  if [ -n "${BIJE_RESTART_CMD:-}" ]; then
    bash -c "$BIJE_RESTART_CMD"
    return
  fi
  # The alwaysdata Service starts its command again when it exits; SIGTERM triggers the graceful shutdown.
  # The pattern derives from BIJE_ROOT and must match the Service command ("$REMOTE_ROOT/current/server").
  if pkill -TERM -u "$(id -u)" -f "^$ROOT/current/server\$"; then
    echo "release.sh: SIGTERM envoyé au serveur" >&2
  else
    echo "release.sh: aucun processus $ROOT/current/server (Service arrêté ?)" >&2
  fi
}

activate() {
  local rel="$1" dir="$ROOT/releases/$1" want got prev
  [ -x "$dir/server" ] || die "binaire absent : $dir/server"
  [ -f "$dir/BUILD_ID" ] || die "BUILD_ID absent dans $dir"
  want="$(cat "$dir/BUILD_ID")"
  [ -n "$want" ] || die "BUILD_ID vide dans $dir"
  if [ "$(uname -s)" = Linux ] && command -v ldd >/dev/null 2>&1; then
    if ldd "$dir/server" 2>&1 | grep -q 'not found'; then
      ldd "$dir/server" >&2
      die "bibliothèques manquantes pour $dir/server"
    fi
  fi
  got="$("$dir/server" version 2>&1)" || die "le binaire ne démarre pas ici : $got"
  [ "$got" = "$want" ] || die "le binaire annonce « $got », attendu « $want »"
  # @ia and everything else the AI does run through Node.js (ai/): a server whose AI worked must not lose it here.
  # From shared/, the Service's working directory (its .env). Nothing to check when .env configures no AI.
  if [ -f "$ROOT/shared/.env" ]; then
    got="$(cd "$ROOT/shared" && "$dir/server" ai-check 2>&1)" ||
      die "l'IA ne démarrerait pas : $got. Il faut Node.js 22.13 ou plus récent (NODEJS_VERSION=24 ou AI_NODE=<chemin> dans shared/.env) ; voir deploy/README.md, « Node.js »"
  fi
  prev="$(current_release)"
  [ "$prev" != "$rel" ] || die "$rel est déjà la release active"
  if [ -n "$prev" ]; then printf '%s\n' "$prev" > "$ROOT/previous"; fi
  flip "$rel"
  echo "release.sh: current -> $rel (précédente : ${prev:-aucune})" >&2
  restart >&2
}

rollback() {
  local prev
  [ -f "$ROOT/previous" ] || die "pas de release précédente"
  prev="$(cat "$ROOT/previous")"
  [ -x "$ROOT/releases/$prev/server" ] || die "release précédente introuvable : $prev"
  flip "$prev"
  rm -f "$ROOT/previous"
  echo "release.sh: retour à $prev" >&2
  restart >&2
  # Marked line: the SSH stdout may start with the account banner (deploy.sh reads it with marked_value).
  printf '__BIJE__build_id=%s\n' "$(cat "$ROOT/releases/$prev/BUILD_ID")"
}

prune() {
  local keep="$1" cur prev="" rel
  [[ "$keep" =~ ^[1-9][0-9]*$ ]] || die "prune : nombre invalide « $keep »"
  cur="$(current_release)"
  if [ -f "$ROOT/previous" ]; then prev="$(cat "$ROOT/previous")"; fi
  find "$ROOT/releases" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort -r | tail -n +"$((keep + 1))" |
    while read -r rel; do
      if [ "$rel" = "$cur" ] || [ "$rel" = "$prev" ]; then continue; fi
      rm -rf "${ROOT:?}/releases/$rel"
      echo "release.sh: supprimé $rel" >&2
    done
}

case "${1:-}" in
  activate) [ $# -eq 2 ] || die "usage : release.sh activate <release>"; activate "$2" ;;
  rollback) rollback ;;
  prune) prune "${2:-5}" ;;
  restart) restart >&2 ;;
  *) die "usage : release.sh activate <release> | rollback | prune <n> | restart" ;;
esac

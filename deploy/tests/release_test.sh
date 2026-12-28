# shellcheck shell=bash disable=SC2034,SC2016,SC2012 # sourced by run.sh; fixtures read by lib.sh
# Tests of deploy/remote/release.sh against a fake ~/bije tree (sourced by run.sh).
ROOT="$TMP/bije"
mkdir -p "$ROOT/releases"

# make_release <name> <BUILD_ID file content> <what the fake binary prints for `version`>
make_release() {
  local d="$ROOT/releases/$1"
  mkdir -p "$d"
  printf '%s\n' "$2" > "$d/BUILD_ID"
  # `ai-check` fails while $TMP/no-node exists.
  printf '#!/bin/sh\ncase "$1" in version) echo %s ;; ai-check) [ ! -e "%s/no-node" ] || { echo "no Node.js"; exit 1; } ;; esac\n' "$3" "$TMP" > "$d/server"
  chmod +x "$d/server"
  cp "$DEPLOY_DIR/remote/release.sh" "$d/release.sh"
}
rel() { BIJE_ROOT="$ROOT" BIJE_RESTART_CMD="echo restart >> '$TMP/restarts'" "$ROOT/releases/$1/release.sh" "${@:2}" 2>>"$TMP/stderr"; }
restarts() { if [ -f "$TMP/restarts" ]; then wc -l < "$TMP/restarts" | tr -d ' '; else echo 0; fi; }
target() { readlink "$ROOT/current"; }

make_release r1 b1 b1
check "activate r1 sur un arbre vide" rel r1 activate r1
check "current -> releases/r1" eq "$(target)" releases/r1
check "un redémarrage" eq "$(restarts)" 1
check "pas de previous au premier déploiement" test ! -e "$ROOT/previous"

make_release r2 b2 b2
check "activate r2" rel r2 activate r2
check "current -> releases/r2" eq "$(target)" releases/r2
check "previous = r1" eq "$(cat "$ROOT/previous")" r1
check "deux redémarrages" eq "$(restarts)" 2

make_release r3 b3 autre-chose
check_fails "activate refuse un binaire qui annonce une autre version" rel r3 activate r3
check "current reste sur r2" eq "$(target)" releases/r2
check "pas de redémarrage en plus" eq "$(restarts)" 2

# An empty build id (BIJE_BUILD_ID unset at build time would give "dev", an empty file is a broken upload).
make_release r3e "" ""
check_fails "activate refuse un BUILD_ID vide" rel r3e activate r3e
check "current reste sur r2 (BUILD_ID vide)" eq "$(target)" releases/r2
rm -rf "$ROOT/releases/r3e"

# The AI runs through Node.js: without it, the release that works stays.
make_release r3n b3n b3n
mkdir -p "$ROOT/shared"
: > "$ROOT/shared/.env"
: > "$TMP/no-node"
check_fails "activate refuse une release dont l'IA ne démarrerait pas" rel r3n activate r3n
check "current reste sur r2 (sans Node.js)" eq "$(target)" releases/r2
rm -rf "$TMP/no-node" "$ROOT/releases/r3n"

check "rollback affiche le build restauré (ligne marquée)" eq "$(rel r2 rollback)" "__BIJE__build_id=b1"
check "current -> releases/r1 après rollback" eq "$(target)" releases/r1
check "previous effacé après rollback" test ! -e "$ROOT/previous"
check "current reste un lien symbolique" test -L "$ROOT/current"
check "bascule atomique : pas de lien temporaire restant" test ! -e "$ROOT/.current.new" -a ! -L "$ROOT/.current.new"
check "bascule : aucun lien glissé dans une release" test -z "$(find "$ROOT/releases" -name .current.new)"
check_fails "second rollback refusé" rel r2 rollback
check_fails "activate refuse la release déjà active" rel r1 activate r1

make_release r4 b4 b4
make_release r5 b5 b5
make_release r6 b6 b6
check "prune 2" rel r1 prune 2
check "prune garde current (r1) et les 2 plus récentes" eq "$(ls "$ROOT/releases" | tr '\n' ' ')" "r1 r5 r6 "

# restart() must match the real process path even when BIJE_ROOT has repeated or trailing slashes
# ($HOME=/home/x/ in the alwaysdata scheduled task).
mkdir -p "$TMP/fakebin"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/pkill-args"\nexit 0\n' "$TMP" > "$TMP/fakebin/pkill"
chmod +x "$TMP/fakebin/pkill"
slashy_restart() { PATH="$TMP/fakebin:$PATH" BIJE_ROOT="$TMP//bije/" "$ROOT/releases/r1/release.sh" restart 2>>"$TMP/stderr"; }
check "restart avec BIJE_ROOT à double et trailing slash" slashy_restart
check "restart : motif pkill normalisé" eq "$(tail -n 1 "$TMP/pkill-args")" "^$TMP/bije/current/server\$"

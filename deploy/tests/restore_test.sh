# shellcheck shell=bash source=/dev/null disable=SC2034
# Tests of the dump guard in deploy/remote/restore-drill.sh (sourced by run.sh).
. "$DEPLOY_DIR/remote/restore-drill.sh"
check "dump ordinaire accepté" dump_is_safe <<<$'SET statement_timeout = 0;\nCREATE TABLE public.users (id uuid);\nCOPY public.users (id) FROM stdin;\n\\.\n'
check_fails "\\connect refusé" dump_is_safe <<<$'\\connect moncompte_bije\nCREATE TABLE t (id int);\n'
check_fails "\\c refusé" dump_is_safe <<<$'\\c moncompte_bije\n'
check_fails "CREATE DATABASE refusé" dump_is_safe <<<$'CREATE DATABASE moncompte_bije WITH TEMPLATE = template0;\n'
check_fails "DROP DATABASE refusé" dump_is_safe <<<$'DROP DATABASE moncompte_bije;\n'

# latest_backup: newest dated folder, ignoring the "latest" link
mkdir -p "$TMP/bk/2026-10-01" "$TMP/bk/2026-10-02" "$TMP/bk/latest"
BACKUPS="$TMP/bk"
check "dernière sauvegarde datée (pas « latest »)" eq "$(latest_backup)" 2026-10-02

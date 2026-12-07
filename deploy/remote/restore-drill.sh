#!/usr/bin/env bash
# Restore drill for Bije on alwaysdata: loads the newest nightly PostgreSQL dump into an empty scratch
# database, compares row counts with production and checks that media files are in the file backup.
#   restore-drill.sh <scratch_db> [backup_dir_name]    the drill
#   restore-drill.sh clean <scratch_db>                drop every table of the scratch database
# BIJE_ROOT (default ~/bije), BACKUP_ROOT (default ~/admin/backup). Never writes to production.
# Backup layout: <BACKUP_ROOT>/<YYYY-MM-DD>/{crons,files,mails,postgresql}/ and latest; the dump is
# postgresql/<db>.sql.zst, media files mirror the home under files/ (files/bije/shared/media/...).
# The last line is "RESTORE OK ...", preceded by the marked line "__BIJE__restore=OK" (SSH banners).

# dump_is_safe < dump.sql : fails when the dump would switch or (re)create a database.
dump_is_safe() { ! grep -qE '^(\\connect|\\c |CREATE DATABASE|DROP DATABASE)'; }

fail_now() { echo "restore-drill: $*" >&2; exit 1; }

decompress() {
  if command -v zstdcat >/dev/null; then zstdcat "$1"; elif command -v zstd >/dev/null; then zstd -dc "$1"; else fail_now "ni zstdcat ni zstd"; fi
}

prod_url() {
  local url
  url="$(sed -n "s/^DATABASE_URL='\(.*\)'\$/\1/p" "$ROOT/shared/.env")"
  [ -n "$url" ] || fail_now "DATABASE_URL introuvable dans $ROOT/shared/.env"
  case "$url" in *\?*) fail_now "DATABASE_URL avec paramètres (?…) : non géré" ;; esac
  echo "$url"
}

scratch_url_for() { # <prod_url> <scratch_db>
  [ "$2" != "${1##*/}" ] || fail_now "la base de test doit être différente de la production"
  echo "${1%/*}/$2"
}

clean() {
  local scratch_url tables
  scratch_url="$(scratch_url_for "$(prod_url)" "$1")"
  tables="$(psql -X -qtA "$scratch_url" -c "SELECT string_agg(format('%I', tablename), ', ') FROM pg_tables WHERE schemaname = 'public'")"
  if [ -n "$tables" ]; then psql -X -q "$scratch_url" -c "DROP TABLE $tables CASCADE"; fi
  echo "base $1 vidée"
}

# latest_backup: name of the newest dated folder of BACKUPS (not the "latest" link).
latest_backup() {
  local d
  for d in "$BACKUPS"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]; do [ -d "$d" ] && basename "$d"; done | sort | tail -1
}

drill() {
  local scratch="$1" url scratch_url backup dir dump n errors fails=0 t p s media missing=0 path thumb
  url="$(prod_url)"
  scratch_url="$(scratch_url_for "$url" "$scratch")"
  backup="${2:-$(latest_backup)}"
  [ -n "$backup" ] || fail_now "aucune sauvegarde datée dans $BACKUPS"
  dir="$BACKUPS/$backup"
  dump="$dir/postgresql/${url##*/}.sql.zst"
  if [ ! -f "$dump" ]; then
    find "$dir" -maxdepth 3 | head -40 >&2
    fail_now "dump absent : $dump (passer le bon dossier en 2e argument)"
  fi
  echo "sauvegarde : $dir"
  decompress "$dump" | dump_is_safe || fail_now "le dump change de base (\\connect, CREATE DATABASE) : restauration manuelle uniquement"
  n="$(psql -X -qtA "$scratch_url" -c "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'")"
  [ "$n" = 0 ] || fail_now "la base $scratch n'est pas vide ($n tables) : restore-drill.sh clean $scratch"

  decompress "$dump" | psql -X -q "$scratch_url" >/dev/null 2>"$ROOT/shared/restore-drill.log" || true
  errors="$(grep 'ERROR' "$ROOT/shared/restore-drill.log" | grep -v 'already exists' || true)"
  [ -z "$errors" ] || { echo "$errors" >&2; fail_now "erreurs pendant la restauration ($ROOT/shared/restore-drill.log)"; }

  printf '%-20s %12s %12s\n' table production restaurée
  for t in $(psql -X -qtA "$url" -c "SELECT tablename FROM pg_tables WHERE schemaname = 'public' ORDER BY 1"); do
    p="$(psql -X -qtA "$url" -c "SELECT count(*) FROM \"$t\"")"
    s="$(psql -X -qtA "$scratch_url" -c "SELECT count(*) FROM \"$t\"" 2>/dev/null || echo absente)"
    printf '%-20s %12s %12s\n' "$t" "$p" "$s"
    if [ "$s" = absente ] || [ "$s" -gt "$p" ]; then fails=$((fails + 1)); fi
  done
  [ "$(psql -X -qtA "$scratch_url" -c "SELECT count(*) FROM users WHERE kind = 'bot'")" = 1 ] || { echo "utilisateur ia absent" >&2; fails=$((fails + 1)); }
  [ "$(psql -X -qtA "$scratch_url" -c "SELECT count(*) FROM users WHERE kind = 'human'")" -gt 0 ] || { echo "aucun utilisateur humain restauré" >&2; fails=$((fails + 1)); }

  media="$(find "$dir" -type d -path '*/bije/shared/media' -print -quit 2>/dev/null)"
  if [ -z "$media" ]; then
    echo "dossier média absent de la sauvegarde de fichiers" >&2
    fails=$((fails + 1))
  else
    echo "médias sauvegardés : $media"
    while IFS='|' read -r path thumb; do
      [ -n "$path" ] || continue
      [ -f "$media/$path" ] || { echo "manquant : $path" >&2; missing=$((missing + 1)); }
      [ -f "$media/$thumb" ] || { echo "manquant : $thumb" >&2; missing=$((missing + 1)); }
    done < <(psql -X -qtA "$scratch_url" -c "SELECT path, thumb_path FROM media ORDER BY random() LIMIT 20")
    [ "$missing" -eq 0 ] || fails=$((fails + 1))
  fi
  [ "$fails" -eq 0 ] || fail_now "$fails contrôle(s) en échec"
  echo "__BIJE__restore=OK"
  echo "RESTORE OK (vider ensuite : restore-drill.sh clean $scratch)"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  ROOT="${BIJE_ROOT:-$HOME/bije}"
  BACKUPS="${BACKUP_ROOT:-$HOME/admin/backup}"
  case "${1:-}" in
    clean) [ -n "${2:-}" ] || fail_now "usage : restore-drill.sh clean <base_de_test>"; clean "$2" ;;
    "") fail_now "usage : restore-drill.sh <base_de_test> [dossier_de_sauvegarde] | clean <base_de_test>" ;;
    *) drill "$1" "${2:-}" ;;
  esac
fi

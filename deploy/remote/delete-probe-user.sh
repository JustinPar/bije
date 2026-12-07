#!/usr/bin/env bash
# Deletes a user created by deploy/verify.sh (human, display name starting with "Sonde ") together
# with the media it uploaded and the conversations where it is the only human: those conversations, the
# media rows, then their files under MEDIA_DIR, then the user.
# Prints the marked lines "__BIJE__media=<n>" and "__BIJE__user=<display name>" (the SSH stdout may
# start with the account banner; verify.sh reads them by marker); exits 1 when the user was not deleted.
# Usage: delete-probe-user.sh <uuid>    (BIJE_ROOT, default ~/bije, holds shared/.env)
set -euo pipefail
ROOT="${BIJE_ROOT:-$HOME/bije}"
id="${1:-}"
[[ "$id" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || { echo "id invalide : $id" >&2; exit 1; }
envf="$ROOT/shared/.env"
url="$(sed -n "s/^DATABASE_URL='\(.*\)'\$/\1/p" "$envf")"
[ -n "$url" ] || { echo "DATABASE_URL introuvable dans $envf" >&2; exit 1; }
media_dir="$(sed -n 's/^MEDIA_DIR=//p' "$envf" | tail -1)"
sql() { psql -X "$url" -v ON_ERROR_STOP=1 -qtA -c "$1"; }

# Only a probe user: the media of anyone else are never touched.
is_probe="$(sql "SELECT count(*) FROM users WHERE id = '$id' AND kind = 'human' AND display_name LIKE 'Sonde %'")"
[ "$is_probe" = 1 ] || { echo "aucune sonde avec l'id $id" >&2; exit 1; }

# Conversations where the probe is the only human (verify.sh's voice group): their messages reference
# the probe and would block its deletion. Messages, members and transcripts go with them (cascade).
sql "DELETE FROM conversations c
     WHERE EXISTS (SELECT 1 FROM members m WHERE m.conversation_id = c.id AND m.user_id = '$id')
       AND NOT EXISTS (SELECT 1 FROM members m JOIN users u ON u.id = m.user_id
                       WHERE m.conversation_id = c.id AND u.id <> '$id' AND u.kind = 'human')" >/dev/null

rows="$(sql "DELETE FROM media WHERE owner_id = '$id' RETURNING path, thumb_path")"
n=0
while IFS='|' read -r path thumb; do
  [ -n "$path" ] || continue
  for rel in "$path" "$thumb"; do
    case "$rel" in /* | *..*) echo "chemin média suspect, ignoré : $rel" >&2; continue ;; esac
    [ -n "$media_dir" ] && rm -f "$media_dir/$rel"
  done
  n=$((n + 1))
done <<<"$rows"
echo "__BIJE__media=$n"

name="$(sql "DELETE FROM users WHERE id = '$id' AND kind = 'human' AND display_name LIKE 'Sonde %' RETURNING display_name")"
[ -n "$name" ] || { echo "utilisateur non supprimé : $id" >&2; exit 1; }
echo "__BIJE__user=$name"

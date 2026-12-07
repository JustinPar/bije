# shellcheck shell=bash # sourced by run.sh
# Tests of deploy/release-notes.sh: the newest section of the notes, nothing else.
NOTES="$DEPLOY_DIR/release-notes.sh"

cat > "$TMP/notes.md" <<'MD'
# Notes de version

Rules mentioning `## Prochaine version` inline.

## Prochaine version

- Réagis d'un double tap.
  Sur iPhone et Android.

- Un deuxième point.


## 2026-10-16

- Ancienne ligne.
MD
check "la première section seule, sans titre ni lignes vides autour" \
  eq "$("$NOTES" "$TMP/notes.md")" "$(printf '%s\n' "- Réagis d'un double tap." "  Sur iPhone et Android." "" "- Un deuxième point.")"

printf '# Notes de version\n\nRien encore.\n' > "$TMP/empty.md"
check "rien sans section" eq "$("$NOTES" "$TMP/empty.md")" ""
check "rien sans fichier" eq "$("$NOTES" "$TMP/absent.md")" ""
check "le vrai fichier a une première section" test -n "$("$NOTES")"

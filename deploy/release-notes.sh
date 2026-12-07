#!/usr/bin/env bash
# Prints the newest release notes: the body of the first « ## » section of docs/notes-de-version.md (or of
# the file given), without its heading or the blank lines around it. Prints nothing when there is none.
# Read by GitHub Actions (server and Android releases) and by Xcode Cloud (TestFlight « What to Test »).
# Usage: deploy/release-notes.sh [file]
set -euo pipefail
file="${1:-$(cd "$(dirname "$0")/.." && pwd)/docs/notes-de-version.md}"
[ -f "$file" ] || exit 0
awk '
  /^## / { if (seen) exit; seen = 1; next }
  seen { lines[++n] = $0 }
  END {
    s = 1; while (s <= n && lines[s] ~ /^[[:space:]]*$/) s++
    e = n; while (e >= s && lines[e] ~ /^[[:space:]]*$/) e--
    for (i = s; i <= e; i++) print lines[i]
  }
' "$file"

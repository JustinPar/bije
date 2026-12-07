#!/usr/bin/env bash
# Runs the deploy script tests (deploy/tests/*_test.sh) on the Mac. Touches nothing remote.
set -uo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export DEPLOY_DIR
FAILS=0
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

ok() { echo "ok   - $1"; }
ko() { echo "FAIL - $1"; FAILS=$((FAILS + 1)); }
# check <name> <command...>: passes when the command succeeds.
check() { local name="$1"; shift; if "$@"; then ok "$name"; else ko "$name"; fi; }
# check_fails <name> <command...>: passes when the command fails.
check_fails() { local name="$1"; shift; if "$@"; then ko "$name"; else ok "$name"; fi; }
# eq <got> <want>
eq() { [ "$1" = "$2" ] || { echo "     obtenu « $1 », attendu « $2 »"; return 1; }; }
# file_mode <path>: octal permissions (GNU stat on Linux, BSD stat on the Mac).
file_mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

for t in "$DEPLOY_DIR"/tests/*_test.sh; do
  echo "# $(basename "$t")"
  # shellcheck disable=SC2034 # read by the sourced test files
  TMP="$(mktemp -d "$TMP_ROOT/t.XXXXXX")"
  # shellcheck source=/dev/null
  . "$t"
done

if [ "$FAILS" -eq 0 ]; then echo "ALL OK"; else echo "$FAILS échec(s)"; exit 1; fi

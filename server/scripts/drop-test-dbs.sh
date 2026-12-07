#!/usr/bin/env bash
# Drops every leftover bijsender_test_* database created by the integration tests.
set -euo pipefail
ADMIN="${TEST_DATABASE_URL:-postgres://localhost/postgres}"
psql "$ADMIN" -At -c "SELECT datname FROM pg_database WHERE datname LIKE 'bijsender_test_%'" \
  | while read -r db; do psql "$ADMIN" -q -c "DROP DATABASE IF EXISTS \"$db\""; echo "dropped $db"; done

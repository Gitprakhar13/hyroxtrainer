#!/usr/bin/env bash
# Applies every migration to a throwaway Postgres and runs the SQL tests.
#
#   scripts/test-db.sh                 # starts a temporary local cluster
#   DATABASE_URL=postgres://... scripts/test-db.sh   # uses an empty database you provide
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" != "--inner" ]]; then
  exec scripts/with-test-db.sh "$0" --inner
fi
for f in supabase/tests/test_*.sql; do
  echo "test     $(basename "$f")"
  psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1 -o /dev/null -f "$f"
done
echo "all database tests passed"

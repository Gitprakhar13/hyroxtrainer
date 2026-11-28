#!/usr/bin/env bash
# Applies every migration to a throwaway Postgres and runs the SQL tests.
#
#   scripts/test-db.sh                 # starts a temporary local cluster
#   DATABASE_URL=postgres://... scripts/test-db.sh   # uses an empty database you provide
#
# Needs Postgres 15+ client and server binaries (pg_ctl, initdb) when
# DATABASE_URL is not set.
set -euo pipefail
cd "$(dirname "$0")/.."

cleanup() { :; }
if [[ -z "${DATABASE_URL:-}" ]]; then
  PGBIN="${PGBIN:-$(dirname "$(command -v pg_ctl || ls /usr/lib/postgresql/*/bin/pg_ctl | tail -1)")}"
  TMP="$(mktemp -d)"
  "$PGBIN/initdb" -D "$TMP/data" -U postgres --auth=trust >/dev/null
  "$PGBIN/pg_ctl" -D "$TMP/data" -o "-k $TMP -p 54399 -c listen_addresses=''" -l "$TMP/log" -w start >/dev/null
  cleanup() { "$PGBIN/pg_ctl" -D "$TMP/data" -m immediate stop >/dev/null || true; rm -rf "$TMP"; }
  DATABASE_URL="postgresql://postgres@/postgres?host=$TMP&port=54399"
fi
trap cleanup EXIT

run() { psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1 "$@"; }

run -c 'create extension if not exists pgcrypto;' -f supabase/tests/auth_stub.sql
for f in supabase/migrations/*.sql; do
  echo "migrate  $(basename "$f")"
  run -f "$f"
done
for f in supabase/tests/test_*.sql; do
  echo "test     $(basename "$f")"
  run -o /dev/null -f "$f"
done
echo "all database tests passed"

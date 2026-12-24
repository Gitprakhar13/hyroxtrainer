#!/usr/bin/env bash
# Applies every migration to a throwaway Postgres, then runs a command with
# DATABASE_URL pointing at it.
#
#   scripts/with-test-db.sh npm --prefix api test
#   DATABASE_URL=postgres://... scripts/with-test-db.sh <cmd>   # use an empty database you provide
#
# Needs Postgres 15+ client and server binaries (pg_ctl, initdb) when
# DATABASE_URL is not set.
set -euo pipefail
cd "$(dirname "$0")/.."

cleanup() { :; }
if [[ -z "${DATABASE_URL:-}" ]]; then
  PGBIN="${PGBIN:-$(dirname "$(command -v pg_ctl || ls /usr/lib/postgresql/*/bin/pg_ctl | tail -1)")}"
  PORT="${PGPORT_TEST:-54399}"
  TMP="$(mktemp -d)"
  "$PGBIN/initdb" -D "$TMP/data" -U postgres --auth=trust >/dev/null
  "$PGBIN/pg_ctl" -D "$TMP/data" -o "-k $TMP -p $PORT -c listen_addresses=''" -l "$TMP/log" -w start >/dev/null
  cleanup() { "$PGBIN/pg_ctl" -D "$TMP/data" -m immediate stop >/dev/null || true; rm -rf "$TMP"; }
  DATABASE_URL="postgresql://postgres@/postgres?host=$TMP&port=$PORT"
fi
trap cleanup EXIT
export DATABASE_URL

run() { psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1 "$@"; }

# Supabase tells migrations apart by the number alone, so two files sharing
# one would stop `supabase db push`.
dupes="$(ls supabase/migrations | cut -d_ -f1 | sort | uniq -d)"
if [[ -n "$dupes" ]]; then echo "two migrations share a number: $dupes" >&2; exit 1; fi

run -c 'create extension if not exists pgcrypto;' -f supabase/tests/auth_stub.sql
for f in supabase/migrations/*.sql; do
  echo "migrate  $(basename "$f")"
  run -f "$f"
done
"$@"

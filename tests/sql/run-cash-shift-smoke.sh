#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
pg_bin=${POSTGRES_BIN_DIR:-$(pg_config --bindir)}
for command in initdb pg_ctl psql; do
  if [[ ! -x "$pg_bin/$command" ]]; then
    printf 'PostgreSQL server tools are missing from %s; set POSTGRES_BIN_DIR.\n' "$pg_bin" >&2
    exit 1
  fi
done

# Always create an isolated cluster; never use a supplied connection string.
scratch=$(mktemp -d /tmp/erp-cash-shift.XXXXXX)
clean_up() {
  local status=$?
  if ((status != 0)); then
    for log in init.log server.log; do
      if [[ -f "$scratch/$log" ]]; then tail -20 "$scratch/$log" >&2; fi
    done
  fi
  env -i PATH="$PATH" "$pg_bin/pg_ctl" -D "$scratch/data" -m immediate -w stop >/dev/null 2>&1 || true
  rm -rf -- "$scratch"
}
trap clean_up EXIT

env -i PATH="$PATH" "$pg_bin/initdb" -D "$scratch/data" -U shift_smoke \
  --auth-local=trust --auth-host=reject --no-locale --encoding=UTF8 >"$scratch/init.log" 2>&1
env -i PATH="$PATH" "$pg_bin/pg_ctl" -D "$scratch/data" -l "$scratch/server.log" \
  -o "-k $scratch -c listen_addresses='' -c wal_level=logical" -w start

db() {
  env -i PATH="$PATH" "$pg_bin/psql" -X --set=ON_ERROR_STOP=1 \
    --host="$scratch" --username=shift_smoke --dbname=postgres "$@"
}

# Minimal local Supabase schema needed by the repository's migrations.
db <<'SQL'
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role BYPASSRLS;
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY, email text, raw_user_meta_data jsonb);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
CREATE PUBLICATION supabase_realtime;
SQL

node --input-type=module -e '
  import { readFileSync } from "node:fs";
  const { entries } = JSON.parse(readFileSync("drizzle/migrations/meta/_journal.json", "utf8"));
  for (const { tag } of entries) console.log(tag);
' >"$scratch/journal"
while IFS= read -r migration; do
  if ! db --single-transaction --file="drizzle/migrations/$migration.sql" >"$scratch/migration.log" 2>&1; then
    cat "$scratch/migration.log" >&2
    exit 1
  fi
done <"$scratch/journal"

db --file=tests/sql/cash-shift-smoke.sql
printf 'Cash shift, sale replay, return, stock, cash, and journal reconciliation passed.\n'

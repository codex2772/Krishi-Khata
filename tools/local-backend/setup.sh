#!/usr/bin/env bash
# Brings up the local Supabase-compatible + PowerSync stack and provisions it so
# the app / smoke test can run against it. Idempotent. Dev-only; throwaway creds.
#
# Prints the --dart-define values to use for integration_test/sync_smoke_test.dart.
set -euo pipefail
cd "$(dirname "$0")"

PG=kk-local-postgres-1
GATEWAY=http://localhost:8000
POWERSYNC=http://localhost:8080
STORE=11111111-1111-1111-1111-111111111111
EMAIL=pilot@example.com
PW=password123
# anon JWT (HS256, role=anon) signed with the stack's shared secret.
ANON=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsImlzcyI6InN1cGFiYXNlLWRlbW8iLCJpYXQiOjE3MDAwMDAwMDAsImV4cCI6MjAwMDAwMDAwMH0.ZxBhVEYye2lqm5NDdkey-JP6uTHcqvZriXUoBtyQniY

psql() { docker exec -i "$PG" psql -U postgres -d postgres "$@"; }

echo "==> Starting containers"
docker compose up -d

echo "==> Waiting for Postgres"
until docker exec "$PG" pg_isready -U postgres -d postgres >/dev/null 2>&1; do sleep 1; done

echo "==> Waiting for GoTrue to create auth.users"
until psql -tAc "select to_regclass('auth.users')" 2>/dev/null | grep -q 'auth.users'; do sleep 1; done

echo "==> Applying app migration (if not already applied)"
if [ "$(psql -tAc "select to_regclass('public.customers')")" = "" ]; then
  psql -v ON_ERROR_STOP=1 < ../../supabase/migrations/0001_init.sql >/dev/null
  echo "    migration applied"
else
  echo "    already applied, skipping"
fi

echo "==> Logical replication publication + replica identity"
psql -v ON_ERROR_STOP=1 >/dev/null <<'SQL'
do $$ begin
  if not exists (select 1 from pg_publication where pubname='powersync') then
    create publication powersync for all tables;
  end if;
end $$;
do $$ declare r record; begin
  for r in select tablename from pg_tables where schemaname='public' loop
    execute format('alter table public.%I replica identity full;', r.tablename);
  end loop;
end $$;
SQL

echo "==> Reloading PostgREST schema cache"
psql -c "notify pgrst, 'reload schema';" >/dev/null

echo "==> Ensuring test user exists"
curl -s -X POST "$GATEWAY/auth/v1/signup" -H "apikey: $ANON" \
  -H "Content-Type: application/json" \
  -d "{\"email\":\"$EMAIL\",\"password\":\"$PW\"}" >/dev/null || true

UID_=$(psql -tAc "select id from auth.users where email='$EMAIL' limit 1" | tr -d '[:space:]')
echo "    user id: $UID_"

echo "==> Store + membership row"
psql -v ON_ERROR_STOP=1 >/dev/null <<SQL
insert into stores (id, name, gst_scheme) values ('$STORE','Pilot Krishi Kendra','regular')
  on conflict (id) do nothing;
insert into store_users (user_id, store_id, role) values ('$UID_','$STORE','owner')
  on conflict do nothing;
SQL

cat <<EOF

==> Ready. Run the smoke test on a runnable device (needs Xcode for macOS, or
    your Windows target) with:

  flutter test integration_test/sync_smoke_test.dart -d <device> \\
    --dart-define=SUPABASE_URL=$GATEWAY \\
    --dart-define=SUPABASE_ANON_KEY=$ANON \\
    --dart-define=POWERSYNC_URL=$POWERSYNC \\
    --dart-define=TEST_EMAIL=$EMAIL \\
    --dart-define=TEST_PASSWORD=$PW \\
    --dart-define=TEST_STORE_ID=$STORE
EOF

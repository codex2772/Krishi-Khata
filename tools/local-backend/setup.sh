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
BILLER_EMAIL=biller@example.com
VIEWER_EMAIL=viewer@example.com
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

echo "==> Applying app migrations"
# EVERY migration, in order, every time. They are written to be idempotent
# (create ... if not exists / drop policy if exists / add column if not exists),
# and applying only 0001 is how the stack quietly drifted behind the repo before.
for m in ../../supabase/migrations/*.sql; do
  printf '    %s ... ' "$(basename "$m")"
  psql -v ON_ERROR_STOP=1 < "$m" >/dev/null
  echo "ok"
done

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

echo "==> Ensuring test users exist"
# Three accounts, one per seeded role. The owner is what every earlier test used;
# the biller and viewer exist so the RLS suite can prove that the SERVER, not the
# UI, is what refuses a biller a payment (docs/DECISIONS.md §24).
signup() {
  curl -s -X POST "$GATEWAY/auth/v1/signup" -H "apikey: $ANON" \
    -H "Content-Type: application/json" \
    -d "{\"email\":\"$1\",\"password\":\"$PW\"}" >/dev/null || true
}
signup "$EMAIL"
signup "$BILLER_EMAIL"
signup "$VIEWER_EMAIL"

uid_of() {
  psql -tAc "select id from auth.users where email='$1' limit 1" | tr -d '[:space:]'
}
UID_=$(uid_of "$EMAIL")
BILLER_UID=$(uid_of "$BILLER_EMAIL")
VIEWER_UID=$(uid_of "$VIEWER_EMAIL")
echo "    owner:  $UID_"
echo "    biller: $BILLER_UID"
echo "    viewer: $VIEWER_UID"

echo "==> Store + membership rows (one per role)"
psql -v ON_ERROR_STOP=1 >/dev/null <<SQL
insert into stores (id, name, gst_scheme) values ('$STORE','Pilot Krishi Kendra','regular')
  on conflict (id) do nothing;
-- The trigger on stores seeds the role matrix for a NEW store; an existing one
-- (this script is idempotent) has to be asked explicitly.
select public.seed_role_permissions('$STORE');

insert into store_users (user_id, store_id, role) values
  ('$UID_','$STORE','owner'),
  ('$BILLER_UID','$STORE','biller'),
  ('$VIEWER_UID','$STORE','viewer')
  on conflict (user_id, store_id) do update set role = excluded.role;

-- Rebuild the permission projection, in case the matrix or the memberships were
-- written before migration 0005's triggers existed.
select public.rebuild_store_user_permissions();
SQL

echo "==> Permission projection (role -> permissions held)"
psql -tAc "select su.role, count(*) from store_users su
             join store_user_permissions p
               on p.user_id = su.user_id and p.store_id = su.store_id
           where su.store_id = '$STORE' group by su.role order by su.role" \
  | sed 's/^/    /'

cat <<EOF

==> Ready.

    Pure-Dart sync + RLS suite (no device needed):

  dart test test_native/ \\
    -DSUPABASE_URL=$GATEWAY \\
    -DSUPABASE_ANON_KEY=$ANON \\
    -DPOWERSYNC_URL=$POWERSYNC \\
    -DTEST_EMAIL=$EMAIL \\
    -DTEST_PASSWORD=$PW \\
    -DTEST_STORE_ID=$STORE \\
    -DTEST_BILLER_EMAIL=$BILLER_EMAIL \\
    -DTEST_VIEWER_EMAIL=$VIEWER_EMAIL

    Flutter smoke test, on a runnable device (needs Xcode for macOS, or your
    Windows target):

  flutter test integration_test/sync_smoke_test.dart -d <device> \\
    --dart-define=SUPABASE_URL=$GATEWAY \\
    --dart-define=SUPABASE_ANON_KEY=$ANON \\
    --dart-define=POWERSYNC_URL=$POWERSYNC \\
    --dart-define=TEST_EMAIL=$EMAIL \\
    --dart-define=TEST_PASSWORD=$PW \\
    --dart-define=TEST_STORE_ID=$STORE
EOF

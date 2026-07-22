# Local backend — self-hosted Supabase-compatible + PowerSync

A throwaway, fully-local stack to develop and test sync **without any cloud
account**. The app's connector authenticates via Supabase and uploads via
Supabase REST, so this provides GoTrue (auth) + PostgREST (REST) behind a small
gateway, plus a PowerSync service and its Mongo storage.

> **Dev only.** All secrets here are public throwaways. Never use this config in
> production.

## Services
| Container | Image | Purpose | Host port |
|---|---|---|---|
| postgres | postgres:16 (`wal_level=logical`) | app DB + logical replication source | — |
| auth | supabase/gotrue:v2.193.1 | Supabase auth (JWT, HS256 shared secret) | — |
| rest | postgrest/postgrest:latest | Supabase REST (PostgREST) | — |
| gateway | nginx:alpine | routes `/auth/v1`→auth, `/rest/v1`→rest | **8000** |
| mongo (+mongo-init) | mongo:7 (`--replSet rs0`) | PowerSync bucket storage | — |
| powersync | journeyapps/powersync-service:latest | sync engine | **8080** |

`SUPABASE_URL=http://localhost:8000`, `POWERSYNC_URL=http://localhost:8080`.

## Run
```
./setup.sh          # up + apply migration + publication + test user + membership
# ... prints the --dart-define block for the smoke test ...
docker compose logs -f powersync   # watch replication
docker compose down -v             # stop and wipe
```
`setup.sh` is idempotent. It applies `../../supabase/migrations/0001_init.sql`,
creates the `powersync` publication (+ `replica identity full`), reloads the
PostgREST schema cache (needed after the migration adds tables), signs up
`pilot@example.com`, and inserts the `stores` + `store_users` membership row.

## What this stack has been used to verify (2026-07-22)
Run manually against this stack; see the session notes / `docs/DECISIONS.md`:
- **Migration** applies cleanly; the `ledger_type_sign_ck` / `ledger_type_ck`
  CHECK constraints accept valid rows and reject wrong-sign/zero/unknown-type.
- **RLS**: an authenticated store member can `INSERT`/`SELECT` (HTTP 201); a
  non-member insert is refused (HTTP 403, RLS violation). Ledgers expose only
  INSERT+SELECT policies.
- **PowerSync** connects to Postgres, snapshots + streams all tables, and
  **validates the GoTrue HS256 JWT** (`write-checkpoint2.json` → 200).
- **End-to-end round-trip through the backend**: a row inserted via Supabase
  REST (the client's upload path) is delivered by PowerSync `/sync/stream` to the
  authenticated client, **scoped to that user's `by_store` bucket** (sync rules +
  membership + JWT together).

## Known limitation
The **compiled Flutter client** round-trip (`integration_test/sync_smoke_test.dart`)
was **not** run on the scaffolding machine: a macOS Flutter build needs full Xcode
+ CocoaPods (only Command Line Tools were present). Run it from a machine with a
runnable device (the Windows target, or a Mac with Xcode) using the `--dart-define`
block that `setup.sh` prints.

## Config files
- `docker-compose.yml` — the stack.
- `db-init/*.sql` — roles + auth helpers, and the PowerSync storage DB (run once on
  first Postgres init).
- `gateway.conf` — nginx routing.
- `powersync/service.yaml` — replication + storage + `client_auth` (HS256 JWK).
- `powersync/sync_rules.yaml` — copy of the repo's sync rules.

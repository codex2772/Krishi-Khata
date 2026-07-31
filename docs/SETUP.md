# Setup — Phase 0

> These steps require **Flutter installed** (not present on the machine that
> scaffolded this repo). Nothing below has been executed yet.

## 1. Install toolchain
- Flutter SDK ≥ 3.24 (bundles Dart ≥ 3.4). Enable desktop: `flutter config --enable-windows-desktop`.
- On Windows, install the "Desktop development with C++" workload (Visual Studio).

## 2. Generate native runners (does NOT touch `lib/`)
The repo intentionally ships only the Dart/config layer. Generate the platform
folders in place:
```
flutter create . --platforms=windows,android --project-name krishi_khata
```

## 3. Resolve dependencies & run codegen
```
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # Drift *.g.dart
flutter gen-l10n                                            # AppLocalizations
```
> `flutter pub get` may nudge some version constraints in `pubspec.yaml` — that
> is expected; the versions there are best-effort.

## 4. Unit tests (pure logic — money / quantity / rounding / GST)
```
flutter test test/
```
These need no backend and should pass offline. They encode the money/quantity/
rounding invariants (CLAUDE.md §1–3).

## 5. Backend (Supabase + PowerSync)
1. Create a Supabase project. Run the schema:
   ```
   supabase db push          # or paste supabase/migrations/0001_init.sql in the SQL editor
   ```
2. Create a PowerSync instance connected to that Supabase Postgres. Paste
   `powersync/sync_rules.yaml` as the sync rules. Configure it to trust
   Supabase's JWKS so Supabase access tokens authenticate sync.
3. Provision a store + a user membership so RLS lets the user see data:
   ```sql
   insert into stores (id, name, gst_scheme) values ('<store-uuid>', 'Pilot Krishi Kendra', 'regular');
   insert into store_users (user_id, store_id, role) values ('<auth-user-uuid>', '<store-uuid>', 'owner');
   ```

## 6. Run the app
```
flutter run -d windows \
  --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=eyJ... \
  --dart-define=POWERSYNC_URL=https://xxxx.powersync.journeyapps.com
```
Without the `--dart-define`s the app still runs — fully offline, local-only, no sync.

## 7. Sync smoke test (needs a live backend + test user)
```
flutter test integration_test/sync_smoke_test.dart \
  --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=... \
  --dart-define=POWERSYNC_URL=... \
  --dart-define=TEST_EMAIL=... --dart-define=TEST_PASSWORD=... \
  --dart-define=TEST_STORE_ID=<store-uuid>
```
It inserts a row locally and asserts it reaches Postgres, then inserts one in
Postgres and asserts it reaches the device. Without the defines it **skips**.
This one needs a runnable device (Windows target, or a Mac with Xcode).

### 7b. Pure-Dart sync round-trip (no device, no Xcode, no Flutter)

Same round trip under `dart test`, with **no Flutter binding and no platform
runner** — so it runs on a bare Mac with only the Dart/Flutter SDK installed:

```
tools/local-backend/setup.sh          # brings the stack up, prints the creds

SUPABASE_URL=http://localhost:8000 \
SUPABASE_ANON_KEY=<anon jwt from setup.sh> \
POWERSYNC_URL=http://localhost:8080 \
TEST_EMAIL=pilot@example.com TEST_PASSWORD=password123 \
TEST_STORE_ID=11111111-1111-1111-1111-111111111111 \
dart test test_native/sync_round_trip_test.dart --reporter expanded
```

(`-DNAME=value` defines work instead of env vars. Without creds it **skips**.)

The native SQLite and the PowerSync core extension come from the `sqlite3` and
`powersync` packages' own **build hooks** (Dart native assets) — no
`sqlite3_flutter_libs`, and no Homebrew SQLite needed. `dart test` runs those
hooks automatically; you will see `Running build hooks...` on first run.

**Note the tests under `test_native/` are NOT part of `flutter test`.** Run them
explicitly with the path above; a bare `dart test` would try to load the Flutter
widget tests in `test/` and fail.

What this does and does not prove is spelled out in the file header and in
`docs/STATUS.md` §2a — in short: the SDK, the Drift↔PowerSync handshake and both
sync directions are proven; **Flutter plugin linking is not**, and still needs a
real Windows build.

## Local UI preview in a browser (no Windows / no PowerSync)

For a quick **UX-only** look at the screens on any machine (e.g. a Mac without the
native toolchain), run the app as a Flutter **web** target against a local
WebAssembly-SQLite DB with seeded demo data:

```
flutter run --release -d web-server --web-port=8080 -t lib/main_dev.dart
```
Then open **http://localhost:8080** in Chrome.

- Use **`--release`**. The debug web build's DDC module loader stalls before the
  app starts (hundreds of module scripts over the dev server); release compiles a
  single bundle that loads reliably.
- `lib/main_dev.dart`, `lib/dev/web_database.dart`, `lib/dev/demo_seed.dart` are
  **DEV-ONLY and gitignored** (they write fake demo data). They live only in the
  working tree — a fresh clone won't have them; recreate them to preview.
- The `web/` target and its `web/sqlite3.wasm` + `web/drift_worker.js` assets are
  committed (a real platform target). The WASM assets come from the drift release
  (`github.com/simolus3/drift/releases/latest/download/{sqlite3.wasm,drift_worker.js}`).
- This proves **nothing** about the Windows build or the PowerSync ⇄ Supabase
  sync — it is macOS/Chrome + a local WASM DB, rendering only. Thermal print and
  the barcode-wedge are native hardware; WhatsApp is a deep-link preview.

## Keeping the schema in three places consistent
When you add/rename a column you must edit **all three**:
1. `lib/data/local/tables/*.dart` (Drift typed layer)
2. `lib/data/sync/powersync_schema.dart` (local schema truth)
3. `supabase/migrations/*.sql` (server truth) + `powersync/sync_rules.yaml`

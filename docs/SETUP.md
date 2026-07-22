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

## Keeping the schema in three places consistent
When you add/rename a column you must edit **all three**:
1. `lib/data/local/tables/*.dart` (Drift typed layer)
2. `lib/data/sync/powersync_schema.dart` (local schema truth)
3. `supabase/migrations/*.sql` (server truth) + `powersync/sync_rules.yaml`

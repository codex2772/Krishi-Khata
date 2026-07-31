# Phase 0 — verification status & decisions to review

## Verification status (2026-07-22)
**Built & verified (actually ran):** Flutter 3.44.7 install, `pub get` (pinned
deps + committed `pubspec.lock`), `build_runner`, `gen-l10n`, `flutter analyze`
(0 issues), `flutter test` (31/31). Migration applies on Postgres; ledger CHECK
accepts/rejects correctly; ledgers have only INSERT+SELECT policies; the
append-only interceptor fires at runtime.

**Sync foundation — verified through a local self-hosted stack** (`tools/local-backend`,
Supabase-compatible GoTrue+PostgREST+gateway + PowerSync+Mongo): auth + RLS
(member insert 201 / non-member 403), PowerSync connects & replicates all tables
and **validates the GoTrue JWT**, and a REST-inserted row is delivered by
PowerSync `/sync/stream` to the authenticated client **scoped to its store
bucket** — the full upload→Postgres→replication→download path.

**NOT run: the compiled Flutter client round-trip** (`integration_test/sync_smoke_test.dart`).
The scaffolding Mac has only Command Line Tools (no Xcode/CocoaPods), so a macOS
Flutter build can't run, and the app isn't web-configured. The client-side
Drift↔PowerSync glue is verified by compile + analyze + the runtime interceptor
test, but not yet by a live device round-trip. Run it from the Windows target (or
a Mac with Xcode) using the `--dart-define` block `tools/local-backend/setup.sh`
prints. **This is the one piece still to confirm on real hardware.**

---

# Decisions that need your review

Things the plan/skeleton forced a call on. Flagged so you can confirm or redirect.

## 1. Schema truth lives in PowerSync + Postgres, not Drift migrations
You asked for "Drift schema … include migrations." Under PowerSync, the local
SQLite tables are **created and owned by PowerSync** (they are views backed by
its data store). So Drift is the *typed query layer*, and its migrations are an
intentional **no-op** (`lib/data/local/database.dart`). The real schema sources
of truth are `powersync_schema.dart` (local) and `supabase/migrations/*.sql`
(server). **Implication:** schema changes are a 3-file edit, done by hand (see
docs/SETUP.md), not a Drift migration. If you'd rather Drift own migrations,
we'd have to drop PowerSync's managed schema — not recommended.

## 2. Ledger amounts are stored *signed* — **CONFIRMED 2026-07-31**
`ledger_entries.amount_paise` is positive for debits (credit sale / opening) and
negative for credits (payments), so outstanding = `Σ amount_paise` — one clean
sum. `type` is kept for reporting/labels. Alternative was magnitude + type with
a `CASE` in every query; signed is simpler and less error-prone.

**Resolved:** `type='opening'` is a **positive (debit-signed)** entry — an
opening balance is money the farmer already owes the shop, so it carries the
same sign as a credit sale (CLAUDE.md §5). This is what the code and tests
already assume; `test/khata_service_test.dart` asserts outstanding is derived
across `opening` + `debit` + `credit` and that no balance column exists. A shop
opening *in credit* (rare — the shop owes the farmer) is representable as a
negative `opening` amount; no schema change needed.

## 3. Immutability is enforced in the database, not just in code
`ledger_entries` and `stock_movements` get **only INSERT + SELECT** RLS policies
in Postgres — no UPDATE/DELETE policy means those operations are denied for app
users. This is stronger than a code convention. Note: the Supabase `service_role`
key bypasses RLS, so keep it server-side only.

## 4. No app-managed "dirty/sync" columns
The invariant said "sync metadata columns from day one." PowerSync owns the
upload queue (`ps_crud`) internally; adding our own dirty flags would duplicate
and fight it. So the app-level sync metadata is just `created_at` / `updated_at`.
Flagging because it's a literal deviation from the wording, done for correctness.

## 5. GST scheme is a config flag — **RESOLVED: composition for the pilot**
`stores.gst_scheme` (+ `settings`) supports both **regular** (tax invoice,
CGST/SGST) and **composition** (bill of supply, no GST line). The pilot runs
**composition**, which is the seeded default and the scheme the billing tests
cover. The regular branch exists in `bill_math.dart` and is exercised by one
test, but has no production use yet.

As of 2026-07-31 this is switchable at runtime from **Settings → Billing** — it
was previously a config row with no UI to change it.

## 6. Timestamps: `timestamptz` in Postgres, ISO-8601 text on device
PowerSync maps between them. Dates that are business data (mfg/expiry, sale_date)
are plain text (`YYYY-MM-DD`) because they're calendar dates, not instants.

## 7. Money rounding rule chosen: half away from zero
Documented once in `lib/core/money/rounding.dart` and used everywhere (lines,
GST, CGST/SGST split, bill round-off).

**GST-inclusive pricing: DEFERRED 2026-07-31.** GST is tax-**exclusive** in the
computation. This is moot for the pilot: it runs the **composition** scheme, so
the Bill of Supply shows no GST line at all and there is nothing for
inclusive-vs-exclusive to change — `test/bill_of_supply_render_test.dart`
asserts no GST/CGST/SGST token appears anywhere in the rendered bill or the
ESC/POS bytes. The question becomes real only when the **regular** (Tax Invoice)
scheme ships for a dealer who prices MRP-inclusive. Revisit then; the branch
already exists in `bill_math.dart` and is switchable from Settings, so adding an
inclusive path is a change to that branch, not to the schema.

## 8. Versions in `pubspec.yaml` are best-effort — **RESOLVED**
Now resolved and pinned with `pubspec.lock` committed: drift 2.34.2,
drift_sqlite_async 0.3.1, sqlite3 3.5.0, sqlite_async 0.14.3,
sqlite3_flutter_libs 0.6.0+eol, powersync 2.3.1. Bump those deliberately and
together. Later additions (url_launcher 6.3.2, win32 5.15.0, ffi 2.2.0) resolved
without moving any of the six.

## 9. Sync starts on sign-in, and the sign-in gate is dismissible
**Decided 2026-07-31.** PowerSync's connector authenticates from the Supabase
session, so `connect()` before sign-in leaves sync permanently idle. That rule
now lives in `SessionController.signIn` (`lib/core/auth/session_controller.dart`)
rather than in `main()`, which is what makes it testable —
`test/session_controller_test.dart` asserts `connect()` fires on success and not
on failure.

The gate itself has a **"Continue offline"** escape, and it never appears at all
when no backend is configured. This is deliberate: the local DB is the source of
truth (CLAUDE.md architecture map), so a shop with a dead connection, an expired
password or no account must still be able to bill. Making sync a precondition
for using the app would quietly convert an offline-first product into an online
one. Trade-off accepted: a shopkeeper can run for weeks without signing in and
therefore without cloud backup — the Settings → Sync section states the current
state plainly so it is visible rather than silent.

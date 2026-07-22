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

## 2. Ledger amounts are stored *signed*
`ledger_entries.amount_paise` is positive for debits (credit sale / opening) and
negative for credits (payments), so outstanding = `Σ amount_paise` — one clean
sum. `type` is kept for reporting/labels. Alternative was magnitude + type with
a `CASE` in every query; signed is simpler and less error-prone. Confirm you're
happy treating `type='opening'` as a positive (debit-sign) entry (CLAUDE.md §5).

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

## 5. GST scheme (open item from the plan) is a config flag, unresolved
`stores.gst_scheme` (+ `settings`) supports both **regular** (tax invoice,
CGST/SGST) and **composition** (bill of supply, no GST line). Phase 0 doesn't
force a choice, but **Phase 1 billing needs your answer** on whether the pilot
shops need both or one.

## 6. Timestamps: `timestamptz` in Postgres, ISO-8601 text on device
PowerSync maps between them. Dates that are business data (mfg/expiry, sale_date)
are plain text (`YYYY-MM-DD`) because they're calendar dates, not instants.

## 7. Money rounding rule chosen: half away from zero
Documented once in `lib/core/money/rounding.dart` and used everywhere (lines,
GST, CGST/SGST split, bill round-off). GST is tax-**exclusive** by default. If
your pilot shops price MRP-inclusive of GST, we need an inclusive path too —
confirm.

## 8. Versions in `pubspec.yaml` are best-effort
Pinned from memory, not resolved (`flutter pub get` was not run here). Expect the
resolver to adjust a few. `drift_sqlite_async` + `powersync` + `drift` must land
on mutually compatible versions — verify at first `pub get`.

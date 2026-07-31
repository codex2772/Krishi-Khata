# Krishi Khata — Status Report

**Date:** 2026-07-31
**Branch inspected:** `feat/ui-design-system` @ `fc0ef4e` (working tree clean)

> **Superseded in part by `feat/licences-writeoff` (2026-07-31).** Two legal exposures
> closed: licence tracking (CRUD over the previously-dead `licenses` table, escalating
> 60/30/7/expired alerts on the dashboard, a billing warning when a pesticide goes out
> on a lapsed licence) and stock write-off (append-only negative movement, appears in the
> FCO register as an issue, `closing == derived on-hand` still holds). See
> `docs/DECISIONS.md` §20-21. Test count 201 → 221.
> **§2 unchanged: still 0% device-verified on Windows.**
>
> **Superseded in part by `feat/aging-collections` (2026-07-31).** Khata now shows how
> OLD a debt is, not just how big: 0-30/31-60/61-90/90+ buckets derived by a pure FIFO
> allocation (`khata/domain/aging.dart`), a "call these today" collections list with
> one-tap call/WhatsApp, promise-to-pay follow-up state in its own table, an aging
> summary report with CSV export, and overdue + past-90 on the dashboard. The allocation
> rule is documented in `docs/DECISIONS.md` §18 because shopkeepers are shown these
> numbers and must be able to reason about them. Test count 168 → 201.
> **§2 unchanged: still 0% device-verified on Windows.**
>
> **Superseded in part by `feat/supplier-ledger` (2026-07-31).** The payables side now
> exists: supplier master CRUD, suppliers attached to stock-in, purchases on credit
> writing a THIRD append-only ledger (`supplier_ledger_entries`), supplier statements,
> payments out, and "I owe" beside "owed to me" on the dashboard. Parallel table rather
> than a party dimension on `ledger_entries` — see `docs/DECISIONS.md` §17 for why, and
> for the silent-contamination bug that choice makes unreachable. Test count 155 → 168.
> **§2 unchanged: still 0% device-verified on Windows.**
>
> **Superseded in part by `feat/restore` (2026-07-31).** Backup was previously
> write-only — a backup with no restore path is unverified by construction. There is now
> a Restore screen in Settings, snapshot validation, a pre-restore safety copy, and a
> full round-trip test (seed → back up → destroy → restore → ledgers match exactly).
> Restore is **offline-only and enforced in code**; see `docs/DECISIONS.md` §15 for the
> sync failure mode that rule avoids and §16 for why the swap is staged to startup.
> Test count 142 → 155. **§2 unchanged: still 0% device-verified on Windows.**
>
> **Superseded in part by `feat/dashboard-reports-backup` (2026-07-31).** That branch
> builds the missing MVP scope this report scored at 0–5%: the **dashboard** (now home),
> all four **reports** (day book, outstanding summary, near-expiry, and the FCO stock
> register — §1.5's "not one line written"), **local backup** (MVP bullet 6), and a real
> **nav shell** replacing the Inventory app-bar icons. Test count 94 → 141.
> **§2 is still unchanged: nothing compiled or run on Windows, still 0% device-verified.**
>
> **Superseded in part by `feat/wire-up-gaps` (2026-07-31).** That branch closes the
> "looks finished but isn't wired" gaps this report identified: the app now calls
> `connect()` after a real sign-in (gates 3 + 4), a sign-in screen exists, WhatsApp
> share/reminder launch the deep-link for real (gate 8), print has a real Windows
> transport (gate 7 — **written but never executed on hardware**), and a Settings
> screen hosts the language toggle (gate 6). Test count 73 → 94.
> **§2 is unchanged: still nothing compiled or run on Windows, still 0% device-verified.**
> Everything below describes the state *before* that branch.
**Evidence base:** repo file tree, `docs/PLAN.md`, `docs/DECISIONS.md`, `docs/SETUP.md`,
`CLAUDE.md`, `git log --all`, and a live run of `flutter analyze` + `flutter test` on this
machine (2026-07-31).

**Toolchain results (actually run today):**

| Command | Result |
|---|---|
| `flutter analyze` | **No issues found!** (9.3s) |
| `flutter test` | **73/73 passed** (25s) |
| `flutter build windows` | **never run** — no `windows/` directory exists |
| `flutter test integration_test/sync_smoke_test.dart` | **never run** — skips without creds |

> Note: `flutter test` counts include widget tests running under the headless Flutter test
> binding on macOS. That is not the target platform and not a device run. See §2.

---

## 1. Module-by-module (PLAN.md §3 MVP scope)

### 1.1 Products + batches + stock-in — **75%**

**What exists**
- Data: `lib/features/inventory/data/product_repository.dart` (137L),
  `stock_service.dart` (258L — writes `purchases`, `purchase_items`, `product_batches`,
  `stock_movements` in one transaction).
- UI: `inventory_screen.dart` (255L, derived-stock list + search + barcode keyboard-wedge),
  `product_form_screen.dart` (381L), `stock_in_screen.dart` (321L, staged multi-line entry
  with near-expiry badges), `opening_stock_screen.dart` (155L).
- Schema: `products`, `product_batches`, `suppliers`, `licenses`, `purchases`,
  `purchase_items` present in **all three** sources of truth (Drift tables, PowerSync
  `schema`, `supabase/migrations/0001_init.sql`).

**Test coverage — 7 tests**
- `inventory_test.dart` (4): derived stock across `purchase_in` + `adjustment`; whole-pack
  AND loose-kg reconciliation with no drift; append-only guard rejects UPDATE/DELETE on
  `stock_movements`; asserts **no mutable stock/qty column exists** on masters.
- `inventory_screen_test.dart` (3): renders derived stock + filters by search; barcode-wedge
  submit opens the matching product; stock-in flow updates derived stock on the list.

**Missing for MVP-done**
- **No supplier master UI** — the `suppliers` table exists but no screen writes it; stock-in
  does not attach a supplier.
- **No licence UI** — `licenses` table exists, zero feature code touches it (PLAN §3 says
  "capture license fields"; the fields are not capturable).
- **Reorder level is stored but never surfaced** — `fieldReorderLevel` exists in the ARB and
  the column exists; nothing computes or shows a low-stock state.
- **Near-expiry is a badge on the stock-in staging list only** (`stock_in_screen.dart:311`,
  ≤120 days) — not shown on Inventory, not a list, not a report.

---

### 1.2 Billing — composition BoS + subsidised PoS capture — **70%**

**What exists**
- Domain: `bill_math.dart`, `billing.dart` — paise-integer totals, bp GST, round-off.
- Data: `billing_service.dart` (341L), `batch_repository.dart`, `customer_repository.dart`.
- Output: `bill_of_supply.dart` (renderer), `escpos.dart` (ESC/POS byte encoder),
  `whatsapp_share.dart` (wa.me deep-link builder).
- UI: `billing_screen.dart` (737L — keyboard-driven entry), `bill_of_supply_view.dart`
  (266L), `subsidized_capture_screen.dart` (267L).
- Offline-safe invoice numbers: `lib/core/ids/invoice_number_service.dart`.

**Test coverage — 21 tests**
- `billing_service_test.dart` (9): cash sale writes stock-out + **no** ledger entry, GST zero;
  credit sale writes a signed debit equal to payable; split sale debits only the remainder;
  subsidised PoS capture writes stock + ledger **without** a BoS; cash PoS stores
  `pos_txn_id` with no khata debit; append-only guard still rejects UPDATE/DELETE after a
  sale; invoice numbers unique + follow `<prefix>-<device>-<seq>`; **PoS captures do not
  consume BoS numbers and the series stays gap-free**; credit/split without a customer is
  rejected.
- `bill_math_test.dart` (4): composition charges no GST; whole-rupee round-off invariant;
  multi-line exactness; regular-scheme branch adds GST on top.
- `bill_of_supply_render_test.dart` (5): composition doc contains **no** GST/CGST/SGST token
  anywhere; ESC/POS bytes likewise GST-free; balance shows only when partly on credit;
  WhatsApp share is a pre-filled `wa.me` link; regular scheme renders a Tax Invoice title.
- `billing_screen_test.dart` (2), `subsidized_capture_test.dart` (1): widget-level scan → cash
  sale, credit sale → signed debit, PoS capture → stock-out + `pos_txn_id`.

**Missing for MVP-done**
- **Printing does not print.** `bill_of_supply_view.dart:58-63` encodes the ESC/POS bytes and
  then shows a **snackbar with the byte count**. There is no USB/serial/Windows-print
  transport, and no printing package in `pubspec.yaml`. PLAN §1 lists "print template" as
  the only MVP work — the template exists, the transport does not.
- **WhatsApp share does not open WhatsApp.** `_share()` shows a dialog containing the URL
  plus a copy-to-clipboard button (`bill_of_supply_view.dart:142-176`). There is no
  `url_launcher` dependency. This is copy-paste, not the "tap to send" in PLAN §1.
- Regular/tax-invoice (CGST/SGST) scheme is a **code path with 1 test and no UI** to select
  it; `gst_scheme` is config-only with no Settings screen to change it.

---

### 1.3 Khata — ledger / statements / payments / reminders — **80%**

**What exists**
- Data: `khata_repository.dart`, `ledger_repository.dart` (182L), `payment_service.dart`.
- UI: `khata_list_screen.dart` (233L), `customer_statement_screen.dart` (379L),
  `record_payment_screen.dart` (222L), `opening_balance_screen.dart` (189L, bulk),
  `customer_form_screen.dart` (124L).
- Derived balances in `lib/data/local/queries/balances.dart`.

**Test coverage — 10 tests**
- `khata_service_test.dart` (7): outstanding + running balance derived across
  opening/debit/credit; **asserts no stored balance column exists on `customers`**; a payment
  writes a signed credit and reduces outstanding exactly; a billing credit sale appears in the
  statement; append-only guard rejects UPDATE/DELETE on `ledger_entries`; **a reversing entry
  corrects a mistaken charge without mutating history**; bulk opening balances create
  customers + opening entries atomically.
- `customer_statement_test.dart` (2): running balance renders and recording a payment updates
  it; reversing a charge from the statement corrects it via a new entry.
- `khata_list_test.dart` (1): customers sorted by outstanding (highest first) with a total.

This is the most complete and best-tested module, and it honours CLAUDE.md §4/§5/§6 in ways
the tests actively police.

**Missing for MVP-done**
- **Reminder is not one-tap.** `customer_statement_screen.dart:125,151` builds the `wa.me`
  URI and copies the message to the clipboard — same limitation as billing. PLAN §3 calls
  "one-tap WhatsApp reminder" part of the crown jewel.
- `reminder_template` config key is declared in `config_keys.dart:23` — no Settings UI to edit it.

---

### 1.4 Dashboard — **0%**

**What exists:** the string `navDashboard` in `app_en.arb`/`app_hi.arb` and its generated
getters. **That is all.** There is no `lib/features/dashboard/` directory, no screen, no route,
no query.

**Missing:** everything — today's sales cash vs credit, total udhaar outstanding, low-stock
alerts, near-expiry alerts. The underlying ledgers make each of these a `SUM`, so the cost is
UI plus 4 queries, but none of it is written.

---

### 1.5 Reports — day book, outstanding, near-expiry, FCO stock register — **5%**

**What exists:** the string `navReports` in the ARBs. No `lib/features/reports/`, no export
code, no CSV/PDF writer. The only report-shaped surface anywhere is the outstanding **total**
on the khata list.

**Missing:** all four reports and any export path. The FCO stock register is the single
strongest differentiator named in PLAN §3 ("a genuine reason to pick this over Khatabook") and
**not one line of it is written**, despite `stock_movements` already holding every receipt and
issue it needs.

---

### 1.6 Offline-first + sync + auto-backup — **40%**

**What exists**
- `lib/data/sync/powersync_schema.dart` (206L) — 14 tables.
- `lib/data/sync/connector.dart` (72L) — Supabase backend connector.
- `lib/data/sync/powersync_service.dart` (61L) — `initialize()` / `connect()` /
  `disconnect()` / `disconnectAndClear()`; Drift wraps the PowerSync connection via
  `SqliteAsyncDriftConnection(...).interceptWith(AppendOnlyGuard())`.
- `supabase/migrations/0001_init.sql` — 15 tables, RLS on `store_id` via `store_users`;
  ledgers have INSERT+SELECT policies only.
- `powersync/sync_rules.yaml`, plus a full self-hosted harness in `tools/local-backend/`
  (docker-compose, GoTrue + PostgREST + gateway + PowerSync + Mongo).
- Offline-first genuinely works **without** a backend: `main.dart:40-43` falls back to plain
  local SQLite when `Env.isConfigured` is false, and every module runs on local Drift.

**Test coverage — 6 tests + 1 that never runs**
- `append_only_guard_test.dart` (5): the statement classifier blocks UPDATE/DELETE on the two
  ledgers, allows INSERT/SELECT, allows UPDATE/DELETE elsewhere, and does not fire on
  lookalike table names.
- `append_only_guard_db_test.dart` (1): the guard rejects UPDATE/DELETE **at the executor**,
  at runtime — not just as a string check.
- `integration_test/sync_smoke_test.dart` (1): up + down round-trip. **Calls
  `markTestSkipped` and returns whenever creds are absent — it has never executed.**

**Missing for MVP-done — and this is the biggest gap in the report**
- **The shipping app never starts syncing.** `main.dart:37-39` calls
  `PowerSyncService.initialize()` and stops. `connect()` is called from exactly one place in
  the entire repo: the integration test (`sync_smoke_test.dart:85`). Grep confirms no other
  caller.
- **There is no sign-in screen.** `AuthService` (`lib/core/auth/auth_service.dart`) is
  referenced only by that same integration test. Without a session the connector returns null
  credentials and sync stays idle by design — so even if `connect()` were called, there is no
  way for a user to authenticate.
- **Auto-backup: 0%.** No file in `lib/` mentions backup, export, or restore. PLAN §3 lists
  "auto-backup" as MVP; the argument has been that managed Postgres provides it, but nothing
  in the repo implements or verifies it, and it does not exist for a shop running offline-only.
- The Drift↔PowerSync runtime handshake is **unproven** (see §2/§3).

---

### 1.7 Hindi / English i18n — **70%**

**What exists**
- `lib/l10n/app_en.arb` and `app_hi.arb`, **166 keys each** — full parity, both committed.
  Generated delegates are gitignored and rebuilt by `gen-l10n`.
- `MaterialApp` wires `localizationsDelegates` + `supportedLocales` (`app.dart:66-67`).
- Noto Sans + Noto Sans Devanagari (4 weights each) **committed** to `assets/fonts/` and
  declared in `pubspec.yaml:61-79`.

**Test coverage — 4 tests** (`hindi_theme_smoke_test.dart`): Inventory, Khata list, Customer
statement + Record payment, and Billing each render under `hi` **without clipping/overflow**.
These are real renders of Devanagari through the bundled font.

**Missing for MVP-done**
- **No language toggle.** PLAN §3 item 6 names a "Hindi/English toggle" explicitly. `app.dart`
  sets **no `locale:`** — the only locale reference in all of `lib/` is `supportedLocales`.
  The app follows the OS locale and cannot be switched in-app. On a Windows laptop set to
  English, a Hindi-preferring shopkeeper cannot reach Hindi at all.
- The `language` config key (`config_keys.dart:20`) is declared and **never read**.
- **No Settings screen** to host the toggle (or `gst_scheme`, invoice prefix, or reminder
  template).
- **1 hardcoded UI string** — `const Text('packs')` at `stock_in_screen.dart:191`, a direct
  CLAUDE.md §9 violation. (The other 4 raw `Text('...')` hits are interpolations of localised
  values or dev-only code.)

---

### 1.8 UI / design system — **75%**

**What exists** (all on the unmerged `feat/ui-design-system` branch)
- `lib/ui/theme/`: `app_theme.dart` (289L, light + dark), `app_colors.dart`,
  `app_typography.dart`, `app_dimens.dart`, `khata_colors.dart` (162L — a `ThemeExtension`
  carrying semantic khata/near-expiry/overdue colours with `lerp` + `copyWith`).
- `lib/ui/widgets/`: `amount_text.dart`, `grid.dart`, `key_hint.dart`, `status_pill.dart`.
- Applied across all 10 existing screens (see the branch diffstat in §4).

**Test coverage — 4 tests**, shared with i18n above: the Hindi smoke tests are also the theme
tests (they assert no overflow under the real theme + real font).

**Missing for MVP-done**
- **No navigation shell.** `home:` is `InventoryScreen` (`app.dart:73`), and navigation is 5
  `IconButton`s in the Inventory app bar (`inventory_screen.dart:68-92`). The ARB already has
  `navDashboard` / `navReports`, implying a nav shell that does not exist.
- Dark theme is built but unreachable — `themeMode: ThemeMode.light` is hardcoded
  (`app.dart:72`).
- Dashboard and Reports don't exist, so the system is unproven on the two most
  data-dense screens.
- **Never seen at Windows DPI on a real laptop** — every visual judgement so far comes from
  the macOS test binding and a Chrome preview.

---

### Module summary

| Module | % | Tests | Biggest gap |
|---|---:|---:|---|
| Products + batches + stock-in | 75% | 7 | no supplier/licence UI; reorder + near-expiry not surfaced |
| Billing (BoS + PoS capture) | 70% | 21 | print doesn't print; share doesn't launch |
| Khata (ledger/statement/payments/reminders) | 80% | 10 | reminder is clipboard, not one-tap |
| Dashboard | 0% | 0 | does not exist |
| Reports (day book/outstanding/expiry/FCO) | 5% | 0 | does not exist — incl. the FCO differentiator |
| Offline-first + sync + backup | 40% | 6 (+1 never run) | app never calls `connect()`; no sign-in; no backup |
| Hindi / English i18n | 70% | 4 | no language toggle; `locale:` never set |
| UI / design system | 75% | 4 (same as i18n) | no nav shell; never seen on Windows |

Total distinct tests: **73**, all passing.

---

## 2. Two completion numbers

### Built & unit/widget-tested: **~55%**

MVP-weighted across the eight modules (core loop weighted heavier than i18n/UI polish). The
weighting is a judgement call; the module percentages above are the defensible part. What this
number does mean: 73 tests pass, `flutter analyze` is clean, the money/quantity/rounding/GST
core is genuinely exercised, and the two append-only invariants are enforced *and tested at the
executor*, not merely documented.

What it does **not** mean: two of the six MVP bullets (dashboard, reports) are at zero, and two
more (print, share) terminate in a snackbar and a clipboard.

### Verified running on a real target device: **0%**

Stated plainly, with no rounding:

- **Nothing in this project has ever been compiled as a Windows binary.** There is no
  `windows/` directory. There is no `android/`, `ios/`, `linux/`, or `macos/` either.
  `flutter create . --platforms=windows,android` — step 2 of `docs/SETUP.md` — has not been
  run. `flutter build windows` has therefore never been attempted, let alone succeeded.
- **The only evidence the app "runs" is:** (a) `flutter test` widget renders under the headless
  test binding on macOS, (b) a Chrome preview driven by `lib/main_dev.dart` +
  `lib/dev/web_database.dart` — **both of which are gitignored and not in the repo** (see §4) —
  and (c) the pure-Dart PowerSync round-trip below. None of the three is a Flutter app on the
  target platform.

So: a shopkeeper's Windows laptop has never run one line of this code. Treat every screenshot,
every layout judgement, and every "it works" as *unverified on target* until §3 gate 1 closes.

### 2a. Drift↔PowerSync handshake: **PROVEN (2026-07-31), outside Flutter**

This was previously listed as unproven. It is now proven — but only in a way that must be
stated precisely, because it does **not** close the Windows gate.

`test_native/sync_round_trip_test.dart` runs under **`dart test`** with no Flutter binding, no
platform runner and no Xcode. It was run against the local self-hosted stack
(`tools/local-backend`). Verbatim output:

```
$ dart test test_native/sync_round_trip_test.dart --reporter expanded
Running build hooks...
00:00 +0: Drift ⇄ PowerSync ⇄ Postgres (setUpAll)
[PowerSync] INFO: Starting Rust sync iteration
[PowerSync] FINE: Credentials: PowerSyncCredentials<endpoint: http://localhost:8080 …>
[PowerSync] FINE: Validated and applied checkpoint
00:01 +0: … the PowerSync core extension is loaded into SQLite
  powersync core extension: 0.4.13/670c312e
00:01 +1: … UP: a Drift write reaches Postgres through the CRUD queue
  up → postgres: roundtrip-up-b950dfad-4d39-4b83-ac59-45b37ad8e84f
00:01 +2: … DOWN: a Postgres write is replicated back into Drift
[PowerSync] INFO: Could not apply checkpoint due to local data. Will retry at completed upload…
[PowerSync] FINE: Validated and applied checkpoint
00:02 +2: … postgres → down: roundtrip-down-732520e5-69f7-44d2-827a-f1c60f544366
00:02 +3: … the append-only guard still fires on the PowerSync connection
00:02 +4: All tests passed!
```

Confirmed independently in Postgres:

```
$ docker exec -i kk-local-postgres-1 psql -U postgres -d postgres \
    -c "select id, name from customers where name like 'roundtrip-%';"
 732520e5-69f7-44d2-827a-f1c60f544366 | roundtrip-down-732520e5-…
 b950dfad-4d39-4b83-ac59-45b37ad8e84f | roundtrip-up-b950dfad-…
```

**What this proves**

- The compiled PowerSync SDK opens a real database and loads its **Rust core extension**
  (`powersync_rs_version()` → `0.4.13/670c312e`) into SQLite **3.53.3**.
- `SqliteAsyncDriftConnection(powerSync).interceptWith(AppendOnlyGuard())` — the exact
  construction `PowerSyncService` uses — works against a real `PowerSyncDatabase`. The
  "PowerSync owns the connection, Drift borrows it" claim in the CLAUDE.md architecture map is
  no longer a claim.
- The app's real `powersync_schema.dart` (14 tables) is accepted by the SDK.
- **UP:** a write made through Drift into PowerSync's managed views is queued in `ps_crud`,
  drained by the app's own `uploadCrudBatch`, and lands in Postgres.
- **DOWN:** a row inserted directly in Postgres is replicated and delivered over the
  authenticated `/sync/stream`, scoped to this user's store bucket, and reads back through
  Drift.
- The append-only guard fires on the **real PowerSync executor**, not just on plain SQLite —
  so ledger immutability (CLAUDE.md §4) holds on the production connection type.

**What this does NOT prove — and why gate 1 stays open**

- **Plugin linking is a different mechanism entirely.** Under `dart test` the native libraries
  come from the `sqlite3` and `powersync` packages' own **Dart build hooks** (native assets):
  `sqlite3` 3.5.0 bundles SQLite itself, and `powersync` 2.3.1 downloads the core extension and
  registers it as a `CodeAsset`. A real Flutter app does **not** use that path — it links
  `sqlite3_flutter_libs` / `powersync_flutter_libs` as platform plugins through the Windows
  CMake build. **That linking is still completely unverified**, and it is exactly where a
  Windows build is most likely to break.
- **No Flutter engine, no window, no widgets.** Nothing about UI, DPI, fonts, layout, or the
  design system is touched.
- **The app's startup path is not exercised.** `main.dart`, `path_provider`,
  `Supabase.initialize`, `PowerSyncService`, and the sign-in gate are all untouched.
- **`SupabaseConnector` itself is not under test.** It needs `supabase_flutter`, which cannot
  load outside Flutter. To keep the proof honest rather than parallel, the CRUD drain loop was
  extracted into `lib/data/sync/crud_uploader.dart` (Flutter-free), so the test drives the
  **same `uploadCrudBatch` production uses**; only the transport differs (raw HTTP against
  GoTrue + PostgREST instead of the Supabase client). The Supabase transport wrapper — roughly
  30 lines — remains unexecuted.
- **macOS ARM only.** Windows native assets have not been built.

Net effect on the risk register: the "does the sync architecture actually work?" question is
answered yes. The "does it build and link on Windows?" question is untouched.

### 2b. OPEN BUG — the FCO register disagrees with itself on web vs native

Found 2026-07-31 while verifying the web preview after the FFI fix. **Unresolved.**

The FCO register's opening/receipts split is correct on native and wrong in the browser
preview, for the same data:

| Window | Native (`flutter test`) | Browser preview (dart2js + WASM SQLite) |
|---|---|---|
| `2020-01-01 → 2026-07-31` | opening 0, **receipts 3000 kg** | **opening 3000 kg**, receipts 0 |
| `2026-07-01 → 2026-07-31` | 1 row, opening 3000 kg | **"Nothing in this period"** |

A purchase dated `2026-06-20` must be a *receipt* in a window starting 2020 and an *opening
balance* in a July window. Native does exactly that — pinned by
`test/reports_test.dart` → "a purchase inside a wide window is a receipt, not an opening
balance". The browser inverts it.

What was ruled out: it is **not** stale JS (the served bundle was confirmed to contain the new
SQL, and there is no service worker or cache on the origin), and **not** stale seed data (the
persisted `krishi_dev` IndexedDB was deleted and the app re-seeded — the behaviour survived).
Rewriting the query from numbered (`?1`) to positional (`?`) parameters **did not change it**,
so the earlier hypothesis about parameter binding is unconfirmed and should not be repeated.

Why it is not blocking, but must not be forgotten:
- The **shipping target is Windows/native**, where the behaviour is correct and tested. The
  browser preview is gitignored, dev-only scaffolding (`lib/main_dev.dart`, `lib/dev/`).
- The closing balance is right in both (`closing == derived stock`), so nothing about stock
  correctness is in question — only how the period is split into opening vs receipts.

Why it still matters: the same query text runs on both, so *something* about date comparison
or parameter handling differs between Drift's native and WASM backends. Until that is
understood, treat any browser-preview report figure as indicative only, and do not use the
preview to sign off report correctness. Next step when picked up: log the bound parameters and
the raw `movement_date` values from inside the WASM build rather than reasoning from the UI.

---

## 3. Gates still open

| # | Gate | Status | Notes |
|---|---|---|---|
| 1 | **Windows compile-and-boot** | **OPEN — never attempted** | No `windows/` dir. Needs `flutter create . --platforms=windows,android`. First real risk of native-toolchain and `sqlite3_flutter_libs` surprises. Blocks gates 2, 8, 9. |
| 2 | **PowerSync client-SDK round-trip** | **CLOSED for the SDK (2026-07-31), OPEN for Flutter linking** | `test_native/sync_round_trip_test.dart` proves the compiled SDK, the Drift↔PowerSync handshake and both sync directions under `dart test` — see §2a for the output and the precise limits. What remains is `sqlite3_flutter_libs` / `powersync_flutter_libs` **plugin linking in a Flutter build**, which is part of gate 1. |
| 3 | **App never calls `connect()`** | **OPEN — new finding** | `main.dart` calls `initialize()` only. `connect()` has exactly one caller in the repo: the integration test. Even on a working Windows build, the app will not sync. |
| 4 | **No sign-in UI** | **OPEN — new finding** | `AuthService` is used only by the integration test. Without a Supabase session the connector yields null credentials and sync stays idle by design. No screen exists to produce one. |
| 5 | **Noto font bundling** | **CLOSED** | All 8 TTFs are present *and* `git ls-files`-tracked (~3.5 MB), declared in `pubspec.yaml`, and exercised by 4 Hindi render tests. `assets/fonts/README.md` still says the binaries are missing — **stale, should be updated.** |
| 6 | **Language toggle UI** | **OPEN** | No `locale:` on `MaterialApp`; `language` config key unread; no Settings screen. i18n plumbing is done, user-facing switching is not. |
| 7 | **Print transport** | **OPEN** | ESC/POS bytes are generated then discarded into a snackbar. No printing package, no USB/serial/Windows-print path. |
| 8 | **WhatsApp launch** | **OPEN** | `wa.me` URI built, then shown in a dialog + clipboard. No `url_launcher`. Affects both bill share and khata reminders. |
| 9 | **Auto-backup** | **OPEN — not started** | Zero code. MVP bullet 6. |
| 10 | **Dashboard + Reports** | **OPEN — not started** | MVP bullets 4 and 5. |
| 11 | **All work unpushed** | **OPEN** | `origin/main` is still at `Initial commit`. See §4. |
| 12 | **GST-inclusive pricing** | **OPEN — question to you** | `docs/DECISIONS.md` §7: GST is tax-*exclusive*. If pilot shops price MRP-inclusive, an inclusive path is needed. Unanswered. Low urgency while the pilot is composition-scheme. |
| 13 | **Signed-ledger convention** | **OPEN — confirmation only** | `docs/DECISIONS.md` §2 asks you to confirm `type='opening'` is stored as a positive (debit-sign) entry. Code and tests already assume yes. |

Closed since `docs/DECISIONS.md` was written: GST scheme resolved to **composition** (both
branches implemented, composition is the tested default); `pubspec.yaml` versions resolved and
`pubspec.lock` committed (§8 of DECISIONS is stale); fonts bundled.

---

## 4. Git state

**Topology — a single linear chain, no merges, no divergence:**

```
467ab52  Initial commit                       ← origin/main, origin/HEAD
  ↓
baab067  feat(inventory): products + inventory slice          ← feat/products-inventory
  ↓
0a2c794  feat(billing): composition BoS + subsidised PoS
  ↓
f946aab  fix(billing): PoS captures must not consume BoS numbers ← feat/billing-composition
  ↓
56ff0a8  feat(khata): ledger, statements, payments, opening balances, reminders
  ↓
0c285b6  chore: add web target for local UI preview           ← main, feat/khata
  ↓
8f38f68  feat(ui): design system + presentation pass
  ↓
6674600  feat(ui): bundle Noto Sans + Noto Sans Devanagari
  ↓
fc0ef4e  feat(ui): match the data-grid register               ← HEAD, feat/ui-design-system
```

**Merged into `main`:** `feat/products-inventory`, `feat/billing-composition`, `feat/khata`
(all are ancestors of `main` — they are position markers on a linear history, not merge
commits).

**Not merged into `main`:** `feat/ui-design-system` only — 3 commits ahead,
**35 files, +2204 / −379**. It touches all 10 screens, both ARB files, `pubspec.yaml`, the test
harness, and adds `lib/ui/` (9 new files) and `test/hindi_theme_smoke_test.dart`.

**Risk of the unmerged chain: LOW.** It is a fast-forward — `git merge feat/ui-design-system`
from `main` cannot conflict. Analyze is clean and all 73 tests pass on the branch tip. The
only real cost is that `main` currently has no design system, no bundled fonts, and 4 fewer
tests, so anything branched from `main` starts stale.

**Uncommitted work: none.** `git status --porcelain` is empty.

**Serious finding — everything is local-only.** `origin/main` is still at `Initial commit`.
**All 8 feature commits are unpushed**, and no feature branch exists on the remote. The
entire project lives on one Mac's working copy. This is the highest-probability way to lose
the work outright.

**Gitignored but present locally (in the working copy, not in the repo):**

- `lib/main_dev.dart` and `lib/dev/` (`demo_seed.dart`, `web_database.dart`) — deliberately
  ignored per `.gitignore`, because they write **fake demo data**. Correct call. But it means
  **a fresh clone cannot run the browser preview** — the only way anyone has ever seen this
  app. `docs/SETUP.md` §"Local UI preview" documents recreating them.
- `lib/data/local/database.g.dart` and `lib/l10n/app_localizations*.dart` — generated, correctly
  ignored, rebuilt by `build_runner` / `gen-l10n`.

---

## 5. Deviations from `docs/PLAN.md`

### Built differently than planned

1. **`PLAN.md` still says "Planning phase — no feature code written yet"** (line 5). Eight
   feature commits later, that header is wrong and should be updated.
2. **No `opening_balance` column on `customers`** — PLAN §4 lists one; CLAUDE.md §5 forbids it.
   CLAUDE.md wins; an `opening` ledger entry is used, and `khata_service_test.dart` asserts the
   column's absence. Deliberate, correct, and worth fixing in PLAN's data-model sketch.
3. **Drift owns no migrations** — PLAN §1 says "typed queries + migrations". Under PowerSync,
   the local tables are PowerSync-owned views, so Drift's migration is an intentional no-op and
   schema truth lives in `powersync_schema.dart` + `supabase/migrations/`. Documented as
   `DECISIONS.md` §1; a 3-file hand edit per column change.
4. **No app-managed sync/dirty columns** — CLAUDE.md §7 wording says "sync metadata from day
   one"; PowerSync owns `ps_crud`, so only `created_at`/`updated_at` exist. `DECISIONS.md` §4.
5. **Ledger amounts stored signed** — outstanding is one clean `Σ amount_paise`.
   `DECISIONS.md` §2, awaiting your confirmation.
6. **Subsidised PoS capture got its own screen and its own number series.** PLAN §3 cut this to
   "just capture a PoS transaction ID field on fertilizer sales." Reality: a dedicated
   `subsidized_capture_screen.dart` (267L) that writes stock + ledger with **no** Bill of
   Supply, plus a fix (`f946aab`) ensuring PoS captures don't consume BoS invoice numbers so
   the statutory series stays gap-free. More than planned — and correct, but it is scope that
   was explicitly deferred while dashboard and reports sit at zero.
7. **Print and share are stubs, not deferrals.** PLAN §1 treats a print template as the only
   MVP hardware work and share deep-links as the zero-cost MVP reminder channel. Both stop one
   step short of the user-visible outcome (snackbar; clipboard). This reads as "done" in a demo
   and is not.
8. **Navigation is an app-bar of icon buttons**, not the screen list in PLAN §4 ("Dashboard ·
   New Bill · Khata list · … · Settings"). No Settings screen exists at all.

### In PLAN §3 MVP scope, not yet started

- **Dashboard** (bullet 4) — 0%.
- **Day book** report — 0%.
- **Outstanding summary** report — 0%.
- **Near-expiry list** report — 0%.
- **FCO stock register export** (bullet 5) — 0%. The named differentiator.
- **Auto-backup** (bullet 6) — 0%.
- **Hindi/English toggle** (bullet 6) — plumbing done, toggle 0%.
- **Settings screen** (PLAN §4 screen list) — 0%, though `settings` table + `ConfigService` exist.
- **Supplier and licence capture** — tables exist, UI 0%.

---

## 6. Top 5 risks, ordered

### 1. Nothing has ever run on Windows — the target platform is entirely unproven
The full stack (Flutter Windows embedder + `sqlite3_flutter_libs` native lib + PowerSync +
Drift + bundled fonts at Windows DPI) has never been compiled together. Every completion number
above is a claim about source code, not about a running program. Native-toolchain failures at
this layer are common and can be days of work, and they would invalidate layout judgements
across all 10 screens at once.
**Retired by:** `flutter create . --platforms=windows,android` → `flutter build windows` →
launch the app on a real cheap Windows laptop and complete one sale end to end. **Do this
first — it gates everything else and it is the cheapest information you can buy.**

### 2. The Drift↔PowerSync handshake is unproven, and the app never even attempts it
Two compounding problems. First, the client-SDK leg of sync has never executed (gate 2) — the
backend is proven by curl, which proves the server, not `SqliteAsyncDriftConnection` over
PowerSync's managed views. Second, even a working build **would not sync**, because `main.dart`
never calls `connect()` and no sign-in screen exists to produce a session (gates 3, 4). If the
handshake is broken, it invalidates the core architectural bet ("local DB is truth, syncs
cleanly") and the fallback — hand-rolled sync — is the footgun PLAN §1 explicitly warns against.
**Retired by:** running `integration_test/sync_smoke_test.dart` on the Windows target with real
`--dart-define` creds (the harness and command are ready in `tools/local-backend/setup.sh`),
*then* adding a sign-in screen and calling `connect()` after auth.

### 3. All work is unpushed — one machine failure loses the project
`origin/main` is at `Initial commit`. Eight commits, ~6,400 lines of `lib/`, 73 tests, the full
Postgres migration, and the self-hosted backend harness exist in exactly one place. There is no
scenario in which this risk is worth carrying.
**Retired by:** `git push -u origin main` and `git push -u origin feat/ui-design-system` today.
Two commands. (Merge the UI branch to `main` first — it is a clean fast-forward.)

### 4. The MVP's differentiator and its daily home screen are both at zero
Dashboard and all four reports are 0%, including the FCO stock register that PLAN §3 names as
the reason to choose this over Khatabook. Meanwhile effort went into a PoS capture flow that
PLAN explicitly cut. A pilot shop opening the app lands on an inventory list and cannot see
today's sales, total udhaar, low stock, near-expiry, or produce any statutory register. The
plumbing makes each of these cheap — every one is a `SUM` over an existing ledger — which is
exactly why leaving them at zero while polishing chrome is the wrong ordering.
**Retired by:** building Dashboard + day book + outstanding + near-expiry + FCO export. Budget
this as the next substantial slice, ahead of any further UI refinement.

### 5. The demo looks finished but the two actions the shopkeeper actually performs don't work
"Print bill" shows a snackbar with a byte count. "Send WhatsApp reminder" copies text to the
clipboard. Both render convincingly and both dead-end. A pilot shop will judge the product on
exactly these two actions on day one, and a demo can pass without either being noticed.
Related: with no language toggle and no `locale:` set, a Hindi-first shopkeeper on an
English Windows laptop cannot reach Hindi at all — despite 166 translated keys and a bundled
Devanagari font already sitting in the binary.
**Retired by:** adding a print transport (USB/serial ESC/POS or Windows print driver), adding
`url_launcher` and launching the `wa.me` URI, and adding a Settings screen with a language
toggle that writes the `language` config key and drives `MaterialApp.locale`.

---

## Recommended next three actions

1. `git push` everything (5 minutes, retires risk 3).
2. Merge `feat/ui-design-system` → `main` (clean fast-forward), then
   `flutter create . --platforms=windows,android` and get a Windows binary to boot
   (retires risk 1, unblocks risk 2).
3. Run the sync smoke test on that Windows build against `tools/local-backend`
   (retires the client leg of risk 2).

Only after those three does any completion percentage above become a statement about working
software rather than about source code.

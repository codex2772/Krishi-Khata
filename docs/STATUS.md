# Krishi Khata — Status Report

**Date:** 2026-08-02
**Branch inspected:** `feat/staff-advances` (working tree clean), which sits on
`feat/staff-access-control`, which sits on `fix/schema-upgrade-and-server-sync`
**Evidence base:** the repo itself — `docs/PLAN.md`, `docs/DECISIONS.md`, `CLAUDE.md`, the
file tree, `git log --all`, and live runs of `flutter analyze`, `flutter test` and the
pure-Dart sync round-trip against the local backend, all on this machine today. Nothing
here is reconstructed from memory.

**Toolchain results (actually run today):**

| Command | Result |
|---|---|
| `flutter analyze` | **No issues found!** (6.7s) |
| `flutter test` | **366/366 passed** (was 270 before the staff slices) |
| `dart test test_native/` (live local backend) | **23/23 passed** — incl. 15 new role/RLS/sync-stream tests |
| `psql` against the local Postgres | 22 tables (staff, role_permissions, store_user_permissions, staff_advance_entries added), role-aware policies on every table, `staff_id` on all 7 attributed tables |
| `flutter build web --release -t lib/main_dev.dart` | passed 2026-08-01, **not re-run today** |
| `flutter build windows` | **never run — no `windows/` directory exists** |

Gates 2b and 12 were closed on 2026-08-01 and **independently re-verified today**: the
stack was brought up from cold (`tools/local-backend/setup.sh`), the server schema and RLS
were queried directly, and the native tests were re-run green against it. The staff slice (2026-08-02) brought the total to 20 and found that `setup.sh` had been applying **only** `0001_init.sql`, so the local stack had silently drifted behind the repo — it now replays the whole migration folder every run.

Source: ~19,700 lines of Dart in `lib/` (excluding generated), **389 declared tests**
(366 under `flutter test` + 23 native), 475 ARB message keys in both `en` and `hi`.

---

## 1. Module-by-module

### 1.1 Products + batches + stock-in — **80%**

**Exists:** `product_repository.dart`, `stock_service.dart` (writes `purchases`,
`purchase_items`, `product_batches`, `stock_movements` in one transaction, now with
supplier + credit terms); `inventory_screen.dart` (derived stock, search, barcode
wedge), `product_form_screen.dart`, `stock_in_screen.dart` (supplier picker, invoice
no., cash/credit toggle, near-expiry badges), `opening_stock_screen.dart`,
`write_off_screen.dart`.

**Tests — 7** (`inventory_test` 4, `inventory_screen_test` 3): derived stock across
`purchase_in` + `adjustment`; whole-pack **and** loose-kg reconciliation with no drift;
guard rejects UPDATE/DELETE on `stock_movements`; asserts **no mutable stock column
exists**; screen renders derived stock, filters by search, barcode-wedge opens the
product, stock-in updates the list.

**Missing:** no supplier *master* editing from stock-in (picker only); no CSV product
import (Phase 2 by plan); reorder level and near-expiry surface on the dashboard and
reports but not on the Inventory list itself.

---

### 1.2 Billing — composition BoS + subsidised PoS — **80%**

**Exists:** `bill_math.dart`, `billing_service.dart`, `bill_of_supply.dart` renderer,
`escpos.dart` encoder, `whatsapp_share.dart`, `billing_screen.dart` (keyboard-driven),
`bill_of_supply_view.dart`, `subsidized_capture_screen.dart`, offline-safe invoice
numbers, a real Win32 print transport behind a conditional export, real `url_launcher`
share, and a pesticide-licence warning on save.

**Tests — 21** (`billing_service` 9, `bill_math` 4, `bill_of_supply_render` 5,
`billing_screen` 2, `subsidized_capture` 1): cash sale writes stock-out and **no** ledger
entry; credit sale writes a signed debit equal to payable; split debits only the
remainder; PoS capture writes stock + ledger with **no** Bill of Supply and does **not**
consume a BoS invoice number (series stays gap-free); composition renders **no**
GST/CGST/SGST token anywhere including the ESC/POS bytes; round-off invariant holds.

**Missing:** the **print transport has never executed** (gate 7); the regular/tax-invoice
scheme is a code path with 1 test and no production use; no returns/credit notes
(deferred by plan).

---

### 1.3 Khata — ledger / statements / payments / reminders — **85%**

**Exists:** `khata_repository`, `ledger_repository`, `payment_service`;
`khata_list_screen`, `customer_statement_screen`, `record_payment_screen`,
`opening_balance_screen`, `customer_form_screen`. WhatsApp reminder launches for real.

**Tests — 10** (`khata_service` 7, `customer_statement` 2, `khata_list` 1): outstanding
and running balance derived across opening/debit/credit; **asserts no balance column
exists on `customers`**; a payment writes a signed credit and reduces outstanding exactly;
a reversing entry corrects without mutating history; bulk opening balances are atomic;
list sorted by outstanding with a total.

**Missing:** nothing material for MVP. The statement has no date filter and no
print/export.

---

### 1.4 Dashboard — **85%**

**Exists:** `dashboard_screen.dart` — today's cash vs khata split, collections, derived
udhaar total, "I owe" (payables), overdue + customers-past-90, low stock, near expiry,
last-backup line with a manual backup button, and a full-width **licence alert card above
the takings**.

**Tests — 7** (`dashboard_screen_test`): today's split and udhaar total render; low stock
uses the reorder level and excludes healthy products; near-expiry batches with stock
appear with day counts; the empty state says so plainly; never-backed-up state; last
backup renders once recorded; a backup with no folder reports it rather than pretending.

**Fixed 2026-08-02:** the licence alert card and the "I owe" / overdue tiles now have
**8 widget tests** (`new_screens_widget_test`): an expired licence raises the card and
says *stop trading* in words; a licence expiring soon alerts **without** the offence
warning; a healthy licence raises no card at all; the card opens the licence screen;
"I owe" shows the derived payable and drops by exactly a supplier payment; overdue counts
only debt past the configured threshold; and the 90-day footnote renders in full rather
than ellipsized (a regression guard for the defect §1.12 found).

**Missing:** never verified at any real DPI.

---

### 1.5 Reports — day book / outstanding / aging / near-expiry / FCO — **80%**

**Exists:** `reports_repository.dart`, `reports_screen.dart` with five reports, date-range
presets + editable from/to, CSV export via `csv.dart` + `report_exporter.dart`. The FCO
register's layout is configurable (group-by-batch, opening, expiry, supplier, heading).
Near-expiry rows carry a write-off action.

**Tests — 24** (`reports_test` 18, `reports_screen_test` 6): day-book cash/credit split
with collections counted separately; credit total equals the ledger's debits; inclusive
range boundaries; outstanding sorted and derived; near-expiry only for batches with
stock; low stock ignores products with no reorder level; **FCO receipts/issues/closing
reconcile to derived stock**; opening carries pre-period movements; post-period movements
excluded; batch vs product grouping; CSV writes and quotes correctly; the screen switches
reports, honours the configured register format, and shows an empty state.

**Missing:** **the aging report has no test of its own** — the aging *maths* is heavily
tested (§1.10) but the report view and its CSV shape are not. The export button is only
asserted to exist, not to write (widget-test-zone limitation).

---

### 1.6 Offline-first + sync — **80%**

**Exists:** `powersync_schema.dart` (20 synced tables), `connector.dart` + `crud_uploader.dart`
(Flutter-free drain loop behind a `RestGateway` seam), `powersync_service.dart`,
`session_controller.dart` (sync starts only after sign-in), `sign_in_screen.dart` with a
"Continue offline" escape, six Postgres migrations, `powersync/sync_rules.yaml`, and the
self-hosted stack in `tools/local-backend/`.

**Tests — 22**: `session_controller` 7 (`connect()` fires on auth success, **not** on
failure; sign-out disconnects first; local-only never gates), `sign_in_screen` 4,
`append_only_guard` 5 + 1 (the guard fires **at the executor**, not just as a string
check), plus **8 native tests**: the compiled PowerSync SDK, the Drift↔PowerSync handshake, both
sync directions for `customers`, an **up** round trip through `supplier_ledger_entries`,
a **down** round trip through `customer_followups`, a server-side ledger UPDATE proving
the row is unchanged and the queue keeps draining, and PowerSync's own schema evolution.

**Missing / unproven:**
- Server schema is now applied and the new tables sync in both directions (gate 2b
  closed 2026-08-01) — but only against the **local self-hosted stack**, never a real
  Supabase project.
- `SupabaseConnector` itself (the ~30-line Supabase transport wrapper) is still
  unexecuted; the test drives the same `uploadCrudBatch` through raw HTTP.
- Flutter plugin linking for `sqlite3_flutter_libs` / `powersync_flutter_libs` unproven.

---

### 1.7 Backup — **85%**

**Exists:** `backup_service.dart` — `VACUUM INTO` snapshot + CSV of ledgers, on app close
(`AppLifecycleListener`) and on demand, last-backup time on the dashboard, folder
configurable in Settings, unique stamps so two backups in the same second both succeed.

**Tests — 11** (`backup_test`): the snapshot reopens and holds both ledgers with the khata
balance matching exactly; three files per run; the ledger CSV is readable without the app;
a second backup does not overwrite the first (same-second case); the time is recorded; the
folder is created; `noFolder` is reported rather than failing silently; works with no
cloud and no sign-in.

**Fixed 2026-08-01:** the CSV half now covers **all three** append-only ledgers — a
`supplier-ledger-entries-*.csv` is written alongside the other two, and the
`stock_movements` CSV exports the new `reason` column. `docs/DECISIONS.md` §12's
"readable without the app" guarantee holds again for payables and write-off reasons.
Asserted by `schema_upgrade_test` ("writes a supplier-ledger CSV alongside the other
two") and by the updated `backup_test` (four files per run, one CSV per ledger).

**Missing:** the backup still has no restore-side verification that a snapshot's CSVs
match its `.db` — the CSVs are a human-readable convenience, not a checked artefact.

---

### 1.8 Restore — **85%** *(new)*

**Exists:** `restore_service.dart` (validate → safety-backup → stage → swap at startup),
`snapshot_validator` behind a conditional export (native uses `package:sqlite3`; web
stub), `restore_screen.dart` in Settings, applied in `main()` before the DB opens.

**Tests — 13** (`restore_test`): full round trip — seed, back up, mutate, restore, and
**outstanding, stock and both ledger row counts match the pre-backup state exactly**;
soft-deleted rows come back; a restored DB still refuses ledger mutation; truncated
snapshot rejected; non-SQLite file rejected; wrong-schema file rejected; a staged file
corrupted after staging is discarded with the live DB untouched; restore refused while
sync is connected; the pre-restore safety copy is written **and opens with the correct
pre-restore data**; snapshots listed newest-first with size.

**Missing:** the Restore *screen* has no widget test (service-level only). The
forward-compatibility hole is **fixed** (gate 12): an older-version snapshot is now
rejected as `outdatedSchema` with a plain-language message instead of validating and
leaving the app with missing tables.

---

### 1.9 Supplier ledger (payables) — **80%** *(new)*

**Exists:** `supplier_repository.dart`, `supplier_ledger_repository.dart`,
`supplier_payment_service.dart`, `supplier_ledger.dart` domain; `supplier_list_screen`,
`supplier_statement_screen`, `supplier_form_screen`, `record_supplier_payment_screen`;
`supplier_ledger_entries` + `supplier_payments` tables; stock-in attaches a supplier and
puts purchases on credit.

**Tests — 13** (`supplier_ledger_test`): CRUD + soft-delete; payable derived across
purchase debits and payment credits; a part-paid purchase owes only the remainder; a
**cash purchase writes no ledger row at all**; a credit purchase without a supplier is
rejected **and the whole transaction rolls back**; list sorted by payable; statement
running balance ends at the current payable with the invoice number traceable; reversal
corrects without mutating; guard rejects UPDATE **and** DELETE; opening must be positive
and a zero adjustment is rejected; **supplier entries do not affect khata outstanding**;
paying a supplier leaves every khata balance and the khata row count untouched; the two
ledgers are physically different tables.

**Missing:** no supplier statement export; no payables aging (no equivalent of §1.10). The
server schema **is** applied and a supplier-ledger row round-trips to Postgres (gate 2b
closed; re-verified 2026-08-02).

---

### 1.10 Aging & collections — **85%** *(new)*

**Exists:** `khata/domain/aging.dart` (pure FIFO allocation + buckets),
`collections_repository.dart`, `collections_screen.dart` ("call these today" with one-tap
call/WhatsApp), `followup_editor.dart`, `customer_followups` table, aging report,
dashboard overdue + past-90 tiles.

**Tests — 33** — the most heavily tested module in the app.
`aging_test` (17, pure): a payment settles the oldest charge; spill-over across charges;
a partial payment keeps the remainder at its charge's age; multiple payments queue;
**order of arrival does not change the answer**; a payment dated before a charge still
pays it; **exactly 30/60/90 fall in the lower bucket** and one day past each moves up;
future-dated charges age to 0; a customer in credit shows nothing overdue; an advance
offsets an old charge; overdue counts only past the threshold; **buckets minus unapplied
credit equals the plain ledger sum across five different ledger shapes**; no paise is
created or destroyed.
`collections_test` (16, over the real ledger): buckets from real rows; FIFO changes the
buckets after a payment; **aging reconciles to `customerOutstandingPaise` per customer
and to `watchTotalOutstandingPaise` in aggregate**; supplier entries provably do not leak
in; the list excludes non-overdue and sorts worst-first; a customer in credit never
appears; **a broken promise outranks a bigger debt**; the threshold is configuration;
promise-to-pay persists, is editable, and **writes nothing to the ledger**; clearing
soft-deletes; blanks store as null.

**Fixed 2026-08-02:** the collections screen and follow-up editor now have **4 widget
tests** (`new_screens_widget_test`): only overdue customers are listed, worst first
(asserted by on-screen position, not just order); a customer inside the window is absent;
the empty state says so; call/WhatsApp/follow-up actions exist per row; and opening the
follow-up editor **writes nothing to `ledger_entries`** — the row count is identical
before and after (DECISIONS §19).

**Missing:** promise dates are typed, not picked.

---

### 1.11 Licences + stock write-off — **75%** *(new)*

**Exists:** `licence.dart` (pure urgency ladder), `licence_repository.dart`,
`licence_list_screen`, `licence_form_screen`; `stock_service.recordWriteOff`,
`write_off_screen.dart`, the `reason` column, a near-expiry write-off action, the
dashboard licence alert card, the billing pesticide warning, and the shop's own FCO
licence + GSTIN in Settings.

**Tests — 20** (`licences_writeoff_test`): write-off leaves derived stock (product and
batch); is an append-only negative movement with a **structured reason**, two rows total,
nothing edited; the guard refuses UPDATE and DELETE; zero/negative quantity and unknown
reason rejected; **a write-off appears in the FCO register as an issue**; **closing still
equals derived on-hand with write-offs present**; a pre-period write-off is opening, not
an issue; urgency escalates through 60/30/7/expired with exact boundaries; expiring today
is still valid and yesterday is expired; missing/unparseable expiry raises no false alarm;
alerts sorted worst-first; no-expiry sorts last and does not alert; pesticide-expired
detection including "one valid licence supersedes a lapsed one" and "no licence on file is
a data gap"; licence writes touch neither ledger.

**Fixed 2026-08-02:** the billing warning dialog now has **6 widget tests**
(`new_screens_widget_test`) driving the UI, not just the predicate: an expired pesticide
licence warns *before* the sale commits and stock has not moved while the question is on
screen; **Cancel records nothing** (stock unchanged, zero `sales` rows); "Record anyway"
lets the sale through, because the warning informs rather than blocks (DECISIONS §21); a
valid licence raises no dialog; **no licence on file raises no dialog** — a data gap is not
a proven offence; and a non-pesticide sale never asks even with a lapsed pesticide licence.

**Missing:** no licence reminder outside the app. The write-off screen is still untested at
widget level (it renders clean in Hindi at 1366x768, but nothing drives it).

---

### 1.12 Hindi / English i18n — **80%**

**Exists:** 402 message keys in both `en` and `hi` — **full parity**. (The raw line-count
difference of one is an `@`-metadata `description` sub-key, not a missing translation;
verified key-by-key today.) The language toggle in Settings drives `MaterialApp.locale`
and persists. Noto Sans + Noto Sans Devanagari bundled and committed.

**Tests — 27** (`hindi_theme_smoke_test` 22 + `laptop_probe_self_test` 5).
**Every screen in the app** now renders under `hi` with the real theme at
**1366x768 — the pilot's actual laptop**, not a generous test surface: inventory, khata
list, customer statement, record payment, billing, collections, the follow-up dialog,
all four supplier screens, both licence screens, restore, write-off, all five reports,
sign-in, settings and the dashboard.

**Two detectors, because overflow alone was not enough.** `test/support/laptop.dart`
asserts on both:

1. **Overflow** — RenderFlex/RenderBox errors, collected *all* at once rather than the
   single one `takeException()` surfaces, so a screen with six broken rows reports six.
2. **Truncation** — every `RenderParagraph` with `didExceedMaxLines`. This is the Hindi
   failure mode that **raises no exception at all**: a `Text` with
   `overflow: TextOverflow.ellipsis` in a fixed-width cell silently becomes
   "आपूर्तिकर्ता…". All three real defects found below were of this kind, and an
   overflow-only test would have scored every one of those screens as clean.

`laptop_probe_self_test` exists so the probe cannot pass vacuously: it asserts the
viewport really is 1366x768 logical, that deliberate horizontal and vertical overflows
*are* caught, that three broken rows report three, and that a clean layout reports none.

**What was actually broken at 1366x768** (found by this work, now fixed):

| Screen | Truncated label | Hindi-only? |
|---|---|---|
| Reports → Outstanding | "Last activity" / "अंतिम गतिविधि" | **No** — cut off in English too |
| Reports → FCO register | "प्रारंभिक" (Opening) | **Yes** — English "Opening" fits |
| Dashboard | "Nobody past 90 days" / "90 दिन से ऊपर कोई नहीं" | **No** — cut off in English too |

Only one of the three is a Devanagari-width problem. The other two are columns and tiles
that were **too narrow in any language** and had gone unnoticed because every existing
widget test rendered at 1400–1800px wide. The fixes: grid column titles now wrap to two
lines instead of ellipsizing (`KGridHeader`, with `gridHeaderHeight` 26→38); the FCO
opening column widened 110→130 because the single Hindi word has no break opportunity and
wrapping cannot save it; the dashboard stat-tile footnote allows two lines.

**No screen overflowed.** Vertical content scrolls, which is correct behaviour, not a
break.

**Missing:** Marathi/Telugu/Punjabi remain untested (no ARB files yet). Nothing here has
been seen at a real Windows DPI — this is the headless test binding at DPR 1.0, and
gate 1 still owns that question.

---

### 1.13 UI / design system + nav shell — **75%**

**Exists:** `app_theme` (light + dark), `app_colors`, `app_typography`, `app_dimens`,
`khata_colors` ThemeExtension; `AmountText`, `KGrid*`, `KeyHint`, `StatusPill`;
`app_shell.dart` with an 8-section NavigationRail.

**Tests — 6** (`app_shell_test`): all eight sections present with ARB labels; starts on
the dashboard; the rail switches to reports; settings is reachable and shows local-only
sync; a visited section stays alive across navigation; can open directly on a section.

**Missing:** dark theme unreachable (`themeMode: ThemeMode.light` hardcoded). Shell tests
deliberately avoid Inventory/Khata because two live Drift streams trip the test binding's
pending-timer check. **Settings is not too long after all** — measured 2026-08-02 at
1366x768 it is 1518px of content in a 722px viewport (2.1 screens of scroll) with **no
overflow and no truncation in either language**. The 2800px-tall viewport in
`settings_screen_test` is a harness convenience so every field is laid out at once for
`find`, not evidence of a layout defect; the earlier reading of it as a warning sign was
wrong. Splitting Settings would be a UX preference, not a fix, and was deliberately not
done. Never rendered at Windows DPI.

---

### 1.14 Staff + access control — **85%** *(new)*

**Exists:** `core/auth/permissions.dart` (permission vocabulary, seeded role matrix,
`Actor` / `requirePermission`), `core/auth/pin_hasher.dart` (PBKDF2-HMAC-SHA256, 100k
iterations, per-staff salt), `core/auth/staff_session.dart` (the local session, separate
from the cloud one), `features/staff/data/{staff,role}_repository.dart`,
`features/staff/ui/{staff_lock_screen, staff_picker, staff_list_screen,
staff_form_screen, role_matrix_screen}.dart`. Two new synced tables (`staff`,
`role_permissions`) plus a server-side `store_user_permissions` projection, and
`staff_id` on all seven attributed tables. Migration `0005_staff_and_roles.sql` replaces
every blanket member policy with a role-aware one; `powersync/sync_rules.yaml` splits the
khata-bearing tables into permission-scoped buckets.

**Tests — 70** (`staff_access_test` 38, `staff_screen_test` 20, `rls_role_enforcement_test`
12 native): the seeded matrix and that a shop's edits survive a re-seed; PIN stretching,
salting, cost-upgrade compatibility and minimum length; an inactive or soft-deleted member
cannot sign in and one deactivated mid-shift is dropped; **single-user mode is unchanged**
(every permission true, no lock screen, `staff_id` NULL, sale/payment/reversal/write-off
all still work); a biller is refused a payment, a reversal, a write-off and a supplier
payment **at the service, not in the widget**; a viewer is refused every write; attribution
lands on the document and both ledgers, differs between two people on one laptop, survives
the employee being switched off, and cannot be rewritten (the append-only guard refuses).
UI: the rail is gated per role and re-gates on switch without a restart, the statement
hides Record-payment and the reverse control from a biller, Settings keeps the language
toggle and loses everything else, the lock screen refuses a wrong PIN and never offers an
inactive name, and the role matrix writes rows the server reads.

**Server-side — 12 native tests against live Postgres + PowerSync.** This is the half that
matters and it is measured, not asserted: a biller's own JWT gets `201` on a `debit` ledger
row and `403 / 42501` on a `credit` one from the same table (`ledger_entry_perm(type)` is
the discriminator); `403` on `payments`, on `write_off`, on `settings`, and on trying to
grant themselves the missing permission; revoking `sale.record` in the matrix flips the
server from accepting to refusing within one statement; `staff_id` on a `sales` row cannot
be changed **even by an owner** while unrelated edits still work; and a role holding
neither `khata.view` nor `reports.view` receives **0** ledger rows over the authenticated
sync stream while still receiving its customers. That last one is the hole the brief
named, closed and counted.

**Deliberate divergence, documented:** at the database level a viewer CAN read
`ledger_entries` (via `reports.view`), because the khata reports are read-models over
those rows and there is no aggregate to hand them instead. The UI shows them no Khata
section. DECISIONS §24 states this, and the native suite asserts both halves.

**Missing / honest limits:** on a shared laptop there is **one cloud session**, so the
server sees the laptop's role rather than the PIN-switched one — real per-account
enforcement needs one Supabase login per staff member (DECISIONS §24). Offline there is no
server to refuse anything, so role enforcement is local PIN gating and in-process checks;
the role-matrix screen says so on screen. PIN hashes sync to every device of the store (a
shared laptop must authenticate anyone offline). No lockout after repeated wrong PINs. No
audit log of *permission changes* — the matrix is a mutable config table, not a ledger.

---

### 1.15 Staff advances — **85%** *(new)*

**Exists:** `staff_advance_entries` — the **fourth append-only ledger** — with
`features/staff/domain/staff_advance.dart`,
`features/staff/data/staff_advance_repository.dart`, balance queries in
`data/local/queries/balances.dart`, and two screens
(`staff_advances_screen.dart` with per-employee derived balances and a store
total, `staff_advance_statement_screen.dart` with a running balance and
give/repay/reverse). Migration `0006_staff_advances.sql`; its own
permission-scoped PowerSync bucket; a fourth CSV in every backup.

**Scope is the feature.** Advance given, repayment/adjustment, running balance.
Attendance, leave, salary structures, payslips and statutory deductions are
deliberately NOT built and should not be — payroll in India means statutory
filing, and a half-built version of that is worse than none because a shopkeeper
would trust it. Stated in the domain file, the table comment and the migration
header so the temptation is refused three times. DECISIONS §25.

**Tests — 34** (`staff_advance_test` 24, `staff_advance_screen_test` 7, plus 3
native): the balance is derived across advance/repayment/opening/adjustment and
**no `balance` column exists**; the running balance accumulates chronologically;
over-repayment yields a negative balance rather than a clamped zero; a reversal
cancels an entry while leaving the original byte-identical and pointing back at
what it reversed; zero and wrong-signed amounts are refused (in Dart AND by a
Postgres CHECK); the append-only guard blocks UPDATE and DELETE on the table;
a biller can neither write themselves an advance nor reverse one; single-user
mode still works with attribution null; both names are recorded (who received
it, who handed it over) and cannot be rewritten; the fourth CSV lands in the
backup with the sign intact.

**Non-contamination is asserted explicitly**, as the supplier ledger's tests
are: an advance and a repayment leave the customer's outstanding and the
supplier's payable byte-identical, the three store totals stay in their own
tables, and an advance never appears in the day book (money left the till, but
it is neither a sale nor a collection — showing it as either would misstate the
day's takings).

**Server-side — 3 native tests:** a biller is refused an advance INSERT and their
SELECT comes back empty (wage data is read-gated, unlike the payables ledger);
an UPDATE changes nothing; the CHECK constraint rejects a wrong-signed repayment
and a zero entry; and a role without `staff_advance.manage` receives **0**
advance rows over the sync stream.

**Missing:** no link from an advance to a wage payment (that is payroll, and out
of scope); no advance report or CSV export from the Reports screen — the data is
in the backup CSV but not offered as a report; no ceiling or approval flow on
how much can be advanced.

---

### Module summary

| Module | % | Tests | Biggest gap |
|---|---:|---:|---|
| Products / batches / stock-in | 80% | 7 | no CSV import; alerts live elsewhere |
| Billing | 80% | 21 | print transport never executed |
| Khata | 85% | 10 | no statement export |
| Dashboard | 90% | 15 | never seen at a real Windows DPI |
| Reports (5) | 80% | 24 | **aging report itself untested** |
| Offline-first + sync | 80% | 22 | Flutter plugin linking still unproven |
| Backup | 85% | 12 | CSVs unverified against the snapshot |
| Restore *(new)* | 85% | 15 | no widget test for the screen |
| Supplier ledger *(new)* | 80% | 13 | no payables aging/export |
| Aging & collections *(new)* | 90% | 37 | promise dates typed, not picked |
| Licences + write-off *(new)* | 85% | 26 | write-off screen untested at widget level |
| i18n | 90% | 27 | only en+hi exist; never seen at real Windows DPI |
| UI / nav shell | 80% | 6 | dark theme unreachable |
| Staff + access control *(new)* | 85% | 70 | one cloud session per laptop (DECISIONS §24) |
| Staff advances *(new)* | 85% | 34 | no wage-deduction link (that would be payroll) |

**389 tests total** (366 headless + 23 native), all passing.

---

## 2. Two completion numbers

### Built & unit/widget-tested: **~82%**

MVP-weighted across the fifteen modules. Concretely: 366 headless tests plus 23 native
ones pass, `flutter analyze` is clean, the money/quantity/rounding/GST core and the FIFO
allocation are genuinely exercised, and **all four append-only ledgers are enforced and
tested at the executor**, not merely documented — plus role enforcement is now proven at
the database and on the sync stream, not just in widgets.

What it does **not** mean: the six migrations' server half has been applied only to the
local self-hosted stack — never to a real Supabase project (risk 4) — and on a shared
laptop the server enforces the LAPTOP's role, not the PIN-switched person's, until each
staff member gets their own Supabase login (gate 17, DECISIONS §24).

### Verified running on a real target device: **0%**

Unchanged since the first report, stated plainly:

- **Nothing in this project has ever been compiled as a Windows binary.** There is no
  `windows/` directory — nor `android/`, `ios/`, `linux/` or `macos/` (checked today).
  `flutter create . --platforms=windows,android` has not been run, so `flutter build
  windows` has never been attempted, let alone succeeded.
- The only things that have ever *executed* are: headless widget tests under the macOS
  test binding; a Chrome dev preview driven by `lib/main_dev.dart` + `lib/dev/` (both
  **gitignored and not in the repo**, so a fresh clone cannot run it); and the pure-Dart
  sync round-trip.
- **The Drift↔PowerSync handshake is proven** (gate 2) — but outside Flutter, via Dart
  build hooks rather than platform plugins, a different mechanism from a Windows build.

A shopkeeper's Windows laptop has still never run one line of this code. Every layout
judgement and every "it works" remains *unverified on target*.

---

## 3. Gates still open

| # | Gate | Status |
|---|---|---|
| 1 | **Windows compile-and-boot** | **OPEN — never attempted.** No `windows/` dir. Blocks 2c, 7, 13. Still the cheapest information available. |
| 2 | PowerSync client SDK + Drift handshake | **CLOSED (re-verified 2026-08-02).** 20/20 native against the live local stack. |
| 2b | **New tables' server schema + sync rules** | **CLOSED 2026-08-01, re-verified 2026-08-02 from a cold stack.** Migrations 0002–0004 applied to the local Postgres — `pg_tables` returns all 18 tables, `pg_policies` returns exactly the expected 8 policies on the three ledgers plus the two mutable tables, and all five new columns are present. The duplicate `tools/local-backend/powersync/sync_rules.yaml` is **deleted**; `powersync/sync_rules.yaml` at the repo root is canonical and is bind-mounted into the container at `/sync-rules`, with `service.yaml` pointing there, so the two can no longer drift. Rules coverage is exact, checked both directions: **17 tables in the sync rules, 17 in the PowerSync schema, empty diff each way**. The round-trip test pushes a row **up** through `supplier_ledger_entries` and **down** through `customer_followups`, and asserts a server-side ledger UPDATE changes nothing while later uploads keep draining (`accepted-but-no-op`; DECISIONS §23). |
| 2c | Flutter plugin linking (`sqlite3_flutter_libs`, `powersync_flutter_libs`) | **OPEN.** Native assets ≠ plugin linking. Part of gate 1. |
| 3 | App calls `connect()` after sign-in | **CLOSED.** Tested. |
| 4 | Sign-in UI | **CLOSED**, with a "Continue offline" escape. |
| 5 | Noto fonts bundled | **CLOSED.** |
| 6 | Language toggle | **CLOSED.** Every screen is now Hindi-tested at 1366x768 (§1.12). |
| 7 | **Print transport** | **OPEN — written, never executed.** Win32 spooler + serial via FFI; the API surface type-checks, runtime behaviour is proven by nothing. Marked seam in `windows_raw_printer.dart`. |
| 8 | WhatsApp / call launch | **CLOSED** (code path; never run on a device). |
| 9 | Auto-backup | **CLOSED.** The CSV coverage regression is fixed — all four ledgers export, `stock_movements` carries `reason` (§1.7). |
| 10 | Dashboard + reports | **CLOSED.** |
| 11 | **Nothing merged to `main`** | **OPEN.** `origin/main` is still at `Initial commit`; HEAD is 17 commits ahead. |
| 12 | **Local DB schema upgrade path** | **CLOSED 2026-08-01, re-verified 2026-08-02.** `schemaVersion` bumped to 2; `onUpgrade` (and a defensive `beforeOpen`) now run `reconcileLocalSchema`, which creates missing tables and adds missing columns by comparing the live database against `allTables` — generic, additive, and future-proof rather than a per-version script. The synced path returns early, because PowerSync reconciles its own schema (proven by `test_native/powersync_schema_evolution_test.dart`). Restore now distinguishes an **older-version** backup from a corrupt one and refuses it with a plain message. `test/schema_upgrade_test.dart` (8 tests) starts from a deliberately old-shaped file — the blind spot that hid this. See DECISIONS §22. |
| 13 | GST-inclusive pricing | **OPEN — question for you.** Moot while the pilot is composition. |
| 14 | **FCO register format** | **OPEN — confirm against the pilot state's actual form.** Defaults are placeholders, not researched truth. |
| 16 | **Role enforcement at the server** | **CLOSED 2026-08-02.** Not a UI check: 12 native tests drive live Postgres with each role's own JWT. A biller gets 201 on a `debit` ledger row and `403/42501` on a `credit` one from the same table; is refused `payments`, `write_off`, `settings`, and self-granting a permission; a matrix revoke flips the server within one statement; `staff_id` is write-once even for an owner; and a role with neither khata permission receives **0** ledger rows over the sync stream. Extended 2026-08-02 to the fourth ledger: a biller cannot read or write staff advances, and a role without `staff_advance.manage` receives 0 advance rows over the stream. See DECISIONS §24, §25. |
| 17 | **One cloud session per shared laptop** | **OPEN — by design, needs a call.** PIN switching is local, so the server sees the laptop's account, not the person. Real per-account enforcement means one Supabase login per staff member (link via `staff.auth_user_id`). Fine for one counter in one room; state it to the pilot. DECISIONS §24. |
| 15 | **Browser-preview report discrepancy** | **OPEN — unexplained.** The FCO opening/receipts split is correct natively and inverted in the dart2js/WASM preview. Ruled out: stale JS, stale seed data, numbered SQL parameters. Native is the shipping target and is tested; do not sign off report correctness from the preview. |

---

## 4. Git state

Twenty-one commits in a **single linear chain**, no merges, no divergence:

```
467ab52 Initial commit                          ← origin/main, origin/HEAD
  ↓ … 3 commits …
0c285b6 chore: web target for local UI preview  ← main, feat/khata
  ↓ … 3 commits …
fc0ef4e feat(ui): data-grid register            ← feat/ui-design-system
2928797 feat: wire up the gaps                  ← feat/wire-up-gaps             (pushed)
cf7a215 feat: dashboard, reports, backup, shell ← feat/dashboard-reports-backup (pushed)
bcb40d0 test: pure-Dart sync proof              ← feat/pure-dart-sync-proof     (pushed)
2ba1911 fix(web): FFI out of dart2js            ← fix/web-preview-ffi           (pushed)
7293d52 feat(backup): restore                   ← feat/restore                  (pushed)
439fba6 feat(suppliers): supplier ledger        ← feat/supplier-ledger          (pushed)
18970ff feat(khata): aging & collections        ← feat/aging-collections        (pushed)
d2efb5e feat: licences + write-off              ← feat/licences-writeoff        (pushed)
69e7248 fix: close gates 12 and 2b              ← HEAD, fix/schema-upgrade-…    (pushed)
```

**Merged into `main`:** `feat/products-inventory`, `feat/billing-composition`,
`feat/khata` — ancestors on a linear history, not merge commits.

**Not merged into `main`:** everything since, i.e. `feat/ui-design-system` plus the eleven
branches after it — **20 commits**. Because the history is linear, merging is a
fast-forward and cannot conflict.

**Uncommitted work:** none. `git status --porcelain` is empty.

**Pushed:** all eleven recent branches exist on `origin`, including
`feat/staff-access-control` and `feat/staff-advances` at the tip. **`origin/main` is still at
`Initial commit`**, so the default branch a new clone gets contains none of this work. The
risk is no longer "one machine failure loses everything" — that is retired — but "the
canonical branch does not reflect the product".

**Gitignored but present locally:** `lib/main_dev.dart` and `lib/dev/`. Deliberate (they
seed fake data), but it means **a fresh clone cannot run the browser preview**, still the
only way anyone has seen this app move.

---

## 5. Deviations from `docs/PLAN.md`

### Built differently than planned

1. **`PLAN.md` line 5 still says "Planning phase — no feature code written yet"**, with a
   status banner added later pointing here. The header itself remains wrong.
2. **No `opening_balance` column on `customers`** — PLAN §4 lists one; CLAUDE.md §5 forbids
   it. CLAUDE.md wins and a test asserts the absence. PLAN's data-model sketch is stale.
3. **Drift owns no migrations *on the synced path*** — schema truth is
   `powersync_schema.dart` + Postgres DDL (DECISIONS §1), and PowerSync reconciles its own
   local schema. This *was* the cause of gate 12: the local-only path (`driftManagesSchema:
   true` — the pilot's mode) had nothing evolving it either, so an existing local file
   never gained new tables. Since 2026-08-01 Drift owns migrations on that path alone, via
   the generic `reconcileLocalSchema` rather than per-version scripts. The two paths are
   deliberately different; DECISIONS §22 explains why.
4. **Three ledgers, not two.** CLAUDE.md §4 and PLAN §2 both say "two append-only
   ledgers". There are now three (`ledger_entries`, `stock_movements`,
   `supplier_ledger_entries`). The invariant holds in spirit and the guard covers all
   three, but **CLAUDE.md §4's wording is literally out of date**.
5. **Subsidised PoS capture got its own screen and number series** — more than PLAN §3's
   "just capture a PoS transaction ID field".
6. **Collections and Suppliers are top-level shell sections**, giving 8 rail destinations
   where PLAN §4 lists 7 screens.
7. **Restore, aging/collections, supplier ledger and licence alerting are all beyond PLAN
   §3's MVP** — §3 explicitly defers licence alerting to a later phase. Worth naming
   plainly: these were built while the server-side sync work in §1.6 stayed unapplied.

### In PLAN §3 MVP scope, still unstarted

**Nothing.** All six MVP bullets now have code: products/batches/stock-in, fast billing,
khata, dashboard, the four reports (incl. the FCO register), and offline+sync+backup with
Hindi/English. The remaining gaps are verification and polish, not absent features.

---

## 6. What the new slices changed about earlier modules

**Schema lockstep — verified table-by-table and column-by-column today.**

| | Drift | PowerSync | Postgres | Sync rules |
|---|---|---|---|---|
| All 20 synced tables | ✅ | ✅ | ✅ | ✅ |
| `local_counters` | ✅ | — | — | — |
| `store_users` | — | — | ✅ | ✅ |

Both asymmetries are correct and intentional: `local_counters` is device-local and
non-synced (CLAUDE.md §10); `store_users` is server-side RLS membership. Every new column
(`issuing_authority`, `reason`, `payment_type`, `amount_paid_paise`, `promise_date`,
`fco_license`, `gstin`, and `staff_id` on all seven attributed tables) is present in all
three client-side sources. `store_user_permissions` is a fourth intentional asymmetry:
Postgres + sync rules only, because it is a server-side projection the device does not
need (DECISIONS §24).

**The supplier-ledger decision (parallel table vs party dimension) — held up.**
`docs/DECISIONS.md` §17 chose a parallel `supplier_ledger_entries` table. Checked today:

- `lib/data/local/queries/balances.dart` reads `ledger_entries` in 3 queries and
  `supplier_ledger_entries` in 3 **separate** queries. No query touches both.
- Nothing under `lib/features/khata/` or `lib/features/billing/` references
  `supplier_ledger_entries` at all — grep returns nothing.
- Every `FROM ledger_entries` carries a `customer_id` or `store_id` filter.
- Isolation is asserted directly by `supplier_ledger_test` (khata outstanding unchanged by
  large payables; khata row count unchanged by supplier writes) **and again** by
  `collections_test` (supplier entries do not leak into aging).

The decisive argument in §17 was that `watchTotalOutstandingPaise` sums with no customer
predicate and would have silently included payables on a shared table. That query is
unchanged and still correct.

**RLS — correct, and now applied.** `supplier_ledger_entries` has exactly two policies,
`_select` and `_insert`. No UPDATE/DELETE policy exists, matching the other two ledgers.
`supplier_payments` and `customer_followups` get ordinary full-CRUD member policies, which
is right for mutable tables. This is no longer a reading of the DDL: `pg_policies` on the
running local Postgres returns exactly those 8 rows (re-queried 2026-08-02), and the
round-trip test proves an UPDATE against a ledger changes nothing. Precise behaviour —
**no-op, not error** — is recorded in DECISIONS §23.

**Append-only guard — extended correctly.** `protectedTables` now holds all **four**
ledgers (`staff_advance_entries` joined them in 0006); the word-boundary regex still
prevents lookalike-name false positives, and both UPDATE and DELETE on each new ledger are
asserted to throw.

**Regressions the new work introduced:**

1. ~~**Backup CSV no longer covers all ledgers**~~ — **fixed 2026-08-01** (§1.7), and kept
   in step 2026-08-02: all **four** ledgers get a CSV, each carries `staff_id`, and
   `stock_movements` carries `reason`.
2. ~~**Restore's required-table list was not updated**~~ — **fixed 2026-08-01** (gate 12).
   The list is now split into `_identifyingTables` + `_tablesAddedSinceV1`, and an old
   snapshot is refused as `outdatedSchema` instead of validating into a broken app.
3. ~~**Settings outgrew its screen**~~ — **withdrawn 2026-08-02.** Measured at 1366x768 it
   scrolls 2.1 screens with no overflow and no truncation. The 2800px test viewport was a
   harness convenience misread as a layout signal.
4. ~~**CLAUDE.md §4's "two append-only ledgers" wording is stale**~~ — **fixed
   2026-08-02.** There are now **four** (khata, stock, supplier, staff advances) and
   CLAUDE.md §4 says so, along with the rule for adding a fifth.

**What the two staff slices changed (2026-08-02).**

- **Every blanket RLS policy was replaced.** Migration 0005 drops the
  `<table>_rw` member policies from 0001–0003 and re-creates them as
  `<table>_select` + `<table>_write`, the latter gated on one permission each.
  Re-applying the folder in order lands on 0005/0006, which is the correct end
  state — and every migration was made re-appliable so that replay is possible
  at all.
- **`tools/local-backend/setup.sh` was applying only `0001_init.sql`.** The local
  stack had been silently behind the repo since migration 0002. It now replays
  the whole folder every run, and provisions one test account per role.
- **The sync rules gained permission-scoped buckets.** Khata and staff advances
  no longer ride in `by_store`. Note `IN (…)` is rejected by the service in a
  parameter query and takes the replicator down, so "khata.view OR reports.view"
  is expressed as two buckets carrying the same rows.
- **Services grew an `Actor`.** `BillingService`, `PaymentService`,
  `LedgerRepository`, `StockService`, `SupplierLedgerRepository` and
  `SupplierPaymentService` all take one, defaulting to `SingleUserActor` — which
  is why 270 pre-existing tests needed no edits.
- **Backup and the day book both widened**: a fourth CSV, `staff_id` in all four,
  and a "By" column joined onto `staff` in the day book.

---

## 7. Top 5 risks

*(The two risks that headed this list on 2026-07-31 — the local schema-upgrade break and
the unapplied server schema — are retired; see gates 12 and 2b.)*

### 1. Nothing has ever run on Windows — the target platform is entirely unproven
~16,700 lines, 278 tests, and not one proves the app opens a window. The full native
stack (Flutter Windows embedder + `sqlite3_flutter_libs` + `powersync_flutter_libs` +
Drift + bundled fonts at Windows DPI) has never been compiled together. Every completion
number in §2 is a claim about source code. Failures at this layer are common and would
invalidate layout judgements across all thirteen modules at once.
**Retires when:** `flutter create . --platforms=windows,android` → `flutter build windows`
→ one sale completed end-to-end on a real cheap laptop. **Still do this first.**

### 2. ~~Five new screens no test has ever rendered~~ — **RETIRED 2026-08-02**
Every screen now renders under `hi` at **1366x768**, the pilot's real laptop, and the
collections / licence-alert / billing-warning paths have widget tests (§1.12, §1.4, §1.10,
§1.11). The specific fear named here — "a shopkeeper opening Collections in Hindi on a
1366×768 laptop and finding it unusable" — was tested directly: Collections is clean.

What the sweep actually found was **three truncated labels, and only one of them was a
Hindi problem**; the other two were too-narrow columns and tiles that were cut off in
English as well, hidden because every prior widget test rendered at 1400–1800px wide. All
three are fixed. The lesson worth keeping is that the *generous test viewport* was the
blind spot, not the language.

**What replaces this risk:** the probe runs headless at DPR 1.0. Windows renders text
through a different engine path at a real device pixel ratio, so "no truncation in the test
binding" is not "no truncation on the laptop". That question belongs to risk 1 and only a
Windows build answers it.

### 3. Two features that look finished are unverifiable where it counts
The Win32 print transport has never executed (gate 7), and the FCO register — the named
differentiator — disagrees with itself between native and the browser preview for reasons
still unexplained (gate 15), while its column format is a placeholder nobody has checked
against a real state form (gate 14). A pilot judges this product on printing a bill and on
handing an inspector a register.
**Retires when:** a bill prints on real hardware; the WASM discrepancy is instrumented
from inside the build rather than inferred from the UI; and the register format is checked
against the pilot state's actual form.

### 4. Sync is proven only against the local self-hosted stack, never a real Supabase
Gate 2b is closed, but everything it proves was proven against `tools/local-backend` —
a GoTrue + PostgREST + PowerSync stack we control. A hosted Supabase project differs in
ways that matter: JWKS-based token verification rather than a shared secret, connection
limits, and a migration workflow (`supabase db push`) that has never been run. The
production `SupabaseConnector` — the ~30 lines that actually talk to Supabase — is still
the only part of the upload path with **zero** executions.
**Retires when:** the round-trip runs against a real Supabase project using
`SupabaseConnector`, with migrations applied through the Supabase CLI.

### 5. `main` does not contain the product
Gate 11. Seventeen commits of work sit beyond `main` on feature branches; `origin/main` is still the
initial scaffold. Anyone cloning the repo — a second developer, CI, a future you — gets an
empty project. There is no technical obstacle: the history is linear and merging is a
fast-forward. The risk is purely that it stays this way and someone builds from the wrong
base, or that the branch chain gets reordered and the fast-forward is lost.
**Retires when:** `main` is fast-forwarded to the tip and pushed.

---

## Recommended next three actions

1. **Merge to `main` and push it.** Twenty commits sit only on feature branches; the
   default branch is an empty scaffold. Fast-forward, zero conflict risk.
2. **Get a Windows binary to boot** (gate 1) and complete one sale on a real laptop.
   Now the single highest-value action left: the Hindi layout sweep that used to sit here
   is done, and everything it could prove headless has been proven.
3. **Give the aging report and the write-off screen their own tests** — the last two
   named gaps where a repository is covered but the screen that reads it is not.

Only after (2) does any percentage in §2 become a statement about working software rather
than about source code.

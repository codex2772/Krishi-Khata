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
*(See §23 for a measured correction to the word "denied" below, and note there are
now THREE such ledgers — `supplier_ledger_entries` joined them in migration 0002.)*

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

## 10. Reports are read-models, not stored tables
**Decided 2026-07-31.** The dashboard, day book, outstanding summary, near-expiry
list and FCO stock register are all SQL projections computed on read
(`lib/features/reports/data/reports_repository.dart`). Nothing is materialised,
cached or summarised into a table — consistent with CLAUDE.md §4 (balances are
always derived).

The FCO register in particular is `stock_movements` read a particular way:
opening = Σ before the period, receipts = Σ positive inside it, issues = Σ
negative inside it, closing = opening + receipts − issues. `reports_test.dart`
asserts that closing **equals the derived on-hand stock**, which is what makes the
statutory register trustworthy rather than a separate thing to reconcile.

One deviation worth naming: today's **cash vs credit split reads `sales`, not
`ledger_entries`**. The khata ledger only ever records the credit half of a sale
— that is what a khata is — so the cash half has to come from the sale document.
The outstanding total does come from the ledger. A test asserts the two agree.

## 11. FCO register layout is configuration
Inspectors' expected format varies by state, so the register's shape is settings,
not code (CLAUDE.md §8): `fco_group_by_batch`, `fco_show_opening`,
`fco_show_expiry`, `fco_show_supplier`, `fco_title`. Defaults are batch-wise with
opening + expiry, supplier off — **placeholders to confirm against the pilot
state's actual form**, not researched truth.

## 12. Backup is local-first, and the folder is typed, not picked
**Decided 2026-07-31.** Backup writes a `VACUUM INTO` SQLite snapshot plus CSV of
both append-only ledgers, on app close and on demand, with the last-backup time on
the dashboard. It requires **no cloud, no sign-in and no account**, which is the
point: §9 leaves a shop on "Continue offline" syncing nothing, so this is the
actual safety net.

`VACUUM INTO` rather than a file copy because copying a live SQLite database can
capture a half-written WAL and restore to a corrupt file. CSV alongside the
snapshot because a backup only the app can read is a weak backup.

**The folder is a text field in Settings, not a native folder picker.** A picker
means another platform plugin that cannot be verified without the Windows runner,
and backup is the one feature that must work when everything else does not. It
defaults to `Documents/Krishi Khata Backups`, so a shop that never opens Settings
still gets backups. Revisit once the Windows build is proven.

## 13. The CRUD upload loop is Flutter-free so it can be tested for real
**Decided 2026-07-31.** `SupabaseConnector` needs `supabase_flutter`, which
cannot load outside a Flutter binding — so as written, the upload path could only
ever be proven by a device build.

The drain loop now lives in `lib/data/sync/crud_uploader.dart` behind a minimal
`RestGateway` (upsert / update / delete) plus a `FatalUploadException` carrying
the SQLSTATE. Production implements the gateway over the Supabase client; the
pure-Dart round-trip test implements it over raw HTTP to PostgREST. **Both drive
the same `uploadCrudBatch`**, so the test exercises the real upload logic rather
than a copy of it — including the rule that a permanent rejection (23xxx / 42501,
which is what an UPDATE on an append-only ledger produces) is acked so the queue
cannot jam, while transient errors propagate for retry.

What stays unexecuted is the ~30-line Supabase transport wrapper. That is a much
smaller unverified surface than the whole upload path was.

## 14. PowerSync runs under `dart test` — no Flutter, no Xcode
**Verified 2026-07-31.** `powersync` 2.3.1 is a pure-Dart package (no `flutter`
dependency) that ships its native code through **Dart build hooks**: it downloads
the Rust core extension and registers it as a `CodeAsset`, and `sqlite3` 3.5.0
bundles SQLite the same way. `dart test` runs those hooks, so
`test_native/sync_round_trip_test.dart` proves the whole Drift⇄PowerSync⇄Postgres
path on a machine with no Xcode and no platform runner.

Two consequences worth remembering:
- **Homebrew SQLite is not needed** and is not used. The loaded library is the
  one the `sqlite3` package's hook provides (3.53.3), not `/usr/lib` and not
  `/opt/homebrew`.
- **This does not substitute for a Windows build.** The Flutter app links
  `sqlite3_flutter_libs` / `powersync_flutter_libs` as platform plugins, a
  completely different mechanism from build hooks. See docs/STATUS.md §2a.

## 15. Restore is offline-only in v1, and enforced in code
**Decided 2026-07-31.** Restore replaces the whole local database from a backup
snapshot. Doing that underneath a live PowerSync connection is genuinely unsafe,
and the unsafety is not a bug to fix — it is an unanswered product question.

### The failure mode being avoided

A PowerSync-backed local database contains PowerSync's own state as well as the
shop's data: the upload queue (`ps_crud`) and the bucket/checkpoint tables that
record *how far this device has synced*. A snapshot freezes all of it. Restoring
therefore rewinds the sync engine's idea of reality, and three bad things follow:

1. **Re-uploading history.** The restored `ps_crud` contains operations that were
   already applied server-side. Replaying them is mostly idempotent for `put`,
   but a replayed `delete` can remove a row that was legitimately re-created
   after the snapshot, and replayed ledger inserts collide on primary key. Our
   uploader treats 23xxx as permanent and acks it (§13), so the queue does not
   jam — but the shop silently loses whichever writes lost the race.
2. **The restore being quietly undone.** Rows created after the snapshot still
   exist on the server. On the next sync they come straight back down. The
   shopkeeper restores to Tuesday, and within seconds Thursday's data reappears
   — the single most confusing outcome available.
3. **Two ledgers diverging.** `ledger_entries` and `stock_movements` are
   append-only and immutable (CLAUDE.md §4). "Merging" a restored local ledger
   with a server ledger is not a merge; it is a choice about which history is
   real. Nothing in the schema records that choice, so we cannot make it
   automatically.

### The rule

**`RestoreService.prepareRestore` refuses to run while sync is connected**, and
returns `RestoreOutcome.blockedBySync`. The Restore screen disables the action
and says, in plain language, to sign out first. This is a hard precondition, not
a warning — `test/restore_test.dart` asserts that a connected app cannot even
stage a restore.

For a shop that uses cloud sync, restore is therefore a **support operation**:
sign out, restore, and reconcile with the server deliberately. It is not
self-service in v1. For the pilot — which runs local-only with no backend
configured — restore is fully self-service, which is the case that actually
matters today.

### What we did NOT do, and why

- *Restore then `disconnectAndClear()` and resync from the server.* Makes the
  server authoritative, which means the restore accomplishes nothing: the local
  data is immediately replaced by exactly what the user was trying to roll back.
- *Restore then treat the snapshot as authoritative and re-upload everything.*
  Makes the client authoritative. It would have to delete server rows created
  after the snapshot — destructive, cross-device, and irreversible, from a button
  a non-technical user pressed. Not something to guess at.

Revisit when multi-device is real (PLAN Phase 2). The honest v1 answer is that
we have one device, so "restore the device" is a complete answer.

## 16. Restore is staged, and applied before the database is opened
**Decided 2026-07-31.** The live database is open — under PowerSync the sync
engine owns the connection. Overwriting the file underneath an open SQLite
connection corrupts it: the page cache and any WAL still describe the old file.

So a restore happens in two halves:

1. **Stage** (app running): validate the snapshot as a *separate* SQLite database
   (`PRAGMA integrity_check` + required-table check, `snapshot_validator_native`),
   take a full backup of the current data, copy the snapshot to
   `<db>.restore-pending`. Nothing about the live database changes.
2. **Apply** (`main()`, before anything opens the database): re-validate the
   staged file, copy the live database to `pre-restore-<stamp>.db`, delete any
   stale `-wal`/`-shm` (they would otherwise be replayed over the restored file
   and silently reintroduce old pages), then swap.

Consequences accepted: the user must restart the app, and anything entered
between staging and restart is lost — which is why the apply-time copy is taken
at the exact moment of overwrite rather than relying on the staging-time backup
alone. Both safety copies are listed in the Restore screen, so a mistaken restore
is undone the same way it was made.

A failed restore is always a **no-op, never a partial one**: if validation fails
at either point the staged file is dropped and the live database is untouched.

## 17. Supplier ledger is a PARALLEL table, not a party dimension
**Decided 2026-07-31.** The payables side needed a ledger. The choice was to add
a party dimension (`party_type` customer|supplier) to `ledger_entries`, or to add
a second table `supplier_ledger_entries`. **Parallel table.**

### The decisive argument: safety by construction

The brief said khata queries must not silently start including supplier rows. On
a shared table that guarantee is a promise to remember a `WHERE party_type =
'customer'` on every query, forever, including queries nobody has written yet.
The one that would have broken immediately is
`watchTotalOutstandingPaise(storeId)` — `SUM(amount_paise) WHERE store_id = ?`,
with no customer predicate at all, because it never needed one. On a shared
table the dashboard's "owed to me" would have silently started including money
the shop *owes*, with the wrong sign, and no test would have failed.

With a separate table that class of bug is unreachable: khata sums a table that
does not contain supplier rows. `test/supplier_ledger_test.dart` asserts this
directly — large payables and receivables coexisting, with total udhaar
unchanged — but the assertion is a backstop, not the mechanism.

### The other three considerations

- **RLS.** Identical either way in effort: one more table in the append-only
  policy loop (SELECT + INSERT only, no UPDATE/DELETE policy, so immutability is
  enforced by Postgres). A shared table would actually have been *worse* — the
  policies could no longer distinguish the two kinds of row if we ever wanted
  different access rules for payables.
- **PowerSync.** One extra `Table(...)` and one extra sync-rule line, both scoped
  on `store_id` exactly like the others. A shared table would have synced fine
  too; no advantage either way.
- **Migration risk.** `ledger_entries.customer_id` is `NOT NULL`. A party
  dimension means making it nullable and backfilling `party_type='customer'` on
  an **append-only, immutable** table — a table the app is forbidden to UPDATE
  and whose RLS has no UPDATE policy. Doable in a migration, but it means the
  one table we have promised never to rewrite would be rewritten. Adding a new
  table touches no existing row.

### What it costs

Two statement code paths and two repositories with the same shape. That
duplication is real, and it is the price paid deliberately: receivables and
payables are the same structure pointing in opposite directions, and keeping
them physically apart is what makes each one safe to change alone.

### Sign convention

Mirrors khata, read from the shop's side: **positive increases what the shop
OWES** this supplier (`purchase`, `opening`), negative decreases it (`payment`).
Payable = `Σ amount_paise`, one clean sum, exactly like khata outstanding. The
CHECK constraint enforces the signs per type, as on the other ledger.

### Third ledger, same rules

`supplier_ledger_entries` joins `ledger_entries` and `stock_movements` in
`AppendOnlyGuard.protectedTables`, so UPDATE/DELETE is refused at the executor
before it can reach the sync upload queue. Corrections are reversing entries
pointing at `source_id`. No `updated_at`, no `deleted_at`. CLAUDE.md §4 now
covers three ledgers, not two.

## 18. Payments are allocated to charges FIFO — derived, never stored
**Decided 2026-07-31.** Ageing a khata balance requires knowing *which charge*
each payment settled. The app does not know, because it never asked: payments are
recorded against the **account**, not against an invoice. A farmer hands over
₹2,000; they do not say which bill it clears. That is how a bahi-khata works and
it is not going to change.

So something has to decide, and the decision is **FIFO: the oldest open charge is
settled first**, with a payment spilling into the next charge when it more than
covers one.

### Why FIFO

- **It matches what shopkeepers already believe.** Ask any Kendra owner what a
  payment "goes against" and they will say the oldest bill. The alternative
  (newest-first / LIFO) would show a farmer's oldest debt ageing into 90+ while
  they are visibly paying every month — the numbers would look like an accusation.
- **It is the least generous reading that is still fair**, which matters because
  these numbers drive who gets a phone call. FIFO retires old debt as fast as
  possible, so nobody is chased for a bill they have effectively already paid.
- **It is explainable in one sentence at the counter**: "your ₹2,000 went against
  the oldest bill first." A shopkeeper who cannot explain a number will not trust
  it, and a number nobody trusts does not get acted on.

### Why it is derived and not stored

The allocation is recomputed from `ledger_entries` on every read
(`lib/features/khata/domain/aging.dart`, a pure function). Nothing about ageing
is persisted. This follows CLAUDE.md §4 — balances are always derived — and it
matters more here than usual: an allocation table would be a *second* source of
truth about money, one that could drift from the ledger after a reversal, a
back-dated entry, or a sync merge. Re-deriving means the ledger stays the only
thing that can be wrong.

The cost is CPU per read, over a few hundred entries per customer. That is
nothing, and it buys an invariant the tests assert directly: **buckets minus
unapplied credit always equals the plain ledger sum.** If those two ever disagree,
the code is wrong, not the data.

### The rules, precisely

- **Charges** are positive entries (`debit`, `opening`, positive `adjustment`).
  **Payments** are negative ones (`credit`, negative `adjustment`).
- Entries are ordered by `entry_date`, then `id`, so the result never depends on
  insertion order. A payment dated *before* a charge still pays it — farmers pay
  in advance before a season, and that money is theirs to spend on later charges.
- **Bucket boundaries are inclusive at the top**: exactly 30 days is `0–30`,
  exactly 60 is `31–60`, exactly 90 is `61–90`. Only strictly more than 90 is
  `90+`. A future-dated charge ages to 0, never negative.
- **Credit that cannot be matched to a charge is an advance**, reported
  separately and **never counted as overdue**. A customer holding an advance is
  not chased — the tests pin this, because it is the mistake that would most
  damage trust.
- **"Overdue" is configuration, not a constant** (`ConfigKeys.overdueAfterDays`,
  default 30). Some Kendras extend a whole season. CLAUDE.md §8.

### What we did NOT do

*Ask the shopkeeper to allocate each payment.* It is more accurate and it is what
accounting software does. Rejected: it puts a data-entry burden at the exact
moment a farmer is standing at the counter with cash, which is when the app must
be fastest. Revisit only if a shop asks for it.

## 19. Follow-up state is mutable, and deliberately not in the ledger
**Decided 2026-07-31.** Promise-to-pay dates and collection notes live in
`customer_followups`, a normal master-style table with `store_id`, timestamps and
soft-delete.

This is mutable data and that is correct: a promise that slips must be editable,
whereas a ledger row must never be (CLAUDE.md §4). Mixing them would have forced
one of two bad outcomes — either follow-up notes become immutable and the shop
accumulates a pile of stale promises it cannot correct, or `ledger_entries`
becomes updatable and the entire immutability guarantee collapses to serve a
sticky note.

One live row per customer (unique on `customer_id`): the shopkeeper tracks *the
next promise*, not a history of them. `test/collections_test.dart` asserts that
saving and clearing a follow-up leaves both the customer's outstanding balance
and the ledger row count untouched.

## 20. Write-off is a negative ledger movement, never a stock edit
**Decided 2026-07-31.** Expired or damaged stock cannot legally be sold, so it
has to leave sellable stock. It leaves by APPENDING a negative `write_off`
movement to `stock_movements` — never by editing a quantity and never by
deleting the receipt that brought it in (CLAUDE.md §4).

The reason this matters more here than elsewhere: the stock genuinely existed
and genuinely left, and an FCO inspector is entitled to see **both** halves of
that story. A mutable "adjust the number down" would erase the receipt; a delete
would erase the evidence entirely. The register must be able to answer "you
received 100 kg and hold 70 kg — where did 30 kg go?" with "destroyed on this
date, because expired".

Consequences, all asserted by `test/licences_writeoff_test.dart`:
- Written-off quantity leaves derived on-hand stock.
- It appears in the FCO register as an **issue**, exactly like a sale, rather
  than silently vanishing.
- `closing == derived on-hand` still holds with write-offs present — the
  identity that makes the register trustworthy is not weakened by this feature.
- The append-only guard still refuses UPDATE/DELETE on those rows.

A `reason` column was added to `stock_movements` (`expired` | `damaged` |
`sample` | `other`) rather than burying the reason in `note`. An inspector
asking where 50 kg went needs a reason code, not a sentence. The column is
nullable and additive — no existing row was rewritten, which matters on an
immutable table.

The UI refuses to write off more than the batch holds: derived stock going
negative is never a true statement about a shelf.

## 21. Licence alerts escalate, and billing warns rather than blocks
**Decided 2026-07-31.** Trading on a lapsed licence is an offence, so the alert
ladder is 60 / 30 / 7 days then expired (`licenceUrgency`, a pure function).
Expired and the final week get the `overdue` token; the earlier steps reuse
`nearExpiry`, so the colour says "act soon" before it says "act now".

The alert is a **full-width card above the day's takings on the dashboard**, not
a badge in a corner. A commercial number can wait; an offence cannot.

Two judgement calls worth recording:

**Billing warns, it does not block.** Selling a pesticide while the pesticide
licence has lapsed raises a confirmation with a "Record anyway" action. The
shopkeeper decides — they may be mid-renewal, or the customer may already be at
the counter — but they must not be *uninformed*. Blocking would also push the
sale off the books entirely, which is worse for the shop and worse for the
register than an informed, recorded sale.

**No licence on file is a data gap, not a proven offence.** The warning fires
only when a pesticide licence exists AND every one on file has lapsed. A shop
that has not yet entered its licences would otherwise be nagged on every single
pesticide sale, and an alert that fires constantly is an alert nobody reads.
Correspondingly, a licence with no expiry date recorded sorts last in the list
and does not raise an alarm — it is a prompt to fill in the date.

## 22. The two schema paths need different handling — and only one was implemented
**Fixed 2026-08-01.** `AppDatabase` runs over two very different substrates, and
until now only one of them had a schema-evolution story.

**Synced path (PowerSync owns the connection).** Nothing to do. Verified by
experiment, not assumed: `test_native/powersync_schema_evolution_test.dart` opens
a database with a one-table `Schema`, closes it, reopens with a two-table
`Schema`, and the new table is present, usable, and the old data is intact.
PowerSync reconciles its own local schema on every `initialize()`. Drift's
`onUpgrade` therefore **returns immediately** when `driftManagesSchema` is false —
touching PowerSync's tables from Drift would fight it.

**Local path (`driftManagesSchema: true` — the pilot's mode, plus dev and tests).**
Nothing else owns the schema, so Drift must both create *and* evolve it. This half
did not exist: `schemaVersion` stayed at `1` through migrations 0002-0004 and
`onUpgrade` was an empty block, so **every already-installed device would have
kept a v1 database** and thrown `SqliteException` the moment it touched
Suppliers, Collections or Licences.

The fix is `reconcileLocalSchema`, and it is deliberately **generic rather than a
per-version script**: it runs `createAll()` (which emits `CREATE TABLE IF NOT
EXISTS`) and then compares every table in `allTables` against `PRAGMA table_info`,
issuing `ADD COLUMN` for anything missing. A future table or column is picked up
by bumping `schemaVersion` alone, so the upgrade cannot drift out of step with the
table definitions the way a hand-written script does. It is additive only —
nothing is dropped, renamed or rewritten — which is what makes it safe to run over
a database holding real ledger rows.

It also runs from `beforeOpen` when the database was not just created, because a
file written before `schemaVersion` existed reports version 0 and never triggers
`onUpgrade` at all.

**Restore got the same hole and the same fix.** The validator's table list was
split in two: `_identifyingTables` (Phase-0 tables — their absence means the file
is not ours) and `_tablesAddedSinceV1`. A backup missing the second set is a
genuine backup from an older app version, so it now returns
`SnapshotVerdict.outdatedSchema` and the UI says *"This backup was made by an
older version of the app"* rather than implying the file is corrupt. Refusing is
the right answer: restoring it would put a v1 database under a v2 app.

**Why no test caught this:** every test built its database from scratch, where
`onCreate` runs and everything exists. `test/schema_upgrade_test.dart` now starts
from a deliberately old-shaped file — tables dropped, `user_version` wound back —
and asserts the tables and columns appear, that they are *usable* and not merely
present, and that pre-existing ledger rows survive unchanged.

## 23. Correction: append-only RLS makes a ledger UPDATE a no-op, not an error
**Measured 2026-08-01.** §3 says the ledgers' RLS "denies" UPDATE and DELETE.
Having now actually pushed an UPDATE at a live Postgres through PostgREST, the
precise behaviour is worth recording because it differs from that wording:

With **no UPDATE policy at all**, RLS makes zero rows visible to the statement, so
the UPDATE matches nothing and PostgREST returns **success with nothing changed** —
not `42501`. The round-trip test prints `accepted-but-no-op` and asserts the row's
`amount_paise` is unchanged server-side.

The guarantee that matters is intact and now proven end-to-end: **an append-only
row cannot be altered through the app's credentials**. Two practical consequences:

- It is *safer* than an error for the sync queue: a stray UPDATE that somehow
  reached the upload queue would be acked rather than retried forever, so the
  queue cannot jam. The test asserts a normal write still uploads immediately
  afterwards.
- It is *quieter* than an error, so nothing surfaces server-side if a client bug
  starts emitting ledger UPDATEs. The client-side `AppendOnlyGuard` remains the
  component that makes such a bug loud, and is therefore not redundant with RLS —
  the two do different jobs.

## 24. Staff roles: what the DATABASE refuses vs what the UI merely hides
**Decided and measured 2026-08-02.** The brief for this slice named the trap
directly: *"a UI-only check is cosmetic — a biller with a sync session could
still read khata off the sync stream."* That is exactly right, and it is why the
answer has three layers, not one.

### The three layers, and what each is actually worth

| Layer | Where | Stops | Worth |
|---|---|---|---|
| Section gating + hidden controls | `AppShell`, screens | Mistakes | Nothing against a modified client |
| `requirePermission` in services | `core/auth/permissions.dart` | Bugs, and every write on an **offline** device | An in-process check — see "Offline" below |
| **RLS + sync-rule buckets** | `supabase/migrations/0005`, `powersync/sync_rules.yaml` | Everything, including a hand-rolled HTTP client | The only real boundary |

Only the third survives someone who stops using our app. The first two exist
because they are the only ones that exist *offline*, and because a shopkeeper's
biller should not have to be refused by a server to be told "not you".

### At the DATABASE level, per default role

`role_permissions` is a store-scoped, synced table (CLAUDE.md §8 — the matrix is
data, and a shop edits it). `store_user_permissions` is a trigger-maintained
projection of `store_users ⋈ role_permissions`; `has_perm(store, perm)` reads it,
and every policy below asks that one question.

| | owner | biller | viewer |
|---|---|---|---|
| `sales`, `sale_items` write | ✅ | ✅ | ❌ |
| `ledger_entries` INSERT `debit` | ✅ | ✅ | ❌ |
| `ledger_entries` INSERT `credit` (payment) | ✅ | **❌** | ❌ |
| `ledger_entries` INSERT `adjustment` (reversal) | ✅ | **❌** | ❌ |
| `ledger_entries` INSERT `opening` | ✅ | ❌ | ❌ |
| `ledger_entries` / `payments` SELECT | ✅ | ✅ | **✅ (see below)** |
| `payments` write | ✅ | **❌** | ❌ |
| `stock_movements` INSERT `purchase_in` | ✅ | ✅ | ❌ |
| `stock_movements` INSERT `write_off` | ✅ | **❌** | ❌ |
| `settings`, `licenses` write | ✅ | ❌ | ❌ |
| `role_permissions`, `staff` write | ✅ | ❌ | ❌ |
| ANY `UPDATE`/`DELETE` on the ledgers | ❌ | ❌ | ❌ |

The three bolded refusals are the role. A biller sells on credit all day and
cannot mark one rupee of it collected.

Note the granularity: a biller may write to `ledger_entries` and to
`stock_movements` — the refusal is keyed on the **row's own `type`**, via
`ledger_entry_perm(type)` / `stock_movement_perm(type)` in the policy's `WITH
CHECK`. Table-level grants could not express "sell on credit but never take
payment", because both are rows in the same table.

### Where the database is deliberately MORE permissive than the UI

**A viewer holds `reports.view` and not `khata.view`.** In the app that means no
Khata section at all — "reports only", as specified. At the database level they
can still `SELECT ledger_entries`, because the outstanding, aging and collections
reports **are** those rows read a particular way (§10: reports are read-models,
not stored tables). There is no aggregate the server could hand them instead.

This is a real divergence and we are not going to describe it as anything else. A
shop that wants a role genuinely barred from the khata revokes `reports.view`
too; the rows then stop arriving, and those reports go empty for that role. The
native suite asserts both halves — a viewer's read succeeds, and a role stripped
of both permissions receives **zero** ledger rows over the sync stream.

### The sync stream is a second door, and it needed its own lock

PowerSync's replicator connects to Postgres as a privileged user and **does not
go through RLS**. So RLS alone would have left the exact hole the brief named.
`powersync/sync_rules.yaml` therefore splits the khata-bearing tables into their
own permission-scoped buckets, whose parameter query reads
`store_user_permissions`.

Two things that cost real time and are worth recording:

- **A parameter query cannot express "or".** `permission IN ('khata.view',
  'reports.view')` is rejected outright — *"list not supported here"* — and takes
  the whole replicator down, so the failure mode is a dead sync service, not a
  permissive one. The fix is two bucket definitions carrying the same rows, one
  per permission. Overlapping buckets are fine; a client in both gets each row
  once.
- **Parameter queries read a single table**, which is why the
  `store_user_permissions` projection exists at all rather than a join in the
  rule. It is derived and rebuildable (`rebuild_store_user_permissions()`), so it
  is a cache, not a second source of truth — the same discipline §4 applies to
  ledger balances.

### Offline: what "enforcement" honestly means with no server

A shop laptop with no backend configured is a supported, normal way to run this
app (§9: the sign-in gate is dismissible; the local DB is the source of truth).
There is no server there to refuse anything. So, plainly:

- **Offline, role enforcement is local PIN gating and in-process permission
  checks. It is not a security boundary.** Anyone with the laptop and a SQLite
  browser can read and write the file directly. We are not going to pretend
  otherwise, and the role-matrix screen says so on the screen itself
  (`roleMatrixOfflineNote`).
- What it *does* buy, which is what the shopkeeper actually asked for: the wrong
  person cannot take a payment by accident, and every row says who wrote it.
- PINs are PBKDF2-HMAC-SHA256 with a per-staff salt (100k iterations,
  `core/auth/pin_hasher.dart`). That protects the PIN at rest; it does not make a
  4-digit PIN strong, and nothing could.
- The moment the device syncs, the server applies the same matrix — and a write
  the local check let through but the policy refuses is rejected on upload.

### One cloud session, several people: the shared-laptop reality

`SessionController` owns the **cloud** session (Supabase + PowerSync).
`StaffSession` owns the **local** one (who is at the counter). They are separate
on purpose: a shop switches staff twenty times a day and signs into Supabase
approximately never, so coupling them would mean a full sign-out/sign-in cycle
per bill — the thing the brief explicitly ruled out.

The consequence has to be stated: **on a shared laptop the server sees the
laptop's role, not the PIN-switched one.** If the machine is signed in as the
owner's cloud account, a PIN-switched biller's writes reach Postgres with owner
rights, and only the local check stopped them. Server-side role enforcement is
therefore real **per cloud account**, which means:

- Give each staff member who needs their own privileges their own Supabase login
  and their own `store_users` row (link it via `staff.auth_user_id`). Then both
  halves agree.
- A single shared login is a deliberate trade: fast switching and honest
  attribution, with local-only gating. Fine for one counter in one room; not fine
  for a device you would not hand the owner's password to.

### Attribution

Every sale, payment, write-off, purchase and ledger row carries `staff_id`.

- On the three append-only ledgers it is immutable for free — those rows can
  never be updated at all.
- On the mutable documents (`sales`, `payments`, `purchases`,
  `supplier_payments`) a trigger makes it **write-once**: setting it on a row that
  had none is allowed (a shop adopting staff mid-season), changing it is not. Not
  even an owner may rewrite who rang up a bill; the native suite asserts the
  refusal and that unrelated edits to the same row still work.
- `NULL` means **no staff was configured**, not "unknown person". A shop that
  never opens the Staff screen keeps running exactly as before — every permission
  answers yes, no lock screen appears, and rows carry no name. That path is
  covered by its own tests, because not breaking it is a requirement.
- Surfaced on the customer statement (`recordedBy`) and as a column in the day
  book, which is where "who took that ₹4,000 on Tuesday" actually gets asked.

### Two bugs this slice found by running things

- `WITH deleted AS (DELETE …) INSERT … ON CONFLICT DO NOTHING` **silently
  produces an empty table.** Every sub-statement of a data-modifying CTE sees the
  same snapshot, so the INSERT's conflict arbiter still sees the rows the DELETE
  is removing and skips all of them. The projection functions are plpgsql with
  sequential statements for this reason, with the explanation inline so the
  tempting rewrite does not come back.
- `tools/local-backend/setup.sh` applied **only `0001_init.sql`**, so the local
  stack had been running behind the repo. It now replays the whole migration
  folder in order on every run, and every migration was made re-appliable
  (`drop policy if exists` before each `create policy`) to allow that.

## 25. Staff advances are a fourth ledger, and payroll is out of scope
**Decided 2026-08-02.** A Krishi Kendra hands its staff money ahead of wages and
tracks it on the back of a calendar. That is worth building. Payroll is not.

### What was built, and what was refused

**In:** advance given, repayment/adjustment, running balance, per-employee
statement, store total. One table, four entry types, integer paise.

**Out, and to stay out:** attendance, leave, salary structures, payslips,
statutory deductions (PF/ESI/TDS). Not "later" — a different product. Payroll in
India means statutory filing, and a half-built version of that is worse than
none, because a shopkeeper would trust it. The scope is stated three times where
someone might be tempted to extend it: the domain file, the table doc comment,
and the migration header.

The one thing a shop will ask for and not get is "deduct this advance from next
month's salary automatically". That requires knowing what the salary is, which
is payroll. The honest version is what is built: record the repayment when the
wages are actually paid.

### Why a fourth TABLE, not a party column on `ledger_entries`

Exactly the argument §17 made for the supplier ledger, and it did not get weaker
by being made twice. An advance to Ramesh is not udhaar owed by a farmer. If
both lived in one table with a `party_type` discriminator, then every khata
query would be one forgotten `WHERE party_type = 'customer'` away from telling a
farmer he owes his shopkeeper's staff advances.

Four tables mean that class of bug is not *avoided*, it is *unrepresentable*.
`test/staff_advance_test.dart` asserts it directly: an advance and a repayment
move the employee's balance and leave the customer's outstanding and the
supplier's payable byte-identical.

Cost: a fourth near-identical repository, and a fourth entry in the guard, the
backup, the sync rules and the RLS block. Paid knowingly, twice now.

### Same discipline as the other three (CLAUDE.md §4)

- Append-only. No `updated_at`, no `deleted_at`, INSERT+SELECT policies only.
- The balance is `Σ amount_paise`, derived on read. A test asserts no `balance`
  column exists, the way the khata and stock tests do.
- Corrections are opposite-signed `adjustment` rows pointing at what they
  reversed. `AppendOnlyGuard` covers the table locally; RLS covers it remotely.
- Signs read from the shop's side, matching all three siblings: **positive =
  outstanding**. An advance and an opening are positive, a repayment negative,
  enforced by a CHECK constraint rather than by convention.
- Over-repayment yields a **negative** balance rather than a clamped zero. The
  shop genuinely owes that employee ₹200 and the ledger should say so.

### Two names on every row

`staff_id` is who *received* the advance; `recorded_by_staff_id` is who *handed
it over*. A ledger that records only one of them answers half the question a
shopkeeper asks it — "who gave Ramesh that ₹2,000?" is the whole point of
writing it down.

### Wage data is read-gated, unlike the payables ledger

The supplier ledger is readable by any store member; this one is not. What the
shop pays its people, and who is carrying an advance, is not something a biller
at the counter needs. So `staff_advance_entries` takes `staff_advance.manage`
for **SELECT** as well as INSERT, and gets its own permission-scoped PowerSync
bucket so the rows never reach that device at all. Both halves are asserted
against the live stack: a biller's read comes back empty, and a role without the
permission receives zero advance rows over the sync stream.

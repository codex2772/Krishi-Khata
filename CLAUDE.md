# CLAUDE.md — Krishi Khata engineering invariants

Software for fertilizer & agri-input retail stores (Krishi Kendras) in India.
Full product/technical spec: **`docs/PLAN.md`**. Read it before any task.

These invariants are **NON-NEGOTIABLE**. Every task must obey them. If a request
appears to conflict with one, stop and flag it rather than silently breaking it.

---

## 1. Money is integer paise — never floats

- All monetary amounts are stored and computed as **integer paise** (`int`). 100 paise = ₹1.
- **Never** use `double`/`float` for money. Never store rupee decimals.
- Rupee formatting (`₹1,23,456.78`, Indian grouping) happens **only at the display edge**
  via `lib/core/money/money.dart` (`Money.format()`), never in storage or business logic.
- Parse user rupee input through `Money.parseRupees()` — it rejects >2 decimal places.
- Money math uses the `Money` value type (`+`, `-`, comparisons). Do not do raw `int` paise
  arithmetic scattered across the codebase.

## 2. Quantities are scaled fixed-decimal — never floats

- Quantities are **integer milli-units** (3 decimal places, `scale = 1000`) via
  `lib/core/money/quantity.dart` (`Quantity`). Never `double`.
- A product sells in **whole packs (bags) AND loose base units (e.g. 2.5 kg)**. Both are
  represented in milli-units of the product's **base unit**, so `2 bags` and `2.5 kg`
  reconcile **exactly** with integer math. Pack→base conversion uses the product's
  integer `pack_size` (in base-unit milli); no floats anywhere in the chain.

## 3. One rounding rule, applied everywhere

- Canonical rule: **round half away from zero** to the smallest unit (paise), implemented
  once in `lib/core/money/rounding.dart` (`Rounding.divRound`). Use it for every line
  amount, every tax component, and the final round-off. Do not hand-roll rounding.
- Line amount = `divRound(qtyMilli * unitPricePaise, 1000)`.
- GST rates are stored as **integer basis points** (5% = `500`), never floats. Tax =
  `divRound(taxable * rateBp, 10000)`. CGST/SGST split so the two halves **sum exactly**
  (`cgst = divRound(gst, 2); sgst = gst - cgst`).
- A GST invoice carries a **round-off line**: payable is rounded to the nearest whole rupee
  and the delta (±) is booked as `round_off`. `sum(lines) + gst + round_off == payable`,
  always. See `Rounding.billRoundOff`.

## 4. The append-only ledgers are the immutable backbone

Four of them, all **event-sourced, append-only, IMMUTABLE**:

| Table | Records | Balance |
|---|---|---|
| `ledger_entries` | khata / customer credit | `Σ amount_paise` per customer |
| `stock_movements` | inventory / FCO register | `Σ qty_delta_milli` per product/batch |
| `supplier_ledger_entries` | payables to distributors | `Σ amount_paise` per supplier |
| `staff_advance_entries` | staff salary advances | `Σ amount_paise` per staff member |

Each party gets its OWN TABLE, never a `party_type` column on a shared one — so a
query that sums one can never see another's rows even by accident
(docs/DECISIONS.md §17, §25). A fifth ledger follows the same rule and must be
added to all of: the Drift table, the PowerSync schema, the Postgres DDL,
`AppendOnlyGuard.protectedTables`, the backup CSVs, and the sync rules.

All four share these rules:

- **Never `UPDATE`** a row in these tables. **Never soft-delete** a row in these tables.
- A mistake is corrected by **appending a new reversing/adjustment entry**, never by
  editing history.
- Immutability is enforced at the DB layer too: in Postgres these tables have **only
  INSERT + SELECT** RLS policies (no UPDATE/DELETE policy ⇒ blocked). Keep it that way.
- **Balances are always DERIVED** (`SUM`), never stored as a mutable field:
  - See the table above for each ledger's derivation. Signs are consistent across all
    four: **positive = outstanding** (what the other party owes, or stock coming in).
  - A cached balance is allowed only as a rebuildable projection of the ledger — never the
    source of truth.

## 5. Opening balances are ledger entries, not columns

- A customer's opening balance is a `ledger_entries` row of `type = 'opening'`.
- There is **no `opening_balance` / `balance` column** on `customers` (or any master table).
  One source of truth: the ledger.

## 6. Soft-delete: master tables only, never the ledgers

- Master tables (`products`, `customers`, `suppliers`, `product_batches`, `licenses`,
  `staff`, …) use `deleted_at` for soft-delete; queries filter it out.
- The four ledgers (§4) are **never** soft-deleted, and have no `deleted_at` column
  to soft-delete with.

## 7. Every table carries the standard columns from day one

Every synced table has, from creation:
- `id` (text UUID, client-generated),
- `store_id` (text UUID) — **multi-store-ready** even though day one is single-store,
- `created_at`, `updated_at` (text, ISO-8601 UTC).

Master tables additionally have `deleted_at` (nullable). PowerSync owns the upload/dirty
queue (`ps_crud`), so we do **not** add app-managed sync flags that would duplicate it —
`created_at`/`updated_at` are the app-level sync metadata.

## 8. No hardcoded rates, HSN, or business rules

- **Zero** hardcoded GST rates, HSN codes, or business rules in widgets/logic.
- All of it lives in the **`settings`/config table** and is read at runtime via
  `lib/core/config/config_service.dart`. Seeded values are **placeholders to confirm**,
  not truth. Regulations change; the schema must not.

## 9. Bilingual (en + hi) from day one — no hardcoded UI strings

- Every user-facing string comes from ARB via generated `AppLocalizations`
  (`lib/l10n/app_en.arb`, `app_hi.arb`). **Never** hardcode a display string in a widget.
- Architected for more languages (Marathi, Telugu, Punjabi …) by adding ARB files only.

## 10. Offline-safe invoice numbers

- Invoice numbers must be unique under **offline multi-device** operation. Scheme:
  `<prefix>-<deviceCode>-<seq>` where `deviceCode` is a short stable per-device code and
  `seq` is a device-local monotonic counter (a **local-only**, non-synced table). Different
  devices never collide because `deviceCode` differs; the server may additionally assign a
  canonical display number on sync. Designed now even though MVP is single-device. See
  `lib/core/ids/`.

---

## Architecture quick map
- **Local DB = source of truth** (offline-first). SQLite via **Drift**, but the SQLite
  connection is **owned by PowerSync** — Drift wraps it via `drift_sqlite_async`. Drift does
  **not** create tables or run schema migrations; the **PowerSync `Schema`**
  (`lib/data/sync/powersync_schema.dart`) is the local schema source of truth, and the
  **Postgres DDL** (`supabase/migrations/`) is the server source of truth. Keep the three
  in sync by hand when adding a column.
- **Sync**: PowerSync (SQLite ⇄ Supabase Postgres). Backend connector in
  `lib/data/sync/connector.dart`; bucket rules in `powersync/sync_rules.yaml`.
- **RLS**: every Postgres table is row-level-security'd on `store_id` via `store_users`
  membership.

## Toolchain commands (must be run by a developer with Flutter installed)
```
flutter create . --platforms=windows,android   # backfill native runners (does not touch lib/)
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # Drift + l10n codegen
dart test                                       # pure-Dart unit tests (money/qty/rounding)
flutter test integration_test/sync_smoke_test.dart   # needs live Supabase + PowerSync creds
```

-- Supplier ledger — the payables side of the shop.
--
-- A THIRD append-only ledger, deliberately parallel to `ledger_entries` rather
-- than a party dimension added to it. See docs/DECISIONS.md §17 for the full
-- reasoning; the short version is that khata queries must be structurally
-- incapable of seeing supplier rows, not merely careful to filter them out.
--
-- Same immutability contract as the other two ledgers (CLAUDE.md §4): no
-- updated_at, no deleted_at, and only INSERT + SELECT policies below.

create table if not exists supplier_ledger_entries (
  id           uuid primary key default gen_random_uuid(),
  store_id     uuid not null,
  supplier_id  uuid not null,
  entry_date   text not null,
  type         text not null,
  amount_paise integer not null,
  source_type  text not null,
  source_id    uuid,
  note         text,
  created_at   timestamptz not null default now(),
  -- Sign convention mirrors the khata ledger, read from the shop's side:
  -- positive INCREASES what the shop owes this supplier (a credit purchase, or
  -- an opening payable), negative DECREASES it (a payment out). Adjustment (a
  -- reversal) may be either sign but never zero.
  constraint supplier_ledger_type_ck
    check (type in ('purchase', 'payment', 'opening', 'adjustment')),
  constraint supplier_ledger_type_sign_ck check (
    amount_paise <> 0
    and (type <> 'purchase' or amount_paise > 0)
    and (type <> 'opening'  or amount_paise > 0)
    and (type <> 'payment'  or amount_paise < 0)
  )
);

-- Payments made TO a supplier. The document; the ledger above is the truth.
create table if not exists supplier_payments (
  id           uuid primary key default gen_random_uuid(),
  store_id     uuid not null,
  supplier_id  uuid not null,
  payment_date text not null,
  amount_paise integer not null check (amount_paise > 0),
  method       text not null,
  note         text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz
);

-- Purchases can now be on credit, which is what creates a payable.
alter table purchases
  add column if not exists payment_type text not null default 'cash',
  add column if not exists amount_paid_paise integer not null default 0;

create index if not exists idx_supplier_ledger_supplier
  on supplier_ledger_entries (supplier_id);
create index if not exists idx_supplier_ledger_store
  on supplier_ledger_entries (store_id);
create index if not exists idx_supplier_payments_supplier
  on supplier_payments (supplier_id);

-- supplier_payments is an ordinary transaction table: full CRUD for members.
alter table supplier_payments enable row level security;
drop policy if exists supplier_payments_rw on supplier_payments;
create policy supplier_payments_rw on supplier_payments
  for all
  using (public.is_store_member(store_id))
  with check (public.is_store_member(store_id));

-- The ledger gets ONLY select + insert, exactly like the other two. With no
-- update/delete policy, those operations are denied under RLS — immutability
-- enforced by the database, not by convention.
alter table supplier_ledger_entries enable row level security;
drop policy if exists supplier_ledger_entries_select on supplier_ledger_entries;
create policy supplier_ledger_entries_select on supplier_ledger_entries
  for select using (public.is_store_member(store_id));
drop policy if exists supplier_ledger_entries_insert on supplier_ledger_entries;
create policy supplier_ledger_entries_insert on supplier_ledger_entries
  for insert with check (public.is_store_member(store_id));

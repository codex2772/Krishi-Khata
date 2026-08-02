-- Krishi Khata — initial Postgres schema (server source of truth).
-- Mirrors lib/data/sync/powersync_schema.dart and the Drift tables.
-- Money = integer paise, quantity = integer milli, gst rate = integer bps.
-- Every table is store-scoped and row-level-security'd (CLAUDE.md §7).

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Store membership + RLS helper
-- ---------------------------------------------------------------------------
create table if not exists store_users (
  user_id  uuid not null references auth.users (id) on delete cascade,
  store_id uuid not null,
  role     text not null default 'owner',
  primary key (user_id, store_id)
);

-- Membership check used by every policy. SECURITY DEFINER so it can read
-- store_users regardless of the caller's own RLS.
create or replace function public.is_store_member(p_store uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from store_users su
    where su.store_id = p_store and su.user_id = auth.uid()
  );
$$;

-- ---------------------------------------------------------------------------
-- Master tables
-- ---------------------------------------------------------------------------
create table if not exists stores (
  id           uuid primary key default gen_random_uuid(),
  name         text not null,
  gstin        text,
  gst_scheme   text not null default 'regular',
  fco_license  text,
  address      text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz
);

create table if not exists products (
  id                         uuid primary key default gen_random_uuid(),
  store_id                   uuid not null,
  name                       text not null,
  name_hi                    text,
  category                   text not null,
  hsn_code                   text,
  barcode                    text,
  gst_rate_bp                integer not null,
  unit                       text not null,
  pack_size_milli            integer,
  mrp_paise                  integer,
  sale_price_paise           integer,
  reorder_level_milli        integer,
  requires_pesticide_license boolean not null default false,
  is_subsidized_fertilizer   boolean not null default false,
  created_at                 timestamptz not null default now(),
  updated_at                 timestamptz not null default now(),
  deleted_at                 timestamptz
);

create table if not exists product_batches (
  id                   uuid primary key default gen_random_uuid(),
  store_id             uuid not null,
  product_id           uuid not null,
  batch_number         text not null,
  mfg_date             text,
  expiry_date          text,
  purchase_price_paise integer,
  supplier_id          uuid,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  deleted_at           timestamptz
);

create table if not exists customers (
  id         uuid primary key default gen_random_uuid(),
  store_id   uuid not null,
  name       text not null,
  phone      text,
  village    text,
  notes      text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create table if not exists suppliers (
  id         uuid primary key default gen_random_uuid(),
  store_id   uuid not null,
  name       text not null,
  phone      text,
  gstin      text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create table if not exists licenses (
  id          uuid primary key default gen_random_uuid(),
  store_id    uuid not null,
  type        text not null,
  number      text not null,
  issued_date text,
  expiry_date text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

-- ---------------------------------------------------------------------------
-- Transaction documents
-- ---------------------------------------------------------------------------
create table if not exists purchases (
  id                  uuid primary key default gen_random_uuid(),
  store_id            uuid not null,
  supplier_id         uuid,
  supplier_invoice_no text,
  purchase_date       text not null,
  total_paise         integer not null,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  deleted_at          timestamptz
);

create table if not exists purchase_items (
  id               uuid primary key default gen_random_uuid(),
  store_id         uuid not null,
  purchase_id      uuid not null,
  product_id       uuid not null,
  batch_id         uuid,
  qty_milli        integer not null,
  unit_price_paise integer not null,
  gst_rate_bp      integer not null,
  line_total_paise integer not null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz
);

create table if not exists sales (
  id                uuid primary key default gen_random_uuid(),
  store_id          uuid not null,
  invoice_no        text not null,
  customer_id       uuid,
  sale_date         text not null,
  payment_type      text not null,
  subtotal_paise    integer not null,
  gst_paise         integer not null,
  round_off_paise   integer not null,
  payable_paise     integer not null,
  amount_paid_paise integer not null,
  pos_txn_id        text,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz
);

create table if not exists sale_items (
  id               uuid primary key default gen_random_uuid(),
  store_id         uuid not null,
  sale_id          uuid not null,
  product_id       uuid not null,
  batch_id         uuid,
  qty_milli        integer not null,
  unit_price_paise integer not null,
  gst_rate_bp      integer not null,
  taxable_paise    integer not null,
  gst_paise        integer not null,
  line_total_paise integer not null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz
);

create table if not exists payments (
  id           uuid primary key default gen_random_uuid(),
  store_id     uuid not null,
  customer_id  uuid not null,
  payment_date text not null,
  amount_paise integer not null,
  method       text not null,
  note         text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz
);

-- ---------------------------------------------------------------------------
-- The two APPEND-ONLY ledgers (CLAUDE.md §4). No updated_at, no deleted_at.
-- Immutability is enforced below: only INSERT + SELECT policies exist.
-- ---------------------------------------------------------------------------
create table if not exists ledger_entries (
  id           uuid primary key default gen_random_uuid(),
  store_id     uuid not null,
  customer_id  uuid not null,
  entry_date   text not null,
  type         text not null,
  amount_paise integer not null,
  source_type  text not null,
  source_id    uuid,
  note         text,
  created_at   timestamptz not null default now(),
  -- Guard: type must be a known kind, and its sign must match (CLAUDE.md §4).
  -- debit/opening are positive (increase what the customer owes), credit is
  -- negative (payment reduces it); adjustment (a reversal) may be either sign
  -- but never zero.
  constraint ledger_type_ck check (type in ('debit', 'credit', 'opening', 'adjustment')),
  constraint ledger_type_sign_ck check (
    amount_paise <> 0
    and (type <> 'debit' or amount_paise > 0)
    and (type <> 'opening' or amount_paise > 0)
    and (type <> 'credit' or amount_paise < 0)
  )
);

create table if not exists stock_movements (
  id              uuid primary key default gen_random_uuid(),
  store_id        uuid not null,
  product_id      uuid not null,
  batch_id        uuid,
  movement_date   text not null,
  type            text not null,
  qty_delta_milli integer not null,
  source_type     text not null,
  source_id       uuid,
  note            text,
  created_at      timestamptz not null default now()
);

-- Runtime config (CLAUDE.md §8). No hardcoded rates anywhere in the app.
create table if not exists settings (
  id         uuid primary key default gen_random_uuid(),
  store_id   uuid not null,
  key        text not null,
  value      text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (store_id, key)
);

-- ---------------------------------------------------------------------------
-- Indexes
-- ---------------------------------------------------------------------------
create index if not exists idx_products_store       on products (store_id);
create index if not exists idx_products_barcode      on products (barcode);
create index if not exists idx_batches_product      on product_batches (product_id);
create index if not exists idx_customers_store      on customers (store_id);
create index if not exists idx_sales_store_date     on sales (store_id, sale_date);
create index if not exists idx_sales_customer       on sales (customer_id);
create index if not exists idx_sale_items_sale      on sale_items (sale_id);
create index if not exists idx_payments_customer    on payments (customer_id);
create index if not exists idx_ledger_customer      on ledger_entries (customer_id);
create index if not exists idx_ledger_store         on ledger_entries (store_id);
create index if not exists idx_stock_product        on stock_movements (product_id);
create index if not exists idx_stock_batch          on stock_movements (batch_id);

-- ---------------------------------------------------------------------------
-- Row-Level Security
-- ---------------------------------------------------------------------------
-- Every policy below is dropped before it is created, so this file can be
-- re-applied over a live database. `tools/local-backend/setup.sh` replays the
-- whole migration folder in order on every run; a migration that cannot be
-- replayed makes that impossible and is how the local stack silently drifted
-- behind the repo once already.
--
-- NOTE the blanket member policies here are REPLACED by role-aware ones in
-- 0005. Replaying the folder in order lands on 0005's version, which is the
-- correct end state.
alter table store_users enable row level security;
drop policy if exists store_users_self on store_users;
create policy store_users_self on store_users
  for select using (user_id = auth.uid());

-- Full CRUD (store members) for master + transaction tables.
do $$
declare t text;
begin
  foreach t in array array[
    'products','product_batches','customers','suppliers','licenses',
    'purchases','purchase_items','sales','sale_items','payments','settings'
  ] loop
    execute format('alter table %I enable row level security;', t);
    execute format('drop policy if exists %1$s_rw on %1$I;', t);
    execute format($f$
      create policy %1$s_rw on %1$I
      for all
      using (public.is_store_member(store_id))
      with check (public.is_store_member(store_id));
    $f$, t);
  end loop;
end $$;

-- stores: keyed on the row's own id.
alter table stores enable row level security;
drop policy if exists stores_rw on stores;
create policy stores_rw on stores
  for all
  using (public.is_store_member(id))
  with check (public.is_store_member(id));

-- Append-only ledgers: ONLY select + insert. No update/delete policy exists,
-- so under RLS those operations are denied — immutability enforced by the DB.
do $$
declare t text;
begin
  foreach t in array array['ledger_entries','stock_movements'] loop
    execute format('alter table %I enable row level security;', t);
    execute format('drop policy if exists %1$s_select on %1$I;', t);
    execute format('drop policy if exists %1$s_insert on %1$I;', t);
    execute format($f$
      create policy %1$s_select on %1$I
      for select using (public.is_store_member(store_id));
    $f$, t);
    execute format($f$
      create policy %1$s_insert on %1$I
      for insert with check (public.is_store_member(store_id));
    $f$, t);
  end loop;
end $$;

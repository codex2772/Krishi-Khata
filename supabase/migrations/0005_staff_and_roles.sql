-- Staff, roles and SERVER-SIDE access control.
--
-- The point of this migration is that the role checks are not decoration. Before
-- it, every store member had identical rights and the only thing standing
-- between a biller and the khata was a hidden button — which a device holding a
-- valid sync session simply ignores. After it, the DATABASE refuses.
--
-- Three moving parts:
--   1. `role_permissions` — the role → permission matrix, as store-scoped DATA
--      (CLAUDE.md §8). Editing it changes what the server refuses.
--   2. `store_user_permissions` — a rebuildable PROJECTION of
--      store_users ⋈ role_permissions, maintained by triggers. It exists because
--      PowerSync sync-rule parameter queries read a single table and cannot
--      join, and because a single indexed lookup is the right shape for a
--      policy that runs on every row.
--   3. Role-aware RLS on every table, replacing the blanket
--      `is_store_member()` policies from 0001.
--
-- Plus `staff_id` attribution on every document and every ledger row, with a
-- trigger that makes it write-once even on the mutable documents.

-- ---------------------------------------------------------------------------
-- 1. The role matrix
-- ---------------------------------------------------------------------------
create table if not exists role_permissions (
  id         uuid primary key default gen_random_uuid(),
  store_id   uuid not null,
  role       text not null,
  permission text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (store_id, role, permission)
);

create index if not exists idx_role_permissions_lookup
  on role_permissions (store_id, role, permission);

-- Staff roster. Mirrors lib/data/local/tables/staff.dart.
-- NOT an account: `auth_user_id` links a staff row to a Supabase login when one
-- exists, but the role the SERVER enforces is always store_users.role.
create table if not exists staff (
  id           uuid primary key default gen_random_uuid(),
  store_id     uuid not null,
  name         text not null,
  phone        text,
  role         text not null,
  is_active    boolean not null default true,
  pin_hash     text,
  pin_salt     text,
  auth_user_id uuid references auth.users (id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz
);

create index if not exists idx_staff_store on staff (store_id);

-- ---------------------------------------------------------------------------
-- 2. The permission projection + its triggers
-- ---------------------------------------------------------------------------
-- Derived, never authored. Rebuildable from store_users ⋈ role_permissions at
-- any time (see rebuild_store_user_permissions below) — the same discipline the
-- ledger balances follow (CLAUDE.md §4): a cache is allowed only when it can be
-- reconstructed from the source of truth.
create table if not exists store_user_permissions (
  user_id    uuid not null,
  store_id   uuid not null,
  permission text not null,
  primary key (user_id, store_id, permission)
);

create index if not exists idx_sup_lookup
  on store_user_permissions (user_id, permission);

-- NOTE both functions below are plpgsql with SEQUENTIAL statements, not a
-- `WITH deleted AS (DELETE …) INSERT …` one-liner. That shorter form is wrong
-- here and fails silently: every sub-statement of a data-modifying CTE sees the
-- same snapshot, so the INSERT's ON CONFLICT arbiter still sees the rows the
-- DELETE is removing, skips all of them, and leaves the table EMPTY. The
-- symptom is a member with no permissions and a server that refuses everything —
-- caught while provisioning the local stack, kept written down here so the
-- tempting rewrite does not come back.
create or replace function public.rebuild_store_user_permissions()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from store_user_permissions;
  insert into store_user_permissions (user_id, store_id, permission)
  select su.user_id, su.store_id, rp.permission
  from store_users su
  join role_permissions rp
    on rp.store_id = su.store_id and rp.role = su.role
  on conflict do nothing;
end $$;

-- Re-expand one (user, store) pair. Cheap: a member holds at most a dozen rows.
create or replace function public.refresh_store_user(p_user uuid, p_store uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from store_user_permissions
  where user_id = p_user and store_id = p_store;

  insert into store_user_permissions (user_id, store_id, permission)
  select su.user_id, su.store_id, rp.permission
  from store_users su
  join role_permissions rp
    on rp.store_id = su.store_id and rp.role = su.role
  where su.user_id = p_user and su.store_id = p_store
  on conflict do nothing;
end $$;

create or replace function public.tg_store_users_refresh()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    delete from store_user_permissions
    where user_id = old.user_id and store_id = old.store_id;
    return old;
  end if;
  if tg_op = 'UPDATE' and (old.user_id, old.store_id) is distinct from (new.user_id, new.store_id) then
    delete from store_user_permissions
    where user_id = old.user_id and store_id = old.store_id;
  end if;
  perform public.refresh_store_user(new.user_id, new.store_id);
  return new;
end $$;

drop trigger if exists store_users_refresh on store_users;
create trigger store_users_refresh
  after insert or update or delete on store_users
  for each row execute function public.tg_store_users_refresh();

-- A matrix edit re-expands every member of that store. Coarse on purpose: the
-- matrix changes when a shopkeeper opens a settings screen, not per bill.
create or replace function public.tg_role_permissions_refresh()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare r record;
begin
  for r in
    select distinct user_id, store_id from store_users
    where store_id = coalesce(new.store_id, old.store_id)
  loop
    perform public.refresh_store_user(r.user_id, r.store_id);
  end loop;
  return coalesce(new, old);
end $$;

drop trigger if exists role_permissions_refresh on role_permissions;
create trigger role_permissions_refresh
  after insert or update or delete on role_permissions
  for each row execute function public.tg_role_permissions_refresh();

-- ---------------------------------------------------------------------------
-- 3. The policy helpers
-- ---------------------------------------------------------------------------
-- The single question every policy asks. SECURITY DEFINER so it reads the
-- projection regardless of the caller's own RLS, STABLE so it is evaluated once
-- per statement rather than per row.
create or replace function public.has_perm(p_store uuid, p_perm text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from store_user_permissions sup
    where sup.user_id = auth.uid()
      and sup.store_id = p_store
      and sup.permission = p_perm
  );
$$;

-- The caller's role in a store, for diagnostics and for the app to display.
create or replace function public.store_role(p_store uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select su.role from store_users su
  where su.store_id = p_store and su.user_id = auth.uid()
  limit 1;
$$;

-- Which permission an append to a ledger requires, derived from the row's own
-- `type`. This is what makes "a biller may sell on credit but may NOT record a
-- payment or reverse an entry" enforceable server-side: both write to the same
-- table, and the type is the discriminator.
create or replace function public.ledger_entry_perm(p_type text)
returns text
language sql
immutable
as $$
  select case p_type
    when 'debit'      then 'sale.record'
    when 'credit'     then 'payment.record'
    when 'opening'    then 'khata.opening'
    when 'adjustment' then 'ledger.reverse'
    -- Unknown type: name a permission nothing can hold, so the insert fails
    -- closed rather than open. (The CHECK constraint also rejects it.)
    else '__unknown__'
  end;
$$;

create or replace function public.supplier_ledger_perm(p_type text)
returns text
language sql
immutable
as $$
  select case p_type
    when 'purchase'   then 'stock.in'
    when 'payment'    then 'supplier.pay'
    when 'opening'    then 'supplier.pay'
    when 'adjustment' then 'ledger.reverse'
    else '__unknown__'
  end;
$$;

create or replace function public.stock_movement_perm(p_type text)
returns text
language sql
immutable
as $$
  select case p_type
    when 'purchase_in' then 'stock.in'
    when 'sale_out'    then 'sale.record'
    when 'adjustment'  then 'stock.adjust'
    when 'write_off'   then 'stock.write_off'
    else '__unknown__'
  end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Attribution columns
-- ---------------------------------------------------------------------------
alter table sales                   add column if not exists staff_id uuid;
alter table payments                add column if not exists staff_id uuid;
alter table purchases               add column if not exists staff_id uuid;
alter table supplier_payments       add column if not exists staff_id uuid;
alter table ledger_entries          add column if not exists staff_id uuid;
alter table supplier_ledger_entries add column if not exists staff_id uuid;
alter table stock_movements         add column if not exists staff_id uuid;

create index if not exists idx_sales_staff    on sales (staff_id);
create index if not exists idx_payments_staff on payments (staff_id);
create index if not exists idx_ledger_staff   on ledger_entries (staff_id);

-- Attribution on the LEDGERS is immutable for free — those rows can never be
-- updated at all. The mutable documents need a trigger to get the same
-- guarantee: once a bill says who rang it up, that cannot be rewritten. Setting
-- it on a row that had none (a shop adopting staff mid-season) is still allowed.
create or replace function public.tg_staff_id_write_once()
returns trigger
language plpgsql
as $$
begin
  if old.staff_id is not null and new.staff_id is distinct from old.staff_id then
    raise exception
      'attribution is write-once: staff_id on % cannot be changed', tg_table_name
      using errcode = 'check_violation';
  end if;
  return new;
end $$;

do $$
declare t text;
begin
  foreach t in array array['sales','payments','purchases','supplier_payments'] loop
    execute format('drop trigger if exists %1$s_staff_id_write_once on %1$I;', t);
    execute format($f$
      create trigger %1$s_staff_id_write_once
        before update on %1$I
        for each row execute function public.tg_staff_id_write_once();
    $f$, t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 5. Role-aware RLS, replacing 0001/0002's blanket member policies
-- ---------------------------------------------------------------------------
-- Membership alone is no longer sufficient for anything but reading. Each table
-- below names the permission its writes require; SELECT stays at membership
-- except where the data itself is the sensitive thing (khata).

-- Members may see the roster and the matrix; only staff.manage may change them.
alter table staff enable row level security;
drop policy if exists staff_select on staff;
create policy staff_select on staff
  for select using (public.is_store_member(store_id));
drop policy if exists staff_write on staff;
create policy staff_write on staff
  for all
  using (public.has_perm(store_id, 'staff.manage'))
  with check (public.has_perm(store_id, 'staff.manage'));

alter table role_permissions enable row level security;
drop policy if exists role_permissions_select on role_permissions;
create policy role_permissions_select on role_permissions
  for select using (public.is_store_member(store_id));
drop policy if exists role_permissions_write on role_permissions;
create policy role_permissions_write on role_permissions
  for all
  using (public.has_perm(store_id, 'staff.manage'))
  with check (public.has_perm(store_id, 'staff.manage'));

-- The projection is derived; nobody writes it through the API and nobody but
-- its owner needs to read it. RLS on with a self-select policy only.
alter table store_user_permissions enable row level security;
drop policy if exists sup_self on store_user_permissions;
create policy sup_self on store_user_permissions
  for select using (user_id = auth.uid());

-- Mutable tables: SELECT for any member, writes gated on one permission each.
do $$
declare
  spec text[][] := array[
    ['products',        'product.manage'],
    ['product_batches', 'stock.in'],
    ['customers',       'customer.manage'],
    ['customer_followups', 'customer.manage'],
    ['suppliers',       'product.manage'],
    ['licenses',        'settings.manage'],
    ['purchases',       'stock.in'],
    ['purchase_items',  'stock.in'],
    ['sales',           'sale.record'],
    ['sale_items',      'sale.record'],
    ['supplier_payments','supplier.pay'],
    ['settings',        'settings.manage']
  ];
  i int;
  t text;
  p text;
begin
  for i in 1 .. array_length(spec, 1) loop
    t := spec[i][1];
    p := spec[i][2];
    -- Drop 0001/0002's blanket member policy.
    execute format('drop policy if exists %1$s_rw on %1$I;', t);
    execute format('drop policy if exists %1$s_select on %1$I;', t);
    execute format('drop policy if exists %1$s_write on %1$I;', t);
    execute format('alter table %I enable row level security;', t);
    execute format($f$
      create policy %1$s_select on %1$I
      for select using (public.is_store_member(store_id));
    $f$, t);
    execute format($f$
      create policy %1$s_write on %1$I
      for all
      using (public.has_perm(store_id, %2$L))
      with check (public.has_perm(store_id, %2$L));
    $f$, t, p);
  end loop;
end $$;

-- Customer payments carry money movement, so reading them needs a khata-shaped
-- permission, not bare membership. `reports.view` counts, for the reason spelled
-- out on ledger_entries below.
drop policy if exists payments_rw on payments;
drop policy if exists payments_select on payments;
drop policy if exists payments_write on payments;
alter table payments enable row level security;
create policy payments_select on payments
  for select using (
    public.has_perm(store_id, 'khata.view')
    or public.has_perm(store_id, 'reports.view')
  );
create policy payments_write on payments
  for all
  using (public.has_perm(store_id, 'payment.record'))
  with check (public.has_perm(store_id, 'payment.record'));

-- ---------------------------------------------------------------------------
-- The append-only ledgers: still INSERT + SELECT only (no UPDATE/DELETE policy
-- exists, so those stay denied — CLAUDE.md §4), now with the INSERT check
-- keyed on the row's own type.
-- ---------------------------------------------------------------------------
-- SELECT takes khata.view OR reports.view, and the "or" is the one place where
-- the database is deliberately more permissive than the UI. A viewer has no
-- khata.view, so the Khata section is absent from their app entirely — but the
-- outstanding, aging and collections reports they DO hold are read-models over
-- these very rows (docs/DECISIONS.md §10). There is no aggregate to hand them
-- instead. A shop that wants a role barred from the ledger outright revokes
-- reports.view as well; the rows then stop arriving and those reports go empty.
drop policy if exists ledger_entries_select on ledger_entries;
drop policy if exists ledger_entries_insert on ledger_entries;
create policy ledger_entries_select on ledger_entries
  for select using (
    public.has_perm(store_id, 'khata.view')
    or public.has_perm(store_id, 'reports.view')
  );
create policy ledger_entries_insert on ledger_entries
  for insert
  with check (public.has_perm(store_id, public.ledger_entry_perm(type)));

drop policy if exists supplier_ledger_entries_select on supplier_ledger_entries;
drop policy if exists supplier_ledger_entries_insert on supplier_ledger_entries;
create policy supplier_ledger_entries_select on supplier_ledger_entries
  for select using (public.is_store_member(store_id));
create policy supplier_ledger_entries_insert on supplier_ledger_entries
  for insert
  with check (public.has_perm(store_id, public.supplier_ledger_perm(type)));

drop policy if exists stock_movements_select on stock_movements;
drop policy if exists stock_movements_insert on stock_movements;
create policy stock_movements_select on stock_movements
  for select using (public.is_store_member(store_id));
create policy stock_movements_insert on stock_movements
  for insert
  with check (public.has_perm(store_id, public.stock_movement_perm(type)));

-- ---------------------------------------------------------------------------
-- 6. Seed the default matrix for every existing store
-- ---------------------------------------------------------------------------
-- PLACEHOLDERS to confirm per shop, exactly like the seeded GST rate
-- (CLAUDE.md §8). Mirrors kSeedRolePermissions in
-- lib/core/auth/permissions.dart — keep the two in step.
create or replace function public.seed_role_permissions(p_store uuid)
returns void
language sql
security definer
set search_path = public
as $$
  insert into role_permissions (store_id, role, permission)
  select p_store, r.role, r.permission
  from (values
    ('owner','sale.record'), ('owner','stock.in'), ('owner','stock.adjust'),
    ('owner','stock.write_off'), ('owner','khata.view'), ('owner','khata.opening'),
    ('owner','payment.record'), ('owner','ledger.reverse'),
    ('owner','customer.manage'), ('owner','product.manage'),
    ('owner','supplier.pay'), ('owner','reports.view'),
    ('owner','settings.manage'), ('owner','backup.restore'),
    ('owner','staff.manage'), ('owner','staff_advance.manage'),

    ('biller','sale.record'), ('biller','stock.in'), ('biller','khata.view'),
    ('biller','customer.manage'), ('biller','product.manage'),
    ('biller','reports.view'),

    -- A viewer holds reports.view ALONE. They still reach ledger_entries
    -- through the SELECT policy below, because the reports are those rows.
    ('viewer','reports.view')
  ) as r(role, permission)
  on conflict (store_id, role, permission) do nothing;
$$;

do $$
declare s record;
begin
  for s in select id from stores loop
    perform public.seed_role_permissions(s.id);
  end loop;
  perform public.rebuild_store_user_permissions();
end $$;

-- A store created later gets the same seed automatically, so a new shop is never
-- born with an empty matrix (which would lock everyone out of everything).
create or replace function public.tg_stores_seed_roles()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.seed_role_permissions(new.id);
  return new;
end $$;

drop trigger if exists stores_seed_roles on stores;
create trigger stores_seed_roles
  after insert on stores
  for each row execute function public.tg_stores_seed_roles();

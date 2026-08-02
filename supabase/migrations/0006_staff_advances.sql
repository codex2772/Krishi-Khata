-- Staff salary advances — the FOURTH append-only ledger.
--
-- Scope is deliberately narrow and should stay that way: advance given,
-- repayment/adjustment, running balance. NO attendance, leave, salary
-- structures, payslips or statutory deductions. Those are a different product.
--
-- A separate table rather than a party dimension on `ledger_entries`, for the
-- reason 0002 gave for the supplier ledger (docs/DECISIONS.md §17): an employee
-- advance is not customer udhaar, and a query that sums one must not be able to
-- see the other. The tables enforce that; a WHERE clause would only ask for it.

create table if not exists staff_advance_entries (
  id                   uuid primary key default gen_random_uuid(),
  store_id             uuid not null,
  staff_id             uuid not null,
  entry_date           text not null,
  type                 text not null,
  amount_paise         integer not null,
  source_type          text not null,
  source_id            uuid,
  note                 text,
  -- WHO handed the money over, as opposed to `staff_id` who received it.
  recorded_by_staff_id uuid,
  created_at           timestamptz not null default now(),

  -- Same guard shape as the khata ledger: a known type, and a sign that matches
  -- it. Advances and openings increase what the employee owes (positive);
  -- a repayment reduces it (negative); an adjustment may go either way but is
  -- never zero. Money is integer paise throughout (CLAUDE.md §1).
  constraint staff_advance_type_ck
    check (type in ('advance', 'repayment', 'opening', 'adjustment')),
  constraint staff_advance_sign_ck check (
    amount_paise <> 0
    and (type <> 'advance'   or amount_paise > 0)
    and (type <> 'opening'   or amount_paise > 0)
    and (type <> 'repayment' or amount_paise < 0)
  )
);

create index if not exists idx_staff_advance_staff
  on staff_advance_entries (staff_id);
create index if not exists idx_staff_advance_store
  on staff_advance_entries (store_id);

-- Append-only: SELECT + INSERT policies ONLY. No UPDATE and no DELETE policy
-- exists, so those are denied under RLS — immutability enforced by the database,
-- not by manners (CLAUDE.md §4, docs/DECISIONS.md §23).
--
-- Reading is gated too, unlike the supplier ledger. What the shop pays its staff
-- and who is carrying an advance is not something a biller at the counter needs
-- or should have; membership alone is not enough here.
alter table staff_advance_entries enable row level security;

drop policy if exists staff_advance_entries_select on staff_advance_entries;
create policy staff_advance_entries_select on staff_advance_entries
  for select using (public.has_perm(store_id, 'staff_advance.manage'));

-- Which permission an append requires, keyed on the row's own type — the same
-- shape as ledger_entry_perm/stock_movement_perm in 0005. A correction is a
-- different act of trust from giving an advance, so it takes a different
-- permission.
create or replace function public.staff_advance_perm(p_type text)
returns text
language sql
immutable
as $$
  select case p_type
    when 'advance'    then 'staff_advance.manage'
    when 'repayment'  then 'staff_advance.manage'
    when 'opening'    then 'staff_advance.manage'
    when 'adjustment' then 'ledger.reverse'
    else '__unknown__'
  end;
$$;

drop policy if exists staff_advance_entries_insert on staff_advance_entries;
create policy staff_advance_entries_insert on staff_advance_entries
  for insert
  with check (public.has_perm(store_id, public.staff_advance_perm(type)));

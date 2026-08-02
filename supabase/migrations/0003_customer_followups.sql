-- Collections follow-up state: a promise-to-pay date and a note per customer.
--
-- This IS mutable data, and that is correct: it is a reminder about a
-- conversation, not a financial fact. It is deliberately kept OUT of
-- ledger_entries, which stays immutable and append-only (CLAUDE.md §4) — a
-- promise that slips must be editable, and a ledger row must never be.
--
-- Ordinary master-table treatment: soft-delete, updated_at, full CRUD RLS.
create table if not exists customer_followups (
  id           uuid primary key default gen_random_uuid(),
  store_id     uuid not null,
  customer_id  uuid not null,
  -- YYYY-MM-DD. A calendar date, like every other business date (DECISIONS §6).
  promise_date text,
  note         text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz,
  -- One live follow-up per customer: the shopkeeper tracks "the next promise",
  -- not a history of them.
  constraint customer_followups_customer_uq unique (customer_id)
);

create index if not exists idx_customer_followups_store
  on customer_followups (store_id);
create index if not exists idx_customer_followups_promise
  on customer_followups (promise_date);

alter table customer_followups enable row level security;
drop policy if exists customer_followups_rw on customer_followups;
create policy customer_followups_rw on customer_followups
  for all
  using (public.is_store_member(store_id))
  with check (public.is_store_member(store_id));

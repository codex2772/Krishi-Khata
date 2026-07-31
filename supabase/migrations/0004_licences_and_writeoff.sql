-- Licence tracking + stock write-off.
--
-- Both are legal exposures that were half-modelled: `licenses` existed with no
-- feature code, and `stock_movements` already had a 'write_off' type nobody
-- wrote. Two additive columns, no row rewrites — important because
-- stock_movements is append-only and immutable (CLAUDE.md §4).

-- Who issued the licence. Inspectors ask; the shop needs it on file.
alter table licenses
  add column if not exists issuing_authority text;

-- WHY stock left. Structured, not buried in free text: an inspector asking
-- "where did 50 kg go" needs "expired", not a sentence. Null for every movement
-- that is not a write-off.
alter table stock_movements
  add column if not exists reason text;

create index if not exists idx_licenses_expiry on licenses (expiry_date);

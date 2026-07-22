# Krishi Khata

Khata (credit/udhaar), billing, inventory and FCO/GST compliance software for
fertilizer & agri-input retail stores (Krishi Kendras) in India.

- **Platform:** Flutter, desktop-first (Windows), Android later — one codebase.
- **Offline-first:** local SQLite (Drift) is the source of truth; syncs to
  Supabase Postgres via PowerSync when online.
- **Bilingual:** Hindi + English from day one (ARB), architected for more.

## Read first
- `CLAUDE.md` — non-negotiable engineering invariants. **Every change obeys these.**
- `docs/PLAN.md` — product & technical plan (stack, MVP, data model, phases).
- `docs/SETUP.md` — how to build/run (needs Flutter installed).
- `docs/DECISIONS.md` — Phase 0 decisions awaiting your review.

## Status
**Phase 0 (foundations) scaffolded** — no user-facing features yet. Money/quantity
utilities + tests, Drift schema with the two append-only ledgers, PowerSync ⇄
Supabase wiring, RLS, i18n, config. See `docs/DECISIONS.md`.

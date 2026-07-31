# Krishi Khata — Product & Technical Plan

Software for fertilizer & agri-input retail stores (Krishi Kendras) in India.

> **Status:** Phase 1 in progress. This document is the agreed *target*; it is not a
> record of what is built. Products/batches/stock-in, billing (composition Bill of
> Supply + subsidised PoS capture) and khata (ledger, statements, payments,
> reminders) exist; dashboard, reports and auto-backup do not.
>
> **For actual build state, read `docs/STATUS.md`** — module percentages, test
> coverage, open gates, and what has never run on a real device. Where this plan
> and the code disagree, `docs/STATUS.md` §5 lists the deviations.

---

## Decisions locked (day-one direction)

| Decision | Choice |
|---|---|
| **Platform** | Desktop-first (cheap Windows laptops); phone as secondary device later |
| **Offline** | Offline-first with cloud sync (local DB is the source of truth) |
| **Store scope** | Single store now, schema built multi-store-ready (`store_id` on every table) |
| **Hosting** | Managed cloud, per-shop SaaS (predictable cost, auto backup, enables reminders) |

---

## 1. Recommended stack

| Layer | Choice | Why it fits the constraints |
|---|---|---|
| **App framework** | **Flutter** (Windows desktop day one; Android/iOS later, same codebase) | Only mainstream choice that gives desktop *and* the stated secondary phone from one codebase. Compiles native → light on cheap laptops. First-class i18n (ARB) for Hindi/English + future languages. |
| **Local DB (source of truth)** | **SQLite via Drift** | Offline-first means the device DB is authoritative, not a cache. Typed queries + migrations. Reliable on low-end hardware. |
| **Cloud backend** | **Supabase** (managed Postgres + Auth + Storage + Edge Functions) | Managed Postgres = per-shop SaaS with automatic backups. Row-level security enforces store isolation. Edge Functions later run server-side WhatsApp/SMS reminders. |
| **Sync engine** | **PowerSync** (SQLite ⇄ Postgres) | Make-or-break piece. Purpose-built for "local SQLite is truth, sync to Postgres when a signal appears," with conflict handling built in. Rolling your own sync is the classic startup footgun. |
| **Money** | Integers (**paise**), never floats | Non-negotiable for a ledger app. Rounding drift on credit balances destroys trust with farmers. |
| **Printing / hardware** | ESC/POS thermal via USB/serial + Windows print driver; USB barcode scanners act as keyboard-wedge into any focused field | All standard on the desktop target; only work needed for MVP is a print template. |
| **Reminders (MVP)** | **WhatsApp share deep-link** (generate bill/reminder → user taps send) | Zero cost, no Meta API approval, works day one. Server-side automated WhatsApp is a v1 upgrade. |

### Alternatives considered and rejected (for now)
- **Tauri + React/TypeScript** — even smaller footprint, great desktop, web devs productive. *Rejected:* immature mobile story means "phone later" becomes a second app. Would win **only if** a phone app were guaranteed to never happen.
- **Electron + React** — most familiar, huge ecosystem. *Rejected:* heavy on RAM/CPU — wrong for cheap/low-end devices.
- **Pure web PWA** — desktop-first was chosen, and offline + thermal-printer/scanner access is weakest on web. Not a fit.

**Cost note:** PowerSync is a paid SaaS (has a free tier). The cheaper-but-riskier alternative is a hand-rolled change-log + last-write-wins sync on Supabase Realtime. Strong recommendation: **do not** hand-roll it for a small team.

---

## 2. The core architectural idea: two append-only ledgers

Everything hard about this domain gets easy if the backbone is two immutable, event-sourced logs instead of mutable balance fields:

- **Khata ledger** — every credit sale writes a *debit*; every payment writes a *credit*. Outstanding = `sum(debits) − sum(credits)`, computed (and cached), never overwritten.
- **Stock ledger** — every purchase writes a *stock-in* event; every sale writes a *stock-out* event, tagged with batch. Current stock is derived, and **the FCO statutory stock register is literally a report over this same log** — receipts, issues, closing balance per product/batch, for free.

**Why this matters for offline-first:** append-only logs merge cleanly under sync. Overwriting a `balance` field on two offline devices produces a conflict and a wrong number; two devices that only *append* merge correctly by construction. This single decision is what makes offline-first + credit tracking trustworthy.

---

## 3. MVP — smallest thing a real shopkeeper loves on day one

Core loop: **sell → cash or khata → see who owes me → collect → restock.** MVP nails exactly that loop plus the one regulatory report that's legally painful by hand.

### In the MVP
1. **Products + batches + stock-in** — bilingual name, category, HSN, GST rate, unit (bag/kg/litre), price, batch no. + mfg/expiry, reorder level. Barcode/quick search.
2. **Fast billing** — keyboard-driven (desktop) item entry, cash / credit / split, GST computed, print + WhatsApp-share the bill. The funnel every other feature feeds from.
3. **Khata — the crown jewel** — customer list sorted by outstanding, per-customer statement (running balance), record payment, one-tap WhatsApp reminder. Must be *excellent*.
4. **Dashboard** — today's sales (cash vs credit), total udhaar outstanding, low-stock + near-expiry alerts.
5. **Basic reports** — day book, outstanding summary, near-expiry list, and a **basic FCO stock register export** (nearly free given the stock ledger; a genuine reason to pick this over Khatabook).
6. **Offline-first + sync + auto-backup**, plus a **Hindi/English toggle**.

### Opinionated cuts from MVP (deferred on purpose)
- Automated server-side WhatsApp/SMS API → use share deep-links.
- DBT PoS reconciliation → just capture a PoS transaction ID field on fertilizer sales.
- Dedicated pesticide-license *module* → capture license fields, defer alerting.
- Multi-store, staff roles/permissions, GSTR return filing, e-invoicing/e-way bill, UPI collection, accounting/P&L, formal returns/credit notes, supplier POs, analytics. All later.

---

## 4. Core data model (sketch)

Every table carries `store_id` (multi-store-ready), `created_at` / `updated_at`, soft-delete, and sync metadata. Money in paise.

- **stores** — name, GSTIN, `gst_scheme` (regular | composition), FCO license, address.
- **products** — store_id, name, name_hi, category (fertilizer/pesticide/seed/micronutrient), hsn_code, gst_rate, unit, mrp, sale_price, reorder_level, requires_pesticide_license, is_subsidized_fertilizer.
- **product_batches** — product_id, batch_number, mfg_date, expiry_date, purchase_price, supplier_id.
- **customers** (farmers) — name, phone, village/address, opening_balance, notes.
- **suppliers** — name, phone, GSTIN.
- **purchases** + **purchase_items** — supplier bill → creates batches + stock-in events.
- **sales** + **sale_items** — invoice_no, customer_id (null = walk-in cash), payment_type, amount_paid, `pos_txn_id` (nullable); items reference batch → creates stock-out events + a khata debit if on credit.
- **ledger_entries** *(append-only)* — customer_id, type (debit/credit/adjustment/opening), amount, source_type, source_id. ← khata backbone.
- **stock_movements** *(append-only)* — product_id, batch_id, type (purchase_in/sale_out/adjustment/write_off), qty_delta, source_type, source_id. ← inventory + FCO register backbone.
- **payments** — customer_id, amount, method (cash/UPI/cheque), note → writes a credit ledger_entry.
- **licenses** — type, number, issued, expiry (light in MVP).
- **settings** — GST/HSN defaults, invoice prefix, language, reminder templates. **Keep all rates/rules here, never hardcoded** — regulations change.

### Main screens
Dashboard · New Bill · Khata list → Customer Ledger · Record Payment · Inventory/Products · Stock-in/Purchases · Reports (day book / outstanding / FCO register / near-expiry) · Settings.

---

## 5. Phased build plan

### Phase 0 — Foundations *(scaffolding, no user-facing features)*
Flutter Windows skeleton · Drift schema with the two append-only ledgers · Supabase project + RLS · PowerSync wiring · auth · paise money utilities · i18n scaffold (en/hi ARB) · config table.

### Phase 1 — MVP *(shippable pilot)*
Products + batches + stock-in → fast billing with GST + print/share → khata ledger + statements + payments + WhatsApp-share reminders → dashboard → day book / outstanding / basic FCO register → offline+sync+backup → Hindi/English.

### Phase 2 — v1 *(regulatory + retention)*
Statutory-clean FCO register & GST/GSTR-ready exports · license tracking + expiry alerts · automated WhatsApp/SMS (Edge Functions + provider) · returns/credit notes · multi-device same store · CSV product import · barcode label printing.

### Phase 3 — later
Multi-store + roles · DBT PoS reconciliation (import PoS exports, auto-match) · UPI collection + reconcile · e-invoicing/e-way bill · accounting · more languages (Marathi/Telugu/Punjabi…) · credit/season analytics.

---

## Open decisions to confirm before scaffolding

1. **GST scheme.** Many small Krishi Kendras are on the **composition scheme** — they issue a "Bill of Supply," *cannot* charge GST as a separate line, and don't claim input credit. Regular dealers issue a "Tax Invoice" with CGST/SGST split. Modeled as a `gst_scheme` config flag. **Do target shops need both, or is one enough for the pilot?**
2. **Sync engine.** OK to take the **PowerSync dependency** (fastest, safest), or hand-roll sync to avoid the vendor/cost (more risk)?

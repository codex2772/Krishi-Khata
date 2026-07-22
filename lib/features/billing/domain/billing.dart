// Domain vocabulary for the billing slice. Values are stored as text in the DB;
// UI labels come from ARB, never from these raw strings (CLAUDE.md §9).

/// GST scheme values (stored in the `settings`/`stores` config). Read at runtime
/// via ConfigService — never hardcoded in billing logic (CLAUDE.md §8). The
/// billing computation branches on this flag so a regular-scheme (tax invoice)
/// flow can be added later without touching the composition path.
class GstScheme {
  const GstScheme._();

  /// Regular dealer: issues a **Tax Invoice** with CGST/SGST split, claims ITC.
  static const regular = 'regular';

  /// Composition dealer: issues a **Bill of Supply**, MUST NOT charge/display
  /// GST, prices are GST-inclusive. This pilot shop is on this scheme.
  static const composition = 'composition';
}

/// `sales.payment_type` values.
class PaymentType {
  const PaymentType._();
  static const cash = 'cash';
  static const credit = 'credit';
  static const split = 'split';
  static const all = [cash, credit, split];
}

/// `ledger_entries.type` values (CLAUDE.md §4). Signs are enforced by the
/// Postgres CHECK constraint: debit/opening are positive (increase what the
/// customer owes), credit is negative (payment), adjustment is either but never
/// zero.
class LedgerEntryType {
  const LedgerEntryType._();
  static const debit = 'debit';
  static const credit = 'credit';
  static const opening = 'opening';
  static const adjustment = 'adjustment';
}

/// `ledger_entries.source_type` / `sales`-side provenance.
class LedgerSource {
  const LedgerSource._();
  static const sale = 'sale';
  static const payment = 'payment';
  static const manual = 'manual';
  static const opening = 'opening';
}

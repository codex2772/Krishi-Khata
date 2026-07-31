/// Vocabulary for the payables ledger. Values are stored as text; UI labels
/// come from ARB, never from these raw strings (CLAUDE.md §9).
library;

/// `supplier_ledger_entries.type`. Signs mirror the khata ledger read from the
/// shop's side: positive increases what the shop OWES.
class SupplierLedgerType {
  const SupplierLedgerType._();

  /// Bought on credit — the shop now owes more. Positive.
  static const purchase = 'purchase';

  /// Paid the distributor — reduces what the shop owes. Negative.
  static const payment = 'payment';

  /// Payable carried in at onboarding. Positive.
  static const opening = 'opening';

  /// Manual correction / reversal. Either sign, never zero.
  static const adjustment = 'adjustment';
}

/// `supplier_ledger_entries.source_type`.
class SupplierLedgerSource {
  const SupplierLedgerSource._();
  static const purchase = 'purchase';
  static const payment = 'payment';
  static const manual = 'manual';
  static const opening = 'opening';
}

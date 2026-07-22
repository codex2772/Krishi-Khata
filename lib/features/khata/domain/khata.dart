// Domain vocabulary for the khata (credit ledger) slice. Values are stored as
// text in the DB; UI labels come from ARB, never these raw strings (CLAUDE.md §9).

/// `payments.method` values. A payment always writes a CREDIT ledger entry
/// regardless of method (CLAUDE.md §4).
class PaymentMethod {
  const PaymentMethod._();
  static const cash = 'cash';
  static const upi = 'upi';
  static const cheque = 'cheque';
  static const bank = 'bank';
  static const all = [cash, upi, cheque, bank];
}

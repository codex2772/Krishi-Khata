/// Vocabulary for the staff-advance ledger. Values are stored as text; UI labels
/// come from ARB, never from these raw strings (CLAUDE.md §9).
///
/// **Scope, deliberately narrow.** This is an advances ledger, not payroll.
/// Attendance, leave, salary structures, payslips and statutory deductions are
/// explicitly OUT of scope and must not be built here. What a Krishi Kendra
/// actually needs is the thing it currently tracks on the back of a calendar:
/// *I gave Ramesh ₹2,000 in March, he has paid ₹800 back, what is left.*
library;

/// `staff_advance_entries.type`. Signs read from the SHOP's side, matching the
/// khata and payables ledgers: **positive increases what the employee owes the
/// shop.**
class StaffAdvanceType {
  const StaffAdvanceType._();

  /// Money handed to the employee ahead of wages. Positive.
  static const advance = 'advance';

  /// Paid back, or deducted from wages. Negative.
  static const repayment = 'repayment';

  /// An advance already outstanding when the shop started using the app.
  /// Positive.
  static const opening = 'opening';

  /// Manual correction / reversal. Either sign, never zero.
  static const adjustment = 'adjustment';
}

/// `staff_advance_entries.source_type`.
class StaffAdvanceSource {
  const StaffAdvanceSource._();
  static const manual = 'manual';
  static const opening = 'opening';
}

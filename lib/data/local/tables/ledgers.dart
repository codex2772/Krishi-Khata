import 'package:drift/drift.dart';

// THE APPEND-ONLY LEDGERS (CLAUDE.md §4). IMMUTABLE.
//
// Four of them now: khata (customers), stock (FCO), supplier (payables) and
// staff advances. Each is a SEPARATE TABLE rather than one ledger with a party
// dimension, for the reason set out in docs/DECISIONS.md §17: a khata query
// cannot accidentally see a supplier's or an employee's rows, because those rows
// are not in the table being summed. Safety by construction beats a WHERE clause
// somebody will forget.
//
// Never UPDATE, never soft-delete a row here. There is deliberately NO
// deleted_at and NO updated_at column — a row, once written, is frozen.
// A mistake is corrected by APPENDING a reversing/adjustment row.
// Balances are always DERIVED via SUM (see queries/balances.dart), never stored.
//
// Immutability is also enforced server-side: these tables get only INSERT+SELECT
// RLS policies in Postgres (see supabase/migrations), so UPDATE/DELETE are denied.
//
// ATTRIBUTION: each ledger row carries `staff_id` — who performed the act that
// produced it. Because the row can never be updated, attribution here is
// immutable for free: that is the whole reason to put it on the ledger rather
// than only on the document. Null means no staff was configured (single-user
// shop), which is a distinct state from "we do not know who".

/// Khata (credit) ledger. Customer outstanding = Σ debit − Σ credit.
class LedgerEntries extends Table {
  @override
  String get tableName => 'ledger_entries';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();
  TextColumn get customerId => text().named('customer_id')();

  TextColumn get entryDate => text().named('entry_date')();

  /// 'debit' (credit sale), 'credit' (payment), 'opening' (opening balance,
  /// modelled as debit-sign per §5), 'adjustment' (manual reversal/correction).
  TextColumn get type => text()();

  /// Signed amount in paise: positive increases what the customer owes (debit /
  /// opening), negative decreases it (credit / payment). Storing the sign
  /// explicitly keeps `Σ amount == outstanding` a single clean sum.
  IntColumn get amountPaise => integer().named('amount_paise')();

  /// What produced this entry: 'sale' | 'payment' | 'manual' | 'opening'.
  TextColumn get sourceType => text().named('source_type')();
  TextColumn get sourceId => text().named('source_id').nullable()();
  TextColumn get note => text().nullable()();

  /// Who performed this — sold on credit, took the payment, made the
  /// correction. Immutable, because the row is (see the file header).
  TextColumn get staffId => text().named('staff_id').nullable()();

  /// Write timestamp only. No updated_at: rows are immutable.
  TextColumn get createdAt => text().named('created_at')();

  @override
  Set<Column> get primaryKey => {id};
}

/// Inventory / FCO stock ledger. Stock on hand = Σ qty_delta_milli.
class StockMovements extends Table {
  @override
  String get tableName => 'stock_movements';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();
  TextColumn get productId => text().named('product_id')();
  TextColumn get batchId => text().named('batch_id').nullable()();

  TextColumn get movementDate => text().named('movement_date')();

  /// 'purchase_in' | 'sale_out' | 'adjustment' | 'write_off'.
  TextColumn get type => text()();

  /// Signed change in base-unit milli: positive = stock in, negative = stock out.
  IntColumn get qtyDeltaMilli => integer().named('qty_delta_milli')();

  TextColumn get sourceType => text().named('source_type')();
  TextColumn get sourceId => text().named('source_id').nullable()();
  TextColumn get note => text().nullable()();

  /// WHY stock left, for write-offs: 'expired' | 'damaged' | 'sample' |
  /// 'other'. Structured rather than buried in [note], because an inspector
  /// asking where 50 kg went needs a reason, not a sentence. Null otherwise.
  TextColumn get reason => text().nullable()();

  /// Who moved this stock — the inspector's other question after "why".
  TextColumn get staffId => text().named('staff_id').nullable()();

  TextColumn get createdAt => text().named('created_at')();

  @override
  Set<Column> get primaryKey => {id};
}

/// Supplier (payables) ledger. What the shop owes a distributor =
/// Σ purchases-on-credit − Σ payments out.
///
/// A THIRD append-only ledger, parallel to [LedgerEntries] rather than a party
/// dimension on it — docs/DECISIONS.md §17. The point of the separation is that
/// khata queries cannot see supplier rows even by accident: they are not in the
/// table being summed.
class SupplierLedgerEntries extends Table {
  @override
  String get tableName => 'supplier_ledger_entries';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();
  TextColumn get supplierId => text().named('supplier_id')();

  TextColumn get entryDate => text().named('entry_date')();

  /// 'purchase' (bought on credit), 'payment' (paid the distributor),
  /// 'opening' (payable carried in), 'adjustment' (reversal/correction).
  TextColumn get type => text()();

  /// Signed paise, read from the shop's side: positive increases what the shop
  /// OWES this supplier, negative decreases it. Mirrors the khata convention so
  /// both ledgers read "positive = the balance is outstanding".
  IntColumn get amountPaise => integer().named('amount_paise')();

  /// 'purchase' | 'payment' | 'manual' | 'opening'.
  TextColumn get sourceType => text().named('source_type')();
  TextColumn get sourceId => text().named('source_id').nullable()();
  TextColumn get note => text().nullable()();

  /// Who bought on credit / paid the distributor.
  TextColumn get staffId => text().named('staff_id').nullable()();

  /// Write timestamp only. No updated_at: rows are immutable.
  TextColumn get createdAt => text().named('created_at')();

  @override
  Set<Column> get primaryKey => {id};
}

/// Staff salary-advance ledger. What an employee owes the shop =
/// Σ advances − Σ repayments.
///
/// The FOURTH append-only ledger, and a separate table for exactly the reason
/// the supplier one is (docs/DECISIONS.md §17): an employee advance is not
/// customer udhaar and not a distributor payable, and no query that sums one
/// should ever be able to see the others. `test/staff_advance_test.dart` asserts
/// that non-contamination explicitly, as the supplier tests do.
///
/// **Advances only.** No attendance, leave, salary structure, payslip or
/// statutory deduction lives here or should be added — see
/// `features/staff/domain/staff_advance.dart`.
class StaffAdvanceEntries extends Table {
  @override
  String get tableName => 'staff_advance_entries';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();

  /// The employee this advance belongs to.
  TextColumn get staffId => text().named('staff_id')();

  TextColumn get entryDate => text().named('entry_date')();

  /// 'advance' | 'repayment' | 'opening' | 'adjustment'.
  TextColumn get type => text()();

  /// Signed paise, read from the shop's side: positive increases what the
  /// EMPLOYEE owes the shop, negative reduces it. Same convention as the other
  /// three ledgers, so all four read "positive = outstanding".
  IntColumn get amountPaise => integer().named('amount_paise')();

  /// 'manual' | 'opening'.
  TextColumn get sourceType => text().named('source_type')();
  TextColumn get sourceId => text().named('source_id').nullable()();
  TextColumn get note => text().nullable()();

  /// WHO handed the money over — distinct from [staffId], who received it.
  /// Both matter: "Sunita gave Ramesh ₹2,000" is two names, and a ledger that
  /// records only one of them answers half the question.
  TextColumn get recordedByStaffId =>
      text().named('recorded_by_staff_id').nullable()();

  /// Write timestamp only. No updated_at: rows are immutable.
  TextColumn get createdAt => text().named('created_at')();

  @override
  Set<Column> get primaryKey => {id};
}

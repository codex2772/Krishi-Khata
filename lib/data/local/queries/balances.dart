import 'package:drift/drift.dart';

import '../database.dart';

/// Derived balances (CLAUDE.md §4). Balances are ALWAYS computed from the
/// append-only ledgers with SUM — never read from a stored/mutable field.
///
/// Ledger sign convention: `ledger_entries.amount_paise` is positive for debits
/// (credit sale / opening) and negative for credits (payment), so a customer's
/// outstanding is simply `Σ amount_paise`.
extension BalanceQueries on AppDatabase {
  /// Customer outstanding (what they owe) in paise. Positive = owes the shop.
  Future<int> customerOutstandingPaise(String customerId) async {
    final row = await customSelect(
      'SELECT COALESCE(SUM(amount_paise), 0) AS bal '
      'FROM ledger_entries WHERE customer_id = ?',
      variables: [Variable<String>(customerId)],
      readsFrom: {ledgerEntries},
    ).getSingle();
    return row.read<int>('bal');
  }

  /// Live-updating outstanding for one customer.
  Stream<int> watchCustomerOutstandingPaise(String customerId) {
    return customSelect(
      'SELECT COALESCE(SUM(amount_paise), 0) AS bal '
      'FROM ledger_entries WHERE customer_id = ?',
      variables: [Variable<String>(customerId)],
      readsFrom: {ledgerEntries},
    ).watchSingle().map((r) => r.read<int>('bal'));
  }

  /// Total outstanding across all customers in a store (dashboard udhaar total).
  Stream<int> watchTotalOutstandingPaise(String storeId) {
    return customSelect(
      'SELECT COALESCE(SUM(amount_paise), 0) AS bal '
      'FROM ledger_entries WHERE store_id = ?',
      variables: [Variable<String>(storeId)],
      readsFrom: {ledgerEntries},
    ).watchSingle().map((r) => r.read<int>('bal'));
  }

  /// What the shop owes ONE supplier, in paise. Positive = the shop owes them.
  ///
  /// Note this sums `supplier_ledger_entries`, a different table from the khata
  /// ledger above — the two balances can never contaminate each other because
  /// the rows do not share a table (docs/DECISIONS.md §17).
  Future<int> supplierPayablePaise(String supplierId) async {
    final row = await customSelect(
      'SELECT COALESCE(SUM(amount_paise), 0) AS bal '
      'FROM supplier_ledger_entries WHERE supplier_id = ?',
      variables: [Variable<String>(supplierId)],
      readsFrom: {supplierLedgerEntries},
    ).getSingle();
    return row.read<int>('bal');
  }

  /// Live payable for one supplier.
  Stream<int> watchSupplierPayablePaise(String supplierId) {
    return customSelect(
      'SELECT COALESCE(SUM(amount_paise), 0) AS bal '
      'FROM supplier_ledger_entries WHERE supplier_id = ?',
      variables: [Variable<String>(supplierId)],
      readsFrom: {supplierLedgerEntries},
    ).watchSingle().map((r) => r.read<int>('bal'));
  }

  /// Total payables across all suppliers (the dashboard's "I owe").
  Stream<int> watchTotalPayablePaise(String storeId) {
    return customSelect(
      'SELECT COALESCE(SUM(amount_paise), 0) AS bal '
      'FROM supplier_ledger_entries WHERE store_id = ?',
      variables: [Variable<String>(storeId)],
      readsFrom: {supplierLedgerEntries},
    ).watchSingle().map((r) => r.read<int>('bal'));
  }

  /// Stock on hand for a product in base-unit milli = Σ qty_delta_milli.
  Future<int> productStockMilli(String productId) async {
    final row = await customSelect(
      'SELECT COALESCE(SUM(qty_delta_milli), 0) AS qty '
      'FROM stock_movements WHERE product_id = ?',
      variables: [Variable<String>(productId)],
      readsFrom: {stockMovements},
    ).getSingle();
    return row.read<int>('qty');
  }

  /// Stock on hand for a specific batch in base-unit milli.
  Future<int> batchStockMilli(String batchId) async {
    final row = await customSelect(
      'SELECT COALESCE(SUM(qty_delta_milli), 0) AS qty '
      'FROM stock_movements WHERE batch_id = ?',
      variables: [Variable<String>(batchId)],
      readsFrom: {stockMovements},
    ).getSingle();
    return row.read<int>('qty');
  }
}

/// Derived balances for the staff-advance ledger.
///
/// A separate extension over a separate table, deliberately. There is no query
/// anywhere that sums `ledger_entries` and `staff_advance_entries` together, and
/// there cannot be one by accident — an employee's advance is not a farmer's
/// udhaar, and `test/staff_advance_test.dart` asserts the two never contaminate
/// each other.
extension StaffAdvanceBalanceQueries on AppDatabase {
  /// What ONE employee currently owes the shop, in paise.
  /// Positive = they hold an advance; negative = the shop owes them.
  Future<int> staffAdvanceBalancePaise(String staffId) async {
    final row = await customSelect(
      'SELECT COALESCE(SUM(amount_paise), 0) AS bal '
      'FROM staff_advance_entries WHERE staff_id = ?',
      variables: [Variable<String>(staffId)],
      readsFrom: {staffAdvanceEntries},
    ).getSingle();
    return row.read<int>('bal');
  }

  /// Live balance for one employee.
  Stream<int> watchStaffAdvanceBalancePaise(String staffId) {
    return customSelect(
      'SELECT COALESCE(SUM(amount_paise), 0) AS bal '
      'FROM staff_advance_entries WHERE staff_id = ?',
      variables: [Variable<String>(staffId)],
      readsFrom: {staffAdvanceEntries},
    ).watchSingle().map((r) => r.read<int>('bal'));
  }

  /// Total advances outstanding across all staff in a store.
  Stream<int> watchTotalStaffAdvancePaise(String storeId) {
    return customSelect(
      'SELECT COALESCE(SUM(amount_paise), 0) AS bal '
      'FROM staff_advance_entries WHERE store_id = ?',
      variables: [Variable<String>(storeId)],
      readsFrom: {staffAdvanceEntries},
    ).watchSingle().map((r) => r.read<int>('bal'));
  }
}

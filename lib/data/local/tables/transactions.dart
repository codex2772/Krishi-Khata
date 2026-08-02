import 'package:drift/drift.dart';

// Transaction documents. These are editable master-style records (a bill can be
// corrected before finalisation), so they carry deleted_at. The *effects* of a
// finalised document, however, live in the append-only ledgers (ledgers.dart)
// and are never mutated — a correction appends a reversing ledger entry.
//
// ATTRIBUTION: every document here carries `staff_id` — who rang it up, took the
// money, or received the stock. Nullable, because a shop with no staff
// configured is still a supported (and the current default) way to run the app;
// null means single-user mode, not "unknown person". Server-side a trigger
// refuses to CHANGE a non-null staff_id, so attribution is write-once even on
// these mutable documents (supabase/migrations/0005).

class Purchases extends Table {
  @override
  String get tableName => 'purchases';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();
  TextColumn get supplierId => text().named('supplier_id').nullable()();

  TextColumn get supplierInvoiceNo =>
      text().named('supplier_invoice_no').nullable()();
  TextColumn get purchaseDate => text().named('purchase_date')();
  IntColumn get totalPaise => integer().named('total_paise')();

  /// 'cash' | 'credit' | 'split'. A purchase that is not fully paid creates a
  /// payable against the supplier (supplier_ledger_entries).
  TextColumn get paymentType =>
      text().named('payment_type').withDefault(const Constant('cash'))();

  /// Paid to the distributor now; the remainder becomes a supplier debit.
  IntColumn get amountPaidPaise =>
      integer().named('amount_paid_paise').withDefault(const Constant(0))();

  /// Who received this stock. Null = no staff configured (single-user shop).
  TextColumn get staffId => text().named('staff_id').nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class PurchaseItems extends Table {
  @override
  String get tableName => 'purchase_items';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();
  TextColumn get purchaseId => text().named('purchase_id')();
  TextColumn get productId => text().named('product_id')();
  TextColumn get batchId => text().named('batch_id').nullable()();

  IntColumn get qtyMilli => integer().named('qty_milli')();
  IntColumn get unitPricePaise => integer().named('unit_price_paise')();
  IntColumn get gstRateBp => integer().named('gst_rate_bp')();
  IntColumn get lineTotalPaise => integer().named('line_total_paise')();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Sales extends Table {
  @override
  String get tableName => 'sales';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();

  /// Offline-safe display number: `<prefix>-<deviceCode>-<seq>` (§10).
  TextColumn get invoiceNo => text().named('invoice_no')();

  /// Null customer == walk-in cash sale.
  TextColumn get customerId => text().named('customer_id').nullable()();
  TextColumn get saleDate => text().named('sale_date')();

  /// 'cash' | 'credit' | 'split'.
  TextColumn get paymentType => text().named('payment_type')();
  IntColumn get subtotalPaise => integer().named('subtotal_paise')();
  IntColumn get gstPaise => integer().named('gst_paise')();
  IntColumn get roundOffPaise => integer().named('round_off_paise')();
  IntColumn get payablePaise => integer().named('payable_paise')();

  /// Amount paid now; remainder (payable - amountPaid) becomes a khata debit.
  IntColumn get amountPaidPaise => integer().named('amount_paid_paise')();

  /// Govt DBT PoS transaction id, captured for later reconciliation (not
  /// auto-reconciled in MVP).
  TextColumn get posTxnId => text().named('pos_txn_id').nullable()();

  /// Who rang up this bill. Null = no staff configured (single-user shop).
  TextColumn get staffId => text().named('staff_id').nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class SaleItems extends Table {
  @override
  String get tableName => 'sale_items';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();
  TextColumn get saleId => text().named('sale_id')();
  TextColumn get productId => text().named('product_id')();
  TextColumn get batchId => text().named('batch_id').nullable()();

  IntColumn get qtyMilli => integer().named('qty_milli')();
  IntColumn get unitPricePaise => integer().named('unit_price_paise')();
  IntColumn get gstRateBp => integer().named('gst_rate_bp')();
  IntColumn get taxablePaise => integer().named('taxable_paise')();
  IntColumn get gstPaise => integer().named('gst_paise')();
  IntColumn get lineTotalPaise => integer().named('line_total_paise')();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A collection against a customer. Writing a payment also appends a *credit*
/// `ledger_entries` row — this table is the document, the ledger is the truth.
class Payments extends Table {
  @override
  String get tableName => 'payments';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();
  TextColumn get customerId => text().named('customer_id')();

  TextColumn get paymentDate => text().named('payment_date')();
  IntColumn get amountPaise => integer().named('amount_paise')();

  /// 'cash' | 'upi' | 'cheque' | 'bank'.
  TextColumn get method => text()();
  TextColumn get note => text().nullable()();

  /// Who took this money. The most-asked attribution question in the shop —
  /// surfaced on the customer statement and the day book.
  TextColumn get staffId => text().named('staff_id').nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A payment made TO a supplier. Writing one also appends a negative
/// `supplier_ledger_entries` row — this table is the document, the ledger is
/// the truth (mirrors [Payments] on the khata side).
class SupplierPayments extends Table {
  @override
  String get tableName => 'supplier_payments';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();
  TextColumn get supplierId => text().named('supplier_id')();

  TextColumn get paymentDate => text().named('payment_date')();
  IntColumn get amountPaise => integer().named('amount_paise')();

  /// 'cash' | 'upi' | 'cheque' | 'bank'.
  TextColumn get method => text()();
  TextColumn get note => text().nullable()();

  /// Who paid the distributor.
  TextColumn get staffId => text().named('staff_id').nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

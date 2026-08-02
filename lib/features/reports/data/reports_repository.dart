import 'package:drift/drift.dart';

import '../../../data/local/database.dart';
import '../../khata/data/collections_repository.dart';
import '../../licences/data/licence_repository.dart';
import '../domain/reports.dart';

/// Every report in the app, derived on read.
///
/// Nothing here stores or caches a total. The dashboard, the day book, the
/// outstanding summary and the FCO register are all just the two append-only
/// ledgers (plus the sale/payment documents) read a particular way — which is
/// the whole point of the event-sourced backbone (CLAUDE.md §4, PLAN §2).
class ReportsRepository {
  ReportsRepository(this._db, {required this.storeId})
      : _collections = CollectionsRepository(_db, storeId: storeId),
        _licences = LicenceRepository(_db, storeId: storeId);

  final AppDatabase _db;
  final String storeId;

  /// Ageing is derived by the FIFO allocation, which lives with the khata
  /// domain; reports read it rather than re-implementing the rule.
  final CollectionsRepository _collections;
  final LicenceRepository _licences;

  /// Aged receivables across every customer with a balance.
  Future<AgingSummary> agingSummary({
    required int overdueAfterDays,
    String? asOf,
  }) =>
      _collections.summary(overdueAfterDays: overdueAfterDays, asOf: asOf);

  // --- Dashboard ------------------------------------------------------------

  /// Dashboard figures for [date] (defaults to today).
  ///
  /// Cash vs credit cannot come from `ledger_entries` alone: the ledger only
  /// records the *credit* half of a sale (that is what a khata is). The cash
  /// half lives on the sale document, so today's split reads `sales` and the
  /// outstanding total reads the ledger.
  ///
  /// A one-shot read rather than a live stream on purpose: the alert lists need
  /// follow-up queries, and chaining those onto a Drift watch-stream makes the
  /// dashboard rebuild while it is still reading. The screen reloads when it is
  /// opened, which is when the numbers actually need to be right.
  Future<DashboardSummary> dashboardSummary({
    String? date,
    int nearExpiryDays = 120,
    int overdueAfterDays = 30,
  }) async {
    final day = date ?? DateRange.today().from;
    // Plain positional `?` parameters, repeated in order of appearance, rather
    // than numbered (`?1`, `?2`). Numbered parameters are correct on native
    // SQLite but their behaviour across Drift's other backends was not something
    // this project verifies, and positional is unambiguous everywhere. This is
    // portability hardening, not a fix for a known defect.
    final r = await _db.customSelect(
      '''
SELECT
  (SELECT COALESCE(SUM(amount_paid_paise), 0) FROM sales
     WHERE store_id = ? AND deleted_at IS NULL AND sale_date = ?) AS cash,
  (SELECT COALESCE(SUM(payable_paise - amount_paid_paise), 0) FROM sales
     WHERE store_id = ? AND deleted_at IS NULL AND sale_date = ?) AS credit,
  (SELECT COUNT(*) FROM sales
     WHERE store_id = ? AND deleted_at IS NULL AND sale_date = ?) AS bills,
  (SELECT COALESCE(SUM(amount_paise), 0) FROM payments
     WHERE store_id = ? AND deleted_at IS NULL AND payment_date = ?) AS collected,
  (SELECT COALESCE(SUM(amount_paise), 0) FROM ledger_entries
     WHERE store_id = ?) AS outstanding,
  (SELECT COALESCE(SUM(amount_paise), 0) FROM supplier_ledger_entries
     WHERE store_id = ?) AS payable
''',
      variables: [
        Variable<String>(storeId), Variable<String>(day), // cash
        Variable<String>(storeId), Variable<String>(day), // credit
        Variable<String>(storeId), Variable<String>(day), // bills
        Variable<String>(storeId), Variable<String>(day), // collected
        Variable<String>(storeId), // outstanding
        Variable<String>(storeId), // payable
      ],
      readsFrom: {
        _db.sales,
        _db.payments,
        _db.ledgerEntries,
        _db.supplierLedgerEntries,
      },
    ).getSingle();

    final aging = await _collections.summary(
        overdueAfterDays: overdueAfterDays, asOf: day);

    // Each alert list keeps its own (separately tested) definition, and the
    // dashboard renders from one consistent snapshot.
    return DashboardSummary(
      cashSalesPaise: r.read<int>('cash'),
      creditSalesPaise: r.read<int>('credit'),
      paymentsReceivedPaise: r.read<int>('collected'),
      totalOutstandingPaise: r.read<int>('outstanding'),
      totalPayablePaise: r.read<int>('payable'),
      billCount: r.read<int>('bills'),
      lowStock: await lowStock(),
      nearExpiry: await nearExpiry(withinDays: nearExpiryDays),
      totalOverduePaise: aging.totalOverduePaise,
      customersPast90: aging.customersPast90,
      licenceAlerts: await _licences.alerts(asOf: day),
    );
  }

  // --- Day book -------------------------------------------------------------

  /// Every sale and collection in [range], oldest first, with totals.
  ///
  /// Each row names the staff member who performed it. That join is the reason
  /// a shopkeeper wants staff tracking at all: the day book is where "who took
  /// that ₹4,000 on Tuesday" gets answered.
  Future<DayBookSummary> dayBook(DateRange range) async {
    final sales = await _db.customSelect(
      '''
SELECT s.sale_date AS date, s.invoice_no AS reference,
       COALESCE(c.name, '') AS party,
       s.amount_paid_paise AS cash,
       (s.payable_paise - s.amount_paid_paise) AS credit,
       s.payment_type AS method,
       COALESCE(st.name, '') AS staff_name
FROM sales s
LEFT JOIN customers c ON c.id = s.customer_id
LEFT JOIN staff st ON st.id = s.staff_id
WHERE s.store_id = ? AND s.deleted_at IS NULL
  AND s.sale_date >= ? AND s.sale_date <= ?
ORDER BY s.sale_date, s.created_at
''',
      variables: [
        Variable<String>(storeId),
        Variable<String>(range.from),
        Variable<String>(range.to),
      ],
      readsFrom: {_db.sales, _db.customers, _db.staff},
    ).get();

    final payments = await _db.customSelect(
      '''
SELECT p.payment_date AS date, p.method AS method,
       COALESCE(c.name, '') AS party,
       p.amount_paise AS cash,
       COALESCE(st.name, '') AS staff_name
FROM payments p
LEFT JOIN customers c ON c.id = p.customer_id
LEFT JOIN staff st ON st.id = p.staff_id
WHERE p.store_id = ? AND p.deleted_at IS NULL
  AND p.payment_date >= ? AND p.payment_date <= ?
ORDER BY p.payment_date, p.created_at
''',
      variables: [
        Variable<String>(storeId),
        Variable<String>(range.from),
        Variable<String>(range.to),
      ],
      readsFrom: {_db.payments, _db.customers, _db.staff},
    ).get();

    final rows = <DayBookRow>[
      for (final r in sales)
        DayBookRow(
          kind: DayBookKind.sale,
          date: r.read<String>('date'),
          reference: r.read<String>('reference'),
          party: r.read<String>('party'),
          cashPaise: r.read<int>('cash'),
          creditPaise: r.read<int>('credit'),
          method: r.read<String>('method'),
          staffName: r.read<String>('staff_name'),
        ),
      for (final r in payments)
        DayBookRow(
          kind: DayBookKind.payment,
          date: r.read<String>('date'),
          reference: r.read<String>('method'),
          party: r.read<String>('party'),
          cashPaise: r.read<int>('cash'),
          creditPaise: 0,
          method: r.read<String>('method'),
          staffName: r.read<String>('staff_name'),
        ),
    ]..sort((a, b) => a.date.compareTo(b.date));

    var cash = 0, credit = 0, collected = 0;
    for (final r in rows) {
      if (r.kind == DayBookKind.sale) {
        cash += r.cashPaise;
        credit += r.creditPaise;
      } else {
        collected += r.cashPaise;
      }
    }

    return DayBookSummary(
      rows: rows,
      cashSalesPaise: cash,
      creditSalesPaise: credit,
      paymentsPaise: collected,
    );
  }

  // --- Outstanding summary --------------------------------------------------

  /// Every customer with a derived balance, highest udhaar first. Customers who
  /// owe nothing are excluded unless [includeSettled].
  Future<List<OutstandingRow>> outstandingSummary({
    bool includeSettled = false,
  }) async {
    final rows = await _db.customSelect(
      '''
SELECT c.name AS name, COALESCE(c.phone, '') AS phone,
       COALESCE(c.village, '') AS village,
       COALESCE(SUM(l.amount_paise), 0) AS balance,
       MAX(l.entry_date) AS last_activity
FROM customers c
LEFT JOIN ledger_entries l ON l.customer_id = c.id
WHERE c.store_id = ? AND c.deleted_at IS NULL
GROUP BY c.id
ORDER BY balance DESC, c.name COLLATE NOCASE
''',
      variables: [Variable<String>(storeId)],
      readsFrom: {_db.customers, _db.ledgerEntries},
    ).get();

    return rows
        .map((r) => OutstandingRow(
              name: r.read<String>('name'),
              phone: r.read<String>('phone'),
              village: r.read<String>('village'),
              outstandingPaise: r.read<int>('balance'),
              lastActivityDate: r.read<String?>('last_activity') ?? '',
            ))
        .where((r) => includeSettled || r.outstandingPaise != 0)
        .toList();
  }

  // --- Near expiry ----------------------------------------------------------

  /// Batches expiring within [withinDays] (or already expired) that still have
  /// stock on hand. Batches with zero stock are not a problem, so they are out.
  Future<List<NearExpiryRow>> nearExpiry({int withinDays = 120}) async {
    final today = DateRange.today().from;
    final cutoff = DateTime.now()
        .add(Duration(days: withinDays))
        .toIso8601String()
        .substring(0, 10);

    final rows = await _db.customSelect(
      '''
SELECT p.id AS product_id, b.id AS batch_id,
       p.name AS product_name, p.unit AS unit,
       b.batch_number AS batch_number, b.expiry_date AS expiry_date,
       COALESCE(SUM(m.qty_delta_milli), 0) AS stock
FROM product_batches b
JOIN products p ON p.id = b.product_id
LEFT JOIN stock_movements m ON m.batch_id = b.id
WHERE b.store_id = ? AND b.deleted_at IS NULL
  AND b.expiry_date IS NOT NULL AND b.expiry_date <= ?
GROUP BY b.id
HAVING stock > 0
ORDER BY b.expiry_date
''',
      variables: [Variable<String>(storeId), Variable<String>(cutoff)],
      readsFrom: {_db.productBatches, _db.products, _db.stockMovements},
    ).get();

    return rows.map((r) {
      final expiry = r.read<String>('expiry_date');
      return NearExpiryRow(
        productId: r.read<String>('product_id'),
        batchId: r.read<String>('batch_id'),
        productName: r.read<String>('product_name'),
        batchNumber: r.read<String>('batch_number'),
        expiryDate: expiry,
        stockMilli: r.read<int>('stock'),
        unit: r.read<String>('unit'),
        daysToExpiry: _daysBetween(today, expiry),
      );
    }).toList();
  }

  static int _daysBetween(String fromIso, String toIso) =>
      DateTime.parse(toIso).difference(DateTime.parse(fromIso)).inDays;

  // --- Low stock ------------------------------------------------------------

  /// Products at or below their reorder level. Products with no reorder level
  /// set are excluded — the shop has not told us what "low" means for them.
  Future<List<LowStockRow>> lowStock() async {
    final rows = await _db.customSelect(
      '''
SELECT p.name AS name, p.unit AS unit,
       p.reorder_level_milli AS reorder_level,
       COALESCE(SUM(m.qty_delta_milli), 0) AS stock
FROM products p
LEFT JOIN stock_movements m ON m.product_id = p.id
WHERE p.store_id = ? AND p.deleted_at IS NULL
  AND p.reorder_level_milli IS NOT NULL
GROUP BY p.id
HAVING stock <= p.reorder_level_milli
ORDER BY stock, p.name COLLATE NOCASE
''',
      variables: [Variable<String>(storeId)],
      readsFrom: {_db.products, _db.stockMovements},
    ).get();

    return rows
        .map((r) => LowStockRow(
              productName: r.read<String>('name'),
              stockMilli: r.read<int>('stock'),
              reorderLevelMilli: r.read<int>('reorder_level'),
              unit: r.read<String>('unit'),
            ))
        .toList();
  }

  // --- FCO stock register ---------------------------------------------------

  /// The statutory stock register for [range]: opening, receipts, issues and
  /// closing per product (per batch when [format.groupByBatch]).
  ///
  /// Opening is every movement strictly before the period; receipts and issues
  /// are the positive and negative movements inside it. Movements after the
  /// period are excluded entirely, so `closing` is the on-hand quantity as at
  /// the period end — the number an inspector counts against the shelf.
  Future<List<FcoRegisterRow>> fcoRegister(
    DateRange range, {
    FcoRegisterFormat format = const FcoRegisterFormat(),
  }) async {
    final groupBy = format.groupByBatch ? 'p.id, b.id' : 'p.id';
    final rows = await _db.customSelect(
      '''
SELECT p.name AS product_name, p.unit AS unit,
       COALESCE(b.batch_number, '') AS batch_number,
       COALESCE(b.expiry_date, '') AS expiry_date,
       COALESCE(sup.name, '') AS supplier_name,
       COALESCE(SUM(CASE WHEN m.movement_date < ?
                         THEN m.qty_delta_milli ELSE 0 END), 0) AS opening,
       COALESCE(SUM(CASE WHEN m.movement_date >= ? AND m.movement_date <= ?
                              AND m.qty_delta_milli > 0
                         THEN m.qty_delta_milli ELSE 0 END), 0) AS receipts,
       COALESCE(SUM(CASE WHEN m.movement_date >= ? AND m.movement_date <= ?
                              AND m.qty_delta_milli < 0
                         THEN -m.qty_delta_milli ELSE 0 END), 0) AS issues
FROM stock_movements m
JOIN products p ON p.id = m.product_id
LEFT JOIN product_batches b ON b.id = m.batch_id
LEFT JOIN suppliers sup ON sup.id = b.supplier_id
WHERE m.store_id = ?
GROUP BY $groupBy
ORDER BY p.name COLLATE NOCASE, b.expiry_date
''',
      // Positional, in order of appearance — see dashboardSummary for why
      // numbered parameters are avoided. NOTE: this does NOT explain the
      // web-preview discrepancy recorded in docs/STATUS.md §2b, which is
      // still unexplained.
      variables: [
        Variable<String>(range.from), // opening
        Variable<String>(range.from), Variable<String>(range.to), // receipts
        Variable<String>(range.from), Variable<String>(range.to), // issues
        Variable<String>(storeId), // where
      ],
      readsFrom: {
        _db.stockMovements,
        _db.products,
        _db.productBatches,
        _db.suppliers,
      },
    ).get();

    return rows
        .map((r) => FcoRegisterRow(
              productName: r.read<String>('product_name'),
              unit: r.read<String>('unit'),
              batchNumber:
                  format.groupByBatch ? r.read<String>('batch_number') : '',
              expiryDate: r.read<String>('expiry_date'),
              supplierName: r.read<String>('supplier_name'),
              openingMilli: r.read<int>('opening'),
              receiptsMilli: r.read<int>('receipts'),
              issuesMilli: r.read<int>('issues'),
            ))
        // A row with no movement at all in or before the period is noise.
        .where((r) =>
            r.openingMilli != 0 || r.receiptsMilli != 0 || r.issuesMilli != 0)
        .toList();
  }
}

/// A customer's derived balance for the outstanding summary report.
class OutstandingRow {
  const OutstandingRow({
    required this.name,
    required this.phone,
    required this.village,
    required this.outstandingPaise,
    required this.lastActivityDate,
  });

  final String name;
  final String phone;
  final String village;
  final int outstandingPaise;
  final String lastActivityDate;
}

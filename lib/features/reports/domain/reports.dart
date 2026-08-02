import '../../../core/money/money.dart';
import '../../../core/money/quantity.dart';
import '../../licences/data/licence_repository.dart';

/// An inclusive calendar date range, `YYYY-MM-DD`. Business dates are calendar
/// dates, not instants (docs/DECISIONS.md §6), so plain lexicographic string
/// comparison is exactly right for range filtering.
class DateRange {
  const DateRange({required this.from, required this.to});

  final String from;
  final String to;

  static String _iso(DateTime d) => d.toIso8601String().substring(0, 10);

  static DateRange today() {
    final t = _iso(DateTime.now());
    return DateRange(from: t, to: t);
  }

  static DateRange lastDays(int days) {
    final now = DateTime.now();
    return DateRange(
      from: _iso(now.subtract(Duration(days: days - 1))),
      to: _iso(now),
    );
  }

  static DateRange thisMonth() {
    final now = DateTime.now();
    return DateRange(
      from: _iso(DateTime(now.year, now.month, 1)),
      to: _iso(now),
    );
  }

  DateRange copyWith({String? from, String? to}) =>
      DateRange(from: from ?? this.from, to: to ?? this.to);

  bool get isSingleDay => from == to;

  @override
  bool operator ==(Object other) =>
      other is DateRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);

  @override
  String toString() => '$from..$to';
}

/// What the shopkeeper sees the moment the app opens.
class DashboardSummary {
  const DashboardSummary({
    required this.cashSalesPaise,
    required this.creditSalesPaise,
    required this.paymentsReceivedPaise,
    required this.totalOutstandingPaise,
    this.totalPayablePaise = 0,
    this.totalOverduePaise = 0,
    this.customersPast90 = 0,
    required this.billCount,
    this.lowStock = const [],
    this.nearExpiry = const [],
    this.licenceAlerts = const [],
  });

  /// Paid at the counter today (Σ `sales.amount_paid_paise`).
  final int cashSalesPaise;

  /// Went on khata today (Σ payable − paid), i.e. today's new udhaar.
  final int creditSalesPaise;

  /// Collections today (Σ `payments.amount_paise`).
  final int paymentsReceivedPaise;

  /// Every customer's derived balance, summed (Σ `ledger_entries.amount_paise`).
  final int totalOutstandingPaise;

  /// Every supplier's derived balance, summed — the payables side. Sums a
  /// DIFFERENT table, so the two can never contaminate each other
  /// (docs/DECISIONS.md §17).
  final int totalPayablePaise;

  /// Outstanding older than the configured threshold, across all customers.
  /// Derived by the FIFO allocation in khata/domain/aging.dart.
  final int totalOverduePaise;

  /// How many customers have anything in the 90+ bucket.
  final int customersPast90;

  final int billCount;

  /// Carried on the summary rather than fetched separately by the widget: a
  /// FutureBuilder that starts its future in `build` re-runs forever.
  final List<LowStockRow> lowStock;
  final List<NearExpiryRow> nearExpiry;

  /// Licences inside 60 days or already lapsed. Trading on a lapsed licence is
  /// an offence, so these are shown prominently rather than as a badge.
  final List<LicenceStatus> licenceAlerts;

  int get lowStockCount => lowStock.length;
  int get nearExpiryCount => nearExpiry.length;

  int get totalSalesPaise => cashSalesPaise + creditSalesPaise;

  Money get cashSales => Money(cashSalesPaise);
  Money get creditSales => Money(creditSalesPaise);
  Money get paymentsReceived => Money(paymentsReceivedPaise);
  Money get totalOutstanding => Money(totalOutstandingPaise);
  Money get totalPayable => Money(totalPayablePaise);
  Money get totalOverdue => Money(totalOverduePaise);
  Money get totalSales => Money(totalSalesPaise);

  static const empty = DashboardSummary(
    cashSalesPaise: 0,
    creditSalesPaise: 0,
    paymentsReceivedPaise: 0,
    totalOutstandingPaise: 0,
    billCount: 0,
  );
}

/// What kind of document a day-book line came from.
enum DayBookKind { sale, payment }

/// One line of the day book: every sale and every collection, in date order.
class DayBookRow {
  const DayBookRow({
    required this.kind,
    required this.date,
    required this.reference,
    required this.party,
    required this.cashPaise,
    required this.creditPaise,
    this.method,
    this.staffName = '',
  });

  final DayBookKind kind;
  final String date;

  /// Invoice number for a sale; the payment method for a collection.
  final String reference;

  /// Customer name, or empty for a walk-in cash sale.
  final String party;

  /// Money that changed hands (sale: amount paid; payment: amount collected).
  final int cashPaise;

  /// Money that went on khata (sale only; always 0 for a payment).
  final int creditPaise;

  final String? method;

  /// Who rang up the sale or took the payment. Empty when the shop has no staff
  /// configured, or when the row predates staff being added — the day book says
  /// nothing rather than guessing.
  final String staffName;

  int get totalPaise => cashPaise + creditPaise;
}

/// Day-book totals for the selected range. [cashPaise] and [creditPaise] cover
/// sales only; collections are counted separately so the two are never confused.
class DayBookSummary {
  const DayBookSummary({
    required this.rows,
    required this.cashSalesPaise,
    required this.creditSalesPaise,
    required this.paymentsPaise,
  });

  final List<DayBookRow> rows;
  final int cashSalesPaise;
  final int creditSalesPaise;
  final int paymentsPaise;

  int get totalSalesPaise => cashSalesPaise + creditSalesPaise;

  static const empty = DayBookSummary(
    rows: [],
    cashSalesPaise: 0,
    creditSalesPaise: 0,
    paymentsPaise: 0,
  );
}

/// A batch approaching (or past) its expiry date, with the stock still on hand.
class NearExpiryRow {
  const NearExpiryRow({
    required this.productId,
    required this.batchId,
    required this.productName,
    required this.batchNumber,
    required this.expiryDate,
    required this.stockMilli,
    required this.unit,
    required this.daysToExpiry,
  });

  /// Carried so the near-expiry list can offer a write-off in place.
  final String productId;
  final String batchId;

  final String productName;
  final String batchNumber;
  final String expiryDate;
  final int stockMilli;
  final String unit;

  /// Negative once the batch is past its expiry date.
  final int daysToExpiry;

  bool get isExpired => daysToExpiry < 0;

  Quantity get stock => Quantity(stockMilli);
}

/// A product below its reorder level. `reorder_level_milli` has existed since
/// Phase 0 and was never surfaced anywhere until now.
class LowStockRow {
  const LowStockRow({
    required this.productName,
    required this.stockMilli,
    required this.reorderLevelMilli,
    required this.unit,
  });

  final String productName;
  final int stockMilli;
  final int reorderLevelMilli;
  final String unit;

  Quantity get stock => Quantity(stockMilli);
  Quantity get reorderLevel => Quantity(reorderLevelMilli);
  bool get isOut => stockMilli <= 0;
}

/// One row of the FCO statutory stock register: receipts, issues and closing
/// balance for a product (optionally per batch) over a period.
///
/// This is a pure projection of `stock_movements` — the register is the ledger
/// read a particular way, which is why it costs nothing to produce and always
/// reconciles with on-hand stock.
class FcoRegisterRow {
  const FcoRegisterRow({
    required this.productName,
    required this.unit,
    required this.batchNumber,
    required this.expiryDate,
    required this.supplierName,
    required this.openingMilli,
    required this.receiptsMilli,
    required this.issuesMilli,
  });

  final String productName;
  final String unit;

  /// Empty when the register is grouped by product rather than by batch.
  final String batchNumber;
  final String expiryDate;
  final String supplierName;

  /// Stock on hand the instant before the period started.
  final int openingMilli;

  /// Everything received in the period (purchases + positive adjustments).
  final int receiptsMilli;

  /// Everything issued in the period, as a positive number (sales, write-offs).
  final int issuesMilli;

  /// The identity every inspector checks: opening + receipts − issues.
  int get closingMilli => openingMilli + receiptsMilli - issuesMilli;

  Quantity get opening => Quantity(openingMilli);
  Quantity get receipts => Quantity(receiptsMilli);
  Quantity get issues => Quantity(issuesMilli);
  Quantity get closing => Quantity(closingMilli);
}

/// How the FCO register is laid out. Inspectors' expectations vary by state, so
/// the shape is configuration, not code (CLAUDE.md §8).
class FcoRegisterFormat {
  const FcoRegisterFormat({
    this.groupByBatch = true,
    this.showExpiry = true,
    this.showSupplier = false,
    this.showOpening = true,
    this.title = '',
  });

  /// Batch-wise (the FCO default) or consolidated per product.
  final bool groupByBatch;
  final bool showExpiry;
  final bool showSupplier;
  final bool showOpening;

  /// Register heading; blank falls back to the localized default.
  final String title;
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/config/config_keys.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/reports/domain/reports.dart';

import 'support/harness.dart';

void main() {
  late Harness h;

  setUp(() async => h = await newHarness());
  tearDown(() async => h.close());

  Future<({String productId, String batchId})> seedStocked({
    String name = 'Urea 45kg',
    int qtyMilli = 100000,
    String batchNumber = 'B-1',
    String? expiryDate,
    int? reorderLevelMilli,
  }) async {
    final pid = await h.products.create(ProductDraft(
      name: name,
      category: 'fertilizer',
      gstRateBp: 0,
      unit: 'kg',
      salePricePaise: 60000,
      reorderLevelMilli: reorderLevelMilli,
    ));
    await h.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: batchNumber,
        expiryDate: expiryDate,
        qtyMilli: qtyMilli,
        purchasePricePaise: 50000,
      ),
    ]);
    final batches = await h.batches.forProduct(pid);
    return (productId: pid, batchId: batches.first.batch.id);
  }

  SaleLineInput line(String pid, String batchId,
          {int qtyMilli = 2000, int unitPricePaise = 60000}) =>
      SaleLineInput(
        productId: pid,
        batchId: batchId,
        qtyMilli: qtyMilli,
        unitPricePaise: unitPricePaise,
        gstRateBp: 0,
      );

  group('Day book', () {
    test('splits cash vs credit and counts collections separately', () async {
      final s = await seedStocked();
      final alice =
          await h.customers.create(const CustomerDraft(name: 'Alice'));

      // Walk-in cash sale: 2 kg × ₹600 = ₹1200, fully paid.
      await h.billing.recordSale(SaleRequest(
        paymentType: PaymentType.cash,
        amountPaidPaise: 120000,
        lines: [line(s.productId, s.batchId)],
        saleDate: '2026-07-10',
      ));
      // Credit sale to Alice: ₹1200, nothing paid.
      await h.billing.recordSale(SaleRequest(
        customerId: alice,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line(s.productId, s.batchId)],
        saleDate: '2026-07-10',
      ));
      // Split sale: ₹1200, ₹500 paid now.
      await h.billing.recordSale(SaleRequest(
        customerId: alice,
        paymentType: PaymentType.split,
        amountPaidPaise: 50000,
        lines: [line(s.productId, s.batchId)],
        saleDate: '2026-07-10',
      ));
      // A collection is NOT a sale and must not inflate sales totals.
      await h.payments.recordPayment(
        customerId: alice,
        amountPaise: 30000,
        method: 'cash',
        date: '2026-07-10',
      );

      final book = await h.reports
          .dayBook(const DateRange(from: '2026-07-10', to: '2026-07-10'));

      expect(book.cashSalesPaise, 120000 + 0 + 50000);
      expect(book.creditSalesPaise, 0 + 120000 + 70000);
      expect(book.totalSalesPaise, 360000, reason: '3 bills × ₹1200');
      expect(book.paymentsPaise, 30000);
      expect(book.rows.length, 4, reason: '3 sales + 1 payment');
      expect(
        book.rows.where((r) => r.kind == DayBookKind.payment).single.cashPaise,
        30000,
      );
    });

    test('credit total equals the debits the ledger recorded that day',
        () async {
      final s = await seedStocked();
      final bob = await h.customers.create(const CustomerDraft(name: 'Bob'));
      await h.billing.recordSale(SaleRequest(
        customerId: bob,
        paymentType: PaymentType.split,
        amountPaidPaise: 45000,
        lines: [line(s.productId, s.batchId)],
        saleDate: '2026-07-11',
      ));

      final book = await h.reports
          .dayBook(const DateRange(from: '2026-07-11', to: '2026-07-11'));

      // The day book reads the sale document; the ledger is written separately.
      // If these ever disagree, one of the two is lying.
      expect(book.creditSalesPaise, 75000);
      expect(await h.db.customerOutstandingPaise(bob), 75000);
    });

    test('respects the date range boundaries inclusively', () async {
      final s = await seedStocked();
      for (final d in ['2026-07-01', '2026-07-05', '2026-07-09']) {
        await h.billing.recordSale(SaleRequest(
          paymentType: PaymentType.cash,
          amountPaidPaise: 120000,
          lines: [line(s.productId, s.batchId)],
          saleDate: d,
        ));
      }

      final inner = await h.reports
          .dayBook(const DateRange(from: '2026-07-05', to: '2026-07-09'));
      expect(inner.rows.length, 2);

      final edge = await h.reports
          .dayBook(const DateRange(from: '2026-07-01', to: '2026-07-01'));
      expect(edge.rows.length, 1, reason: 'from == to includes that day');
    });
  });

  group('Outstanding summary', () {
    test('is derived per customer and sorted highest first', () async {
      final s = await seedStocked(qtyMilli: 1000000);
      final small =
          await h.customers.create(const CustomerDraft(name: 'Small'));
      final big = await h.customers.create(const CustomerDraft(name: 'Big'));

      await h.billing.recordSale(SaleRequest(
        customerId: small,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line(s.productId, s.batchId)],
      ));
      await h.billing.recordSale(SaleRequest(
        customerId: big,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line(s.productId, s.batchId, qtyMilli: 10000)],
      ));

      final rows = await h.reports.outstandingSummary();

      expect(rows.first.name, 'Big');
      expect(rows.first.outstandingPaise, 600000);
      expect(rows.last.name, 'Small');
      expect(rows.last.outstandingPaise, 120000);
    });

    test('a payment reduces the reported balance exactly', () async {
      final s = await seedStocked();
      final c = await h.customers.create(const CustomerDraft(name: 'Chandra'));
      await h.billing.recordSale(SaleRequest(
        customerId: c,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line(s.productId, s.batchId)],
      ));
      await h.payments
          .recordPayment(customerId: c, amountPaise: 45000, method: 'upi');

      final rows = await h.reports.outstandingSummary();
      expect(rows.single.outstandingPaise, 75000);
    });

    test('customers who owe nothing are left out by default', () async {
      await h.customers.create(const CustomerDraft(name: 'Never bought'));
      expect(await h.reports.outstandingSummary(), isEmpty);
      expect(await h.reports.outstandingSummary(includeSettled: true),
          hasLength(1));
    });
  });

  group('Near expiry and low stock', () {
    test('lists only batches that still have stock', () async {
      final soon = DateTime.now().add(const Duration(days: 30));
      final iso = soon.toIso8601String().substring(0, 10);
      final s = await seedStocked(
          name: 'Expiring', batchNumber: 'E-1', expiryDate: iso);

      expect(await h.reports.nearExpiry(), hasLength(1));

      // Sell the whole batch — an empty batch is no longer a problem.
      await h.billing.recordSale(SaleRequest(
        paymentType: PaymentType.cash,
        amountPaidPaise: 6000000,
        lines: [line(s.productId, s.batchId, qtyMilli: 100000)],
      ));
      expect(await h.reports.nearExpiry(), isEmpty);
    });

    test('flags an already-expired batch with a negative day count', () async {
      final past = DateTime.now().subtract(const Duration(days: 10));
      await seedStocked(
        name: 'Expired',
        batchNumber: 'X-1',
        expiryDate: past.toIso8601String().substring(0, 10),
      );

      final rows = await h.reports.nearExpiry();
      expect(rows.single.isExpired, isTrue);
      expect(rows.single.daysToExpiry, lessThan(0));
    });

    test('low stock uses the reorder level that was never surfaced before',
        () async {
      await seedStocked(
          name: 'Plenty', qtyMilli: 100000, reorderLevelMilli: 10000);
      await seedStocked(
          name: 'Running out',
          batchNumber: 'B-2',
          qtyMilli: 5000,
          reorderLevelMilli: 10000);
      await seedStocked(name: 'No level set', batchNumber: 'B-3');

      final rows = await h.reports.lowStock();
      expect(rows.map((r) => r.productName), ['Running out']);
      expect(rows.single.stockMilli, 5000);
    });
  });

  group('FCO stock register', () {
    test('receipts, issues and closing reconcile to derived stock', () async {
      final s = await seedStocked(qtyMilli: 100000); // received today
      // Issue 30 kg today.
      await h.billing.recordSale(SaleRequest(
        paymentType: PaymentType.cash,
        amountPaidPaise: 1800000,
        lines: [line(s.productId, s.batchId, qtyMilli: 30000)],
      ));

      final today = DateRange.today();
      final rows = await h.reports.fcoRegister(today);
      final row = rows.single;

      expect(row.openingMilli, 0, reason: 'nothing before today');
      expect(row.receiptsMilli, 100000);
      expect(row.issuesMilli, 30000);
      expect(row.closingMilli, 70000);
      // The identity that makes the register trustworthy: the statutory closing
      // balance IS the derived stock, because both are the same ledger.
      expect(row.closingMilli, await h.db.productStockMilli(s.productId));
    });

    test('opening balance carries movements from before the period', () async {
      final pid = await h.products.create(const ProductDraft(
        name: 'DAP',
        category: 'fertilizer',
        gstRateBp: 0,
        unit: 'kg',
      ));
      // Two receipts on different days, via explicit adjustments so the dates
      // are controlled.
      await h.db.customInsert(
        "INSERT INTO stock_movements (id, store_id, product_id, movement_date, "
        "type, qty_delta_milli, source_type, created_at) "
        "VALUES ('m1', '${h.storeId}', '$pid', '2026-06-01', 'adjustment', "
        "50000, 'opening', '2026-06-01T00:00:00Z')",
      );
      await h.db.customInsert(
        "INSERT INTO stock_movements (id, store_id, product_id, movement_date, "
        "type, qty_delta_milli, source_type, created_at) "
        "VALUES ('m2', '${h.storeId}', '$pid', '2026-07-10', 'purchase_in', "
        "20000, 'purchase', '2026-07-10T00:00:00Z')",
      );
      await h.db.customInsert(
        "INSERT INTO stock_movements (id, store_id, product_id, movement_date, "
        "type, qty_delta_milli, source_type, created_at) "
        "VALUES ('m3', '${h.storeId}', '$pid', '2026-07-12', 'sale_out', "
        "-15000, 'sale', '2026-07-12T00:00:00Z')",
      );

      final rows = await h.reports
          .fcoRegister(const DateRange(from: '2026-07-01', to: '2026-07-31'));
      final row = rows.single;

      expect(row.openingMilli, 50000, reason: 'the June receipt');
      expect(row.receiptsMilli, 20000);
      expect(row.issuesMilli, 15000);
      expect(row.closingMilli, 55000);
      expect(row.closingMilli, await h.db.productStockMilli(pid));
    });

    test('movements after the period end are excluded from the closing',
        () async {
      final pid = await h.products.create(const ProductDraft(
        name: 'MOP',
        category: 'fertilizer',
        gstRateBp: 0,
        unit: 'kg',
      ));
      await h.db.customInsert(
        "INSERT INTO stock_movements (id, store_id, product_id, movement_date, "
        "type, qty_delta_milli, source_type, created_at) "
        "VALUES ('a1', '${h.storeId}', '$pid', '2026-07-05', 'purchase_in', "
        "40000, 'purchase', '2026-07-05T00:00:00Z')",
      );
      await h.db.customInsert(
        "INSERT INTO stock_movements (id, store_id, product_id, movement_date, "
        "type, qty_delta_milli, source_type, created_at) "
        "VALUES ('a2', '${h.storeId}', '$pid', '2026-08-02', 'purchase_in', "
        "99000, 'purchase', '2026-08-02T00:00:00Z')",
      );

      final july = await h.reports
          .fcoRegister(const DateRange(from: '2026-07-01', to: '2026-07-31'));

      expect(july.single.closingMilli, 40000,
          reason: 'the August receipt is outside the period');
      expect(await h.db.productStockMilli(pid), 139000,
          reason: 'on-hand today still counts everything');
    });

    test('a purchase inside a wide window is a receipt, not an opening balance',
        () async {
      // Pins the opening/receipts split, which is the whole point of the
      // register. Native behaviour is correct and asserted here; the browser
      // preview disagrees for reasons not yet understood (docs/STATUS.md §2b),
      // so this test is also the reference the web behaviour is wrong against.
      final pid = await h.products.create(const ProductDraft(
          name: 'DAP 50kg', category: 'fertilizer', gstRateBp: 0, unit: 'kg'));
      await h.stock.recordStockIn(purchaseDate: '2026-06-20', lines: [
        StockInLine(
            productId: pid,
            batchNumber: 'DAP-2606',
            qtyMilli: 3000000,
            purchasePricePaise: 1),
      ]);

      final wide = await h.reports
          .fcoRegister(const DateRange(from: '2020-01-01', to: '2026-07-31'));
      expect(wide.single.openingMilli, 0);
      expect(wide.single.receiptsMilli, 3000000);

      // The same movement is an opening balance for a later window.
      final july = await h.reports
          .fcoRegister(const DateRange(from: '2026-07-01', to: '2026-07-31'));
      expect(july.single.openingMilli, 3000000);
      expect(july.single.receiptsMilli, 0);
      expect(july.single.closingMilli, 3000000);
    });

    test('grouping by product consolidates batches; by batch splits them',
        () async {
      final pid = await h.products.create(const ProductDraft(
        name: 'Urea',
        category: 'fertilizer',
        gstRateBp: 0,
        unit: 'kg',
      ));
      await h.stock.recordStockIn(lines: [
        StockInLine(
            productId: pid,
            batchNumber: 'L-1',
            qtyMilli: 40000,
            purchasePricePaise: 1),
        StockInLine(
            productId: pid,
            batchNumber: 'L-2',
            qtyMilli: 60000,
            purchasePricePaise: 1),
      ]);
      final today = DateRange.today();

      final byBatch = await h.reports.fcoRegister(today,
          format: const FcoRegisterFormat(groupByBatch: true));
      expect(byBatch, hasLength(2));
      expect(byBatch.map((r) => r.batchNumber).toSet(), {'L-1', 'L-2'});

      final byProduct = await h.reports.fcoRegister(today,
          format: const FcoRegisterFormat(groupByBatch: false));
      expect(byProduct, hasLength(1));
      expect(byProduct.single.receiptsMilli, 100000);
      expect(byProduct.single.batchNumber, isEmpty);
    });
  });

  group('Dashboard', () {
    test('today\'s split, udhaar total and alert counts are all derived',
        () async {
      final today = DateRange.today().from;
      final s = await seedStocked(qtyMilli: 100000, reorderLevelMilli: 200000);
      final c = await h.customers.create(const CustomerDraft(name: 'Deepak'));

      await h.billing.recordSale(SaleRequest(
        paymentType: PaymentType.cash,
        amountPaidPaise: 120000,
        lines: [line(s.productId, s.batchId)],
        saleDate: today,
      ));
      await h.billing.recordSale(SaleRequest(
        customerId: c,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line(s.productId, s.batchId)],
        saleDate: today,
      ));
      await h.payments.recordPayment(
          customerId: c, amountPaise: 20000, method: 'cash', date: today);

      final summary = await h.reports.dashboardSummary();

      expect(summary.cashSalesPaise, 120000);
      expect(summary.creditSalesPaise, 120000);
      expect(summary.paymentsReceivedPaise, 20000);
      expect(summary.totalOutstandingPaise, 100000, reason: '₹1200 − ₹200');
      expect(summary.billCount, 2);
      expect(summary.lowStockCount, 1, reason: 'reorder level is above stock');
    });

    test('yesterday\'s sales do not count towards today', () async {
      final s = await seedStocked();
      await h.billing.recordSale(SaleRequest(
        paymentType: PaymentType.cash,
        amountPaidPaise: 120000,
        lines: [line(s.productId, s.batchId)],
        saleDate: '2020-01-01',
      ));

      final summary = await h.reports.dashboardSummary();
      expect(summary.cashSalesPaise, 0);
      expect(summary.billCount, 0);
    });
  });

  group('CSV export', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('kk-report-csv');
      await h.config.setString(ConfigKeys.backupFolder, tmp.path);
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('writes the rows it was given to a timestamped file', () async {
      final result = await h.exporter.writeCsv('day-book', [
        ['Date', 'Party', 'Cash'],
        ['2026-07-10', 'Ramesh, S/O Suresh', '1,200.00'],
      ]);

      expect(result.ok, isTrue, reason: result.detail);
      expect(result.path, contains('day-book'));
      expect(result.path, endsWith('.csv'));

      final text = File(result.path!).readAsStringSync();
      expect(text, contains('Date,Party,Cash'));
      expect(text, contains('"Ramesh, S/O Suresh"'),
          reason: 'a comma in a name must not split the column');
    });

    test('reports failure instead of silently writing nowhere', () async {
      await h.config.setString(ConfigKeys.backupFolder, '');
      final result = await h.exporter.writeCsv('day-book', [
        ['a']
      ]);
      expect(result.ok, isFalse);
      expect(result.detail, isNotNull);
    });
  });
}

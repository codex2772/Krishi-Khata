import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/config/config_keys.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/reports/ui/reports_screen.dart';
import 'package:krishi_khata/ui/theme/app_theme.dart';

import 'support/harness.dart';

Future<void> _pumpReports(WidgetTester tester, Harness h) async {
  // The register is a wide data grid; give it the desktop it targets.
  tester.view.physicalSize = const Size(1800, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
      wrapScreen(h, const ReportsScreen(), theme: AppTheme.light()));
  await tester.pumpAndSettle();
}

void main() {
  late Harness h;

  setUp(() async => h = await newHarness());
  tearDown(() async => h.close());

  Future<void> seedSales() async {
    final pid = await h.products.create(const ProductDraft(
      name: 'Urea 45kg',
      category: 'fertilizer',
      gstRateBp: 0,
      unit: 'kg',
      salePricePaise: 60000,
    ));
    await h.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B-1',
        expiryDate: '2027-03-01',
        qtyMilli: 100000,
        purchasePricePaise: 50000,
      ),
    ]);
    final batches = await h.batches.forProduct(pid);
    final cid = await h.customers.create(const CustomerDraft(name: 'Ramesh'));
    await h.billing.recordSale(SaleRequest(
      customerId: cid,
      paymentType: PaymentType.credit,
      amountPaidPaise: 0,
      lines: [
        SaleLineInput(
          productId: pid,
          batchId: batches.first.batch.id,
          qtyMilli: 2000,
          unitPricePaise: 60000,
          gstRateBp: 0,
        )
      ],
    ));
  }

  testWidgets('opens on the day book and lists the period\'s activity',
      (tester) async {
    await seedSales();
    await _pumpReports(tester, h);

    expect(find.text('Day book'), findsWidgets);
    expect(find.text('Ramesh'), findsOneWidget);
    expect(find.text('₹1,200.00'), findsWidgets);
  });

  testWidgets('switches to the outstanding summary', (tester) async {
    await seedSales();
    await _pumpReports(tester, h);

    await tester.tap(find.text('Outstanding summary'));
    await tester.pumpAndSettle();

    expect(find.text('Customer'), findsOneWidget, reason: 'grid header');
    expect(find.text('Ramesh'), findsOneWidget);
    expect(find.text('Total udhaar'), findsOneWidget);
  });

  testWidgets('the FCO register shows receipts, issues and closing',
      (tester) async {
    await seedSales();
    await _pumpReports(tester, h);

    await tester.tap(find.text('FCO stock register'));
    await tester.pumpAndSettle();

    expect(find.text('Receipts'), findsOneWidget);
    expect(find.text('Issues'), findsOneWidget);
    expect(find.text('Closing'), findsOneWidget);
    expect(
        find.textContaining('Stock register of fertilizers'), findsOneWidget);
    // 100 kg in, 2 kg out ⇒ 98 kg closing.
    expect(find.textContaining('98 kg'), findsOneWidget);
  });

  testWidgets('the register heading and columns follow the configured format',
      (tester) async {
    await seedSales();
    await h.config.setString(ConfigKeys.fcoTitle, 'Form O — Maharashtra');
    await h.config.setString(ConfigKeys.fcoShowSupplier, '1');
    await h.config.setString(ConfigKeys.fcoShowOpening, '0');

    await _pumpReports(tester, h);
    await tester.tap(find.text('FCO stock register'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Form O — Maharashtra'), findsOneWidget);
    expect(find.text('Supplier'), findsOneWidget);
    expect(find.text('Opening'), findsNothing);
  });

  testWidgets('offers an export for the report on screen', (tester) async {
    // The file-writing half is covered in backup_test.dart / reports_test.dart,
    // outside the widget-test zone — real file I/O never completes inside it.
    await seedSales();
    await _pumpReports(tester, h);

    expect(find.byKey(const Key('reports-export')), findsOneWidget);
    expect(find.text('Export CSV'), findsOneWidget);
  });

  testWidgets('an empty period says so rather than showing a blank grid',
      (tester) async {
    await _pumpReports(tester, h);
    expect(find.text('Nothing in this period.'), findsOneWidget);
  });
}

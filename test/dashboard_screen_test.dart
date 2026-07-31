import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/config/config_keys.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';
import 'package:krishi_khata/features/dashboard/ui/dashboard_screen.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/ui/theme/app_theme.dart';

import 'support/harness.dart';

Future<void> _pumpDashboard(WidgetTester tester, Harness h) async {
  tester.view.physicalSize = const Size(1400, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
      wrapScreen(h, const DashboardScreen(), theme: AppTheme.light()));
  await tester.pumpAndSettle();
}

/// Pump in small steps for [total], letting async work land without waiting for
/// a "settled" tree that a SnackBar timer prevents.
Future<void> _pumpFor(WidgetTester tester, Duration total) async {
  const step = Duration(milliseconds: 50);
  for (var elapsed = Duration.zero; elapsed < total; elapsed += step) {
    await tester.pump(step);
  }
}

/// Let the SnackBar's auto-dismiss timer expire, so the test does not end with
/// a pending timer.
Future<void> _drainSnackBar(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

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

  testWidgets('shows today\'s cash / khata split and the udhaar total',
      (tester) async {
    final s = await seedStocked();
    final c = await h.customers.create(const CustomerDraft(name: 'Deepak'));
    await h.billing.recordSale(SaleRequest(
      paymentType: PaymentType.cash,
      amountPaidPaise: 120000,
      lines: [
        SaleLineInput(
            productId: s.productId,
            batchId: s.batchId,
            qtyMilli: 2000,
            unitPricePaise: 60000,
            gstRateBp: 0)
      ],
    ));
    await h.billing.recordSale(SaleRequest(
      customerId: c,
      paymentType: PaymentType.credit,
      amountPaidPaise: 0,
      lines: [
        SaleLineInput(
            productId: s.productId,
            batchId: s.batchId,
            qtyMilli: 1000,
            unitPricePaise: 60000,
            gstRateBp: 0)
      ],
    ));

    await _pumpDashboard(tester, h);

    expect(find.text('Today\'s sales'), findsOneWidget);
    expect(find.text('₹1,200.00'), findsOneWidget, reason: 'cash tile');
    // ₹600 shows twice: today's khata sales, and the derived udhaar total.
    expect(find.text('₹600.00'), findsNWidgets(2));
    expect(find.text('2 bills'), findsOneWidget);
  });

  testWidgets('surfaces low stock using the reorder level', (tester) async {
    await seedStocked(
        name: 'Running out', qtyMilli: 5000, reorderLevelMilli: 10000);
    await seedStocked(name: 'Plenty', batchNumber: 'B-9', qtyMilli: 900000);

    await _pumpDashboard(tester, h);

    expect(find.text('Low stock'), findsOneWidget);
    expect(find.text('Running out'), findsOneWidget);
    expect(find.text('Plenty'), findsNothing);
    expect(find.text('Low'), findsOneWidget, reason: 'the low-stock pill');
  });

  testWidgets('surfaces near-expiry batches that still have stock',
      (tester) async {
    final soon = DateTime.now()
        .add(const Duration(days: 20))
        .toIso8601String()
        .substring(0, 10);
    await seedStocked(
        name: 'Expiring soon', batchNumber: 'E-1', expiryDate: soon);

    await _pumpDashboard(tester, h);

    expect(find.text('Near expiry'), findsWidgets);
    expect(find.text('Expiring soon'), findsOneWidget);
    expect(find.textContaining('20 days left'), findsOneWidget);
  });

  testWidgets('says so plainly when there is nothing to worry about',
      (tester) async {
    await _pumpDashboard(tester, h);

    expect(find.text('Nothing below its reorder level.'), findsOneWidget);
    expect(find.text('No batches expiring soon.'), findsOneWidget);
  });

  testWidgets('shows when the shop has never backed up, and offers the button',
      (tester) async {
    await _pumpDashboard(tester, h);

    expect(find.text('Never backed up'), findsOneWidget);
    expect(find.byKey(const Key('dashboard-backup-now')), findsOneWidget);
  });

  testWidgets('renders the last-backup time once one has been recorded',
      (tester) async {
    // Set the marker directly: actually writing files is exercised end-to-end
    // in backup_test.dart, which runs outside the widget-test zone (real file
    // I/O never completes inside it).
    await h.config
        .setString(ConfigKeys.lastBackupAt, '2026-07-30T09:15:00.000Z');

    await _pumpDashboard(tester, h);

    expect(find.textContaining('Last backup 2026-07-30'), findsOneWidget);
    expect(find.text('Never backed up'), findsNothing);
  });

  testWidgets('a backup with no folder set reports it instead of pretending',
      (tester) async {
    await _pumpDashboard(tester, h);

    await tester.tap(find.byKey(const Key('dashboard-backup-now')));
    await _pumpFor(tester, const Duration(milliseconds: 600));

    expect(find.textContaining('No backup folder set'), findsOneWidget);
    expect(find.text('Never backed up'), findsOneWidget);

    await _drainSnackBar(tester);
  });
}

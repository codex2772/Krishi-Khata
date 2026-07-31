import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/ui/billing_screen.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/inventory/ui/inventory_screen.dart';
import 'package:krishi_khata/features/khata/ui/customer_statement_screen.dart';
import 'package:krishi_khata/features/khata/ui/khata_list_screen.dart';
import 'package:krishi_khata/features/khata/ui/record_payment_screen.dart';
import 'package:krishi_khata/ui/theme/app_theme.dart';

import 'support/harness.dart';

/// Renders every priority screen in the **Hindi** locale under the real design
/// system and asserts there is no layout overflow — the guard for the launch
/// requirement that Devanagari must not clip or blow out a dense row.
void main() {
  const hi = Locale('hi');

  // A laptop-sized surface, matching the desktop target.
  Future<void> desktop(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<Harness> seed() async {
    final h = await newHarness();
    final pid = await h.products.create(const ProductDraft(
      name: 'Urea 45kg',
      nameHi: 'यूरिया ४५ किग्रा', // real Devanagari, with matras
      category: 'fertilizer',
      gstRateBp: 500,
      unit: 'kg',
      salePricePaise: 26600,
      reorderLevelMilli: 500000, // force the "Low" pill to render in Hindi
    ));
    await h.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'UR-2606',
        qtyMilli: 100000,
        purchasePricePaise: 26000,
      ),
    ]);
    return h;
  }

  testWidgets('Inventory renders in Hindi without clipping', (tester) async {
    await desktop(tester);
    final h = await seed();
    await tester.pumpWidget(wrapScreen(h, const InventoryScreen(),
        locale: hi, theme: AppTheme.light()));
    await tester.pumpAndSettle();

    // 'स्टॉक' is both the screen title (Inventory) and the Stock column header,
    // so scope the assertion to the app bar.
    expect(
        find.widgetWithText(AppBar, 'स्टॉक'), findsOneWidget); // inventoryTitle
    expect(find.text('यूरिया ४५ किग्रा'), findsOneWidget); // Hindi product name
    expect(tester.takeException(), isNull); // no RenderFlex overflow
    await h.close();
  });

  testWidgets('Khata list renders in Hindi without clipping', (tester) async {
    await desktop(tester);
    final h = await seed();
    final id = await h.customers
        .create(const CustomerDraft(name: 'रमेश पाटील', village: 'शिरूर'));
    await h.ledger
        .recordOpeningFor(customerId: id, amountPaise: 12500000); // ₹1,25,000

    await tester.pumpWidget(wrapScreen(h, const KhataListScreen(),
        locale: hi, theme: AppTheme.light()));
    await tester.pumpAndSettle();

    expect(find.text('कुल उधार'.toUpperCase()), findsOneWidget); // banner label
    expect(find.text('रमेश पाटील'), findsOneWidget);
    // Indian lakh grouping intact — shown in both the banner total and the row.
    expect(find.text('₹1,25,000.00'), findsWidgets);
    expect(tester.takeException(), isNull);
    await h.close();
  });

  testWidgets('Customer statement + record payment render in Hindi',
      (tester) async {
    await desktop(tester);
    final h = await seed();
    final id = await h.customers
        .create(const CustomerDraft(name: 'सीता देवी', village: 'बारामती'));
    await h.ledger.recordOpeningFor(customerId: id, amountPaise: 80000);
    final customer = (await h.customers.getById(id))!;

    await tester.pumpWidget(wrapPushed(
        h, CustomerStatementScreen(customer: customer),
        locale: hi, theme: AppTheme.light()));
    await tester.pumpAndSettle();

    expect(find.text('शुरुआती बकाया'), findsWidgets); // ledgerOpening label
    expect(tester.takeException(), isNull);

    // Push into record-payment (bottom bar) and confirm it too is clean in Hindi.
    await tester.tap(find.byKey(const Key('open-record-payment')));
    await tester.pumpAndSettle();
    expect(find.byType(RecordPaymentScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await h.close();
  });

  testWidgets('Billing renders in Hindi without clipping', (tester) async {
    await desktop(tester);
    final h = await seed();
    await tester.pumpWidget(wrapScreen(h, const BillingScreen(),
        locale: hi, theme: AppTheme.light()));
    await tester.pumpAndSettle();

    expect(find.text('नया बिल'), findsOneWidget); // billingTitle
    expect(find.text('देय'), findsOneWidget); // payableLabel
    expect(tester.takeException(), isNull);
    await h.close();
  });
}

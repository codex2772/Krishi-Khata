import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/ui/billing_screen.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';

import 'support/harness.dart';

void main() {
  Future<(Harness, String)> seed(String barcode) async {
    final h = await newHarness(); // composition scheme
    final pid = await h.products.create(ProductDraft(
      name: 'Sulphur Dust',
      category: 'pesticide',
      gstRateBp: 500,
      unit: 'kg',
      barcode: barcode,
      salePricePaise: 60000, // ₹600/kg
    ));
    await h.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B-1',
        qtyMilli: 100000,
        purchasePricePaise: 50000,
      ),
    ]);
    return (h, pid);
  }

  testWidgets(
      'scan → cash sale writes stock-out, no khata, shows a GST-free '
      'Bill of Supply', (tester) async {
    final (h, pid) = await seed('8901');
    await tester.pumpWidget(wrapPushed(h, const BillingScreen()));
    await tester.pumpAndSettle();

    // Barcode-wedge: scanner types the code + Enter → a line is added.
    await tester.enterText(find.byKey(const Key('bill-scan')), '8901');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('Sulphur Dust'), findsOneWidget);
    // qty 1 × ₹600 → payable ₹600.00 (composition: no GST, whole rupee).
    expect(find.byKey(const Key('payable-total')), findsOneWidget);
    expect(find.text('₹600.00'), findsWidgets);

    // Payment defaults to cash; save.
    await tester.tap(find.byKey(const Key('save-bill')));
    await tester.pumpAndSettle();

    // The Bill of Supply is shown — and mentions no GST/CGST/SGST anywhere.
    expect(find.widgetWithText(AppBar, 'Bill of supply'), findsOneWidget);
    expect(find.text('BILL OF SUPPLY'), findsOneWidget);
    expect(find.textContaining('GST'), findsNothing);
    expect(find.textContaining('CGST'), findsNothing);
    expect(find.textContaining('SGST'), findsNothing);

    // Stock went out; nothing on khata for a cash sale.
    expect(await h.db.productStockMilli(pid), 99000); // 100 − 1 kg
    final led = await h.db
        .customSelect('SELECT COUNT(*) AS n FROM ledger_entries')
        .getSingle();
    expect(led.read<int>('n'), 0);

    await h.close();
  });

  testWidgets('credit sale to a customer writes a signed khata debit',
      (tester) async {
    final (h, _) = await seed('7777');
    await h.customers.create(const CustomerDraft(name: 'Ram Kumar'));

    await tester.pumpWidget(wrapPushed(h, const BillingScreen()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('bill-scan')), '7777');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    // Switch to Credit → the customer picker appears; choose the customer.
    await tester.tap(find.text('Credit'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('customer-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ram Kumar').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('save-bill')));
    await tester.pumpAndSettle();

    // The bill shows the on-credit balance, still with no GST.
    expect(find.byKey(const Key('bos-balance')), findsOneWidget);
    expect(find.textContaining('GST'), findsNothing);

    // One DEBIT ledger row for the full ₹600 (positive sign, §4-5).
    final led = await h.db
        .customSelect(
            'SELECT type, amount_paise, source_type FROM ledger_entries')
        .get();
    expect(led.length, 1);
    expect(led.single.read<String>('type'), 'debit');
    expect(led.single.read<int>('amount_paise'), 60000);
    expect(led.single.read<String>('source_type'), 'sale');

    await h.close();
  });
}

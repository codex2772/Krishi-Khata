import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/ui/subsidized_capture_screen.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';

import 'support/harness.dart';

void main() {
  testWidgets('PoS capture records stock-out + pos_txn_id, no bill, no khata',
      (tester) async {
    final h = await newHarness();
    final pid = await h.products.create(const ProductDraft(
      name: 'Urea',
      category: 'fertilizer',
      gstRateBp: 500,
      unit: 'kg',
      isSubsidizedFertilizer: true,
    ));
    await h.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B-1',
        qtyMilli: 100000,
        purchasePricePaise: 26000,
      ),
    ]);

    await tester.pumpWidget(wrapPushed(h, const SubsidizedCaptureScreen()));
    await tester.pumpAndSettle();

    // Pick the product (FEFO batch is auto-suggested).
    await tester.tap(find.descendant(
      of: find.byKey(const Key('pos-product-picker')),
      matching: find.byType(TextField),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Urea').last);
    await tester.pumpAndSettle();

    // ≤5s capture: qty, amount the govt PoS billed, and the PoS txn id.
    await tester.enterText(find.byKey(const Key('pos-qty')), '5');
    await tester.enterText(find.byKey(const Key('pos-amount')), '1350');
    await tester.enterText(find.byKey(const Key('pos-txn')), 'POS-XYZ-1');

    await tester.tap(find.byKey(const Key('save-pos')));
    await tester.pumpAndSettle();

    // Same append-only stock-out as a normal sale (100 − 5 kg).
    expect(await h.db.productStockMilli(pid), 95000);

    // The sale stores pos_txn_id and carries no GST — and no Bill of Supply was
    // shown (we're back on the launcher).
    final sale = await h.db
        .customSelect('SELECT pos_txn_id, gst_paise FROM sales')
        .getSingle();
    expect(sale.read<String?>('pos_txn_id'), 'POS-XYZ-1');
    expect(sale.read<int>('gst_paise'), 0);
    expect(find.text('Bill of supply'), findsNothing);

    // Cash capture → nothing on khata.
    final led = await h.db
        .customSelect('SELECT COUNT(*) AS n FROM ledger_entries')
        .getSingle();
    expect(led.read<int>('n'), 0);

    await h.close();
  });
}

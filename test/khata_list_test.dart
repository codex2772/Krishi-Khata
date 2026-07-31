import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/khata/ui/khata_list_screen.dart';

import 'support/harness.dart';

void main() {
  testWidgets(
      'customers are sorted by outstanding (highest first) with total '
      'udhaar and search', (tester) async {
    final h = await newHarness();
    final ram = await h.customers
        .create(const CustomerDraft(name: 'Ram', village: 'Rampur'));
    final sita = await h.customers
        .create(const CustomerDraft(name: 'Sita', phone: '9990001111'));
    await h.ledger
        .recordOpeningFor(customerId: ram, amountPaise: 50000); // ₹500
    await h.ledger
        .recordOpeningFor(customerId: sita, amountPaise: 120000); // ₹1200

    await tester.pumpWidget(wrapPushed(h, const KhataListScreen()));
    await tester.pumpAndSettle();

    // Total udhaar across the shop.
    expect(find.byKey(const Key('total-udhaar')), findsOneWidget);
    expect(find.text('₹1,700.00'), findsOneWidget);

    // Both shown with their outstanding.
    expect(find.text('₹1,200.00'), findsOneWidget);
    expect(find.text('₹500.00'), findsOneWidget);

    // Highest first: Sita (₹1200) sits above Ram (₹500).
    final sitaY = tester.getTopLeft(find.text('Sita')).dy;
    final ramY = tester.getTopLeft(find.text('Ram')).dy;
    expect(sitaY, lessThan(ramY));

    // Search filters (by name here; the query also matches phone/village).
    await tester.enterText(find.byType(TextField).first, 'sit');
    await tester.pumpAndSettle();
    expect(find.text('Sita'), findsOneWidget);
    expect(find.text('Ram'), findsNothing);

    await h.close();
  });
}

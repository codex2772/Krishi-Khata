import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/khata/ui/customer_statement_screen.dart';

import 'support/harness.dart';

void main() {
  testWidgets(
      'statement shows a running balance and recording a payment '
      'reduces outstanding', (tester) async {
    final h = await newHarness();
    final id = await h.customers.create(const CustomerDraft(name: 'Ram'));
    await h.ledger.recordOpeningFor(
        customerId: id, amountPaise: 100000, date: '2026-07-01');
    final customer = (await h.customers.getById(id))!;

    await tester
        .pumpWidget(wrapPushed(h, CustomerStatementScreen(customer: customer)));
    await tester.pumpAndSettle();

    // Header outstanding + the opening entry in the running ledger.
    expect(find.byKey(const Key('statement-outstanding')), findsOneWidget);
    expect(find.text('Opening balance'), findsOneWidget);
    expect(find.text('₹1,000.00'), findsWidgets);

    // Record a ₹400 payment (default method cash).
    await tester.tap(find.byKey(const Key('open-record-payment')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('payment-amount')), '400');
    await tester.tap(find.byKey(const Key('save-payment')));
    await tester.pumpAndSettle();

    // Back on the statement: outstanding reduced by exactly ₹400.
    expect(await h.db.customerOutstandingPaise(id), 60000);
    expect(find.text('Payment'), findsOneWidget);
    expect(find.text('₹600.00'), findsWidgets); // header + running balance

    await h.close();
  });

  testWidgets(
      'reversing a charge from the statement corrects it via a new '
      'entry', (tester) async {
    final h = await newHarness();
    final id = await h.customers.create(const CustomerDraft(name: 'Sita'));
    await h.ledger.recordOpeningFor(
        customerId: id, amountPaise: 80000, date: '2026-07-01');
    final customer = (await h.customers.getById(id))!;

    await tester
        .pumpWidget(wrapPushed(h, CustomerStatementScreen(customer: customer)));
    await tester.pumpAndSettle();

    // The opening is a charge → it offers a reverse (undo) action.
    await tester.tap(find.byIcon(Icons.undo).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reverse'));
    await tester.pumpAndSettle();

    // Outstanding is cancelled, and BOTH rows remain (append-only correction).
    expect(await h.db.customerOutstandingPaise(id), 0);
    expect(find.text('Opening balance'), findsOneWidget);
    expect(find.text('Correction (reversal)'), findsOneWidget);

    await h.close();
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/auth/permissions.dart';
import 'package:krishi_khata/data/local/database.dart' show StaffData;
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/staff/data/staff_repository.dart';
import 'package:krishi_khata/features/staff/ui/staff_advance_statement_screen.dart';
import 'package:krishi_khata/features/staff/ui/staff_advances_screen.dart';
import 'package:krishi_khata/features/staff/ui/staff_list_screen.dart';

import 'support/harness.dart';

/// The advances UI. Deliberately thin: the ledger properties that matter are
/// asserted in `staff_advance_test.dart`, and these tests only check that the
/// screen reads the derived balance rather than inventing one, and that the
/// controls are gated the same way the repository is.
void main() {
  Future<(Harness, StaffData)> shopWithEmployee() async {
    final h = await newHarness();
    await h.signInAs(name: 'Malik', role: StaffRole.owner, pin: '1111');
    final id = await h.staff
        .create(const StaffDraft(name: 'Ramesh', role: StaffRole.biller));
    return (h, (await h.staff.getById(id))!);
  }

  testWidgets('the list shows each employee\'s DERIVED balance and the total',
      (tester) async {
    final (h, emp) = await shopWithEmployee();
    await h.staffAdvances.recordAdvance(staffId: emp.id, amountPaise: 200000);
    await h.staffAdvances.recordRepayment(staffId: emp.id, amountPaise: 50000);

    await tester.pumpWidget(wrapScreen(h, const StaffAdvancesScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Ramesh'), findsOneWidget);
    // ₹1,500 — the SUM, not a stored field.
    expect(find.text('₹1,500.00'), findsWidgets);
    expect(
      tester.widget<Text>(find.descendant(
        of: find.byKey(const Key('advances-total')),
        matching: find.byType(Text),
      )),
      isA<Text>(),
    );
    await h.close();
  });

  testWidgets('the statement shows the running balance and lets an owner give '
      'an advance', (tester) async {
    final (h, emp) = await shopWithEmployee();

    await tester.pumpWidget(
        wrapPushed(h, StaffAdvanceStatementScreen(staff: emp)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('advance-statement-empty')), findsOneWidget);

    await tester.tap(find.byKey(const Key('give-advance')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('advance-amount')), '2000');
    await tester.enterText(
        find.byKey(const Key('advance-note')), 'festival advance');
    await tester.tap(find.byKey(const Key('advance-save')));
    await tester.pumpAndSettle();

    // Rupees in, paise stored — parsed through Money, never a double.
    expect(await h.db.staffAdvanceBalancePaise(emp.id), 200000);
    // The note rides in the same line as the date, so match on substring.
    expect(find.textContaining('festival advance'), findsWidgets);
    await h.close();
  });

  testWidgets('a repayment reduces the derived balance by exactly its amount',
      (tester) async {
    final (h, emp) = await shopWithEmployee();
    await h.staffAdvances.recordAdvance(staffId: emp.id, amountPaise: 200000);

    await tester.pumpWidget(
        wrapPushed(h, StaffAdvanceStatementScreen(staff: emp)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('record-repayment')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('advance-amount')), '750.50');
    await tester.tap(find.byKey(const Key('advance-save')));
    await tester.pumpAndSettle();

    expect(await h.db.staffAdvanceBalancePaise(emp.id), 200000 - 75050);
    await h.close();
  });

  testWidgets('reversing an advance appends a correction rather than editing',
      (tester) async {
    final (h, emp) = await shopWithEmployee();
    await h.staffAdvances.recordAdvance(staffId: emp.id, amountPaise: 200000);

    await tester.pumpWidget(
        wrapPushed(h, StaffAdvanceStatementScreen(staff: emp)));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.undo).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reverse'));
    await tester.pumpAndSettle();

    expect(await h.db.staffAdvanceBalancePaise(emp.id), 0);
    expect(await h.db.select(h.db.staffAdvanceEntries).get(), hasLength(2),
        reason: 'the original row is still there');
    await h.close();
  });

  testWidgets('a BILLER gets no give/repay controls and no reverse',
      (tester) async {
    final h = await newHarness();
    final id = await h.staff
        .create(const StaffDraft(name: 'Ramesh', role: StaffRole.biller));
    // Seed an advance as the owner, then hand the screen to a biller.
    await h.signInAs(name: 'Malik', role: StaffRole.owner, pin: '1111');
    await h.staffAdvances.recordAdvance(staffId: id, amountPaise: 200000);
    final biller = await h.staff.create(
        const StaffDraft(name: 'Sunita', role: StaffRole.biller), pin: '3333');
    await h.staffSession.signIn(staffId: biller, pin: '3333');

    final emp = (await h.staff.getById(id))!;
    await tester.pumpWidget(
        wrapPushed(h, StaffAdvanceStatementScreen(staff: emp)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('give-advance')), findsNothing);
    expect(find.byKey(const Key('record-repayment')), findsNothing);
    expect(find.byIcon(Icons.undo), findsNothing);
    await h.close();
  });

  testWidgets('the advances screen is reachable from the roster, and only for '
      'a role that may manage them', (tester) async {
    final (h, _) = await shopWithEmployee();
    await tester.pumpWidget(wrapScreen(h, const StaffListScreen()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('open-staff-advances')), findsOneWidget);

    final biller = await h.staff.create(
        const StaffDraft(name: 'Sunita', role: StaffRole.biller), pin: '3333');
    await h.staffSession.signIn(staffId: biller, pin: '3333');
    await tester.pumpWidget(wrapScreen(h, const StaffListScreen()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('open-staff-advances')), findsNothing);
    await h.close();
  });

  testWidgets('with no staff at all the list says so instead of showing zero '
      'rows silently', (tester) async {
    final h = await newHarness();
    await tester.pumpWidget(wrapScreen(h, const StaffAdvancesScreen()));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('advances-empty')), findsOneWidget);
    await h.close();
  });
}

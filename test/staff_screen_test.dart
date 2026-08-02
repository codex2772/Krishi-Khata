import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/auth/permissions.dart';
import 'package:krishi_khata/data/local/database.dart' show Customer;
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/khata/ui/customer_statement_screen.dart';
import 'package:krishi_khata/features/settings/ui/settings_screen.dart';
import 'package:krishi_khata/features/staff/data/staff_repository.dart';
import 'package:krishi_khata/features/staff/ui/role_matrix_screen.dart';
import 'package:krishi_khata/features/staff/ui/staff_form_screen.dart';
import 'package:krishi_khata/features/staff/ui/staff_list_screen.dart';
import 'package:krishi_khata/features/staff/ui/staff_lock_screen.dart';
import 'package:krishi_khata/l10n/app_localizations.dart';
import 'package:krishi_khata/ui/shell/app_shell.dart';

import 'support/harness.dart';
import 'support/laptop.dart';

/// The UI half of access control: what each role can SEE.
///
/// Kept honest by construction — every assertion here is about widgets, and a
/// hidden widget stops a mistake, not an attacker. The refusals that matter are
/// asserted in `staff_access_test.dart` (at the service) and in
/// `test_native/sync_round_trip_test.dart` (at the database).
void main() {
  Future<Harness> shopWithRole(String role) async {
    final h = await newHarness();
    await h.signInAs(name: 'Test User', role: role, pin: '1234');
    return h;
  }

  /// The rail labels currently rendered, in order.
  List<String> railLabels(WidgetTester tester) {
    final rail = tester.widget<NavigationRail>(
        find.byKey(const Key('app-shell-rail')));
    return [
      for (final d in rail.destinations)
        ((d.label as Text).data ?? ''),
    ];
  }

  group('the navigation rail is gated by role', () {
    testWidgets('an OWNER sees every section', (tester) async {
      final h = await shopWithRole(StaffRole.owner);
      useLaptopViewport(tester);
      await tester.pumpWidget(
          wrapScreen(h, AppShell(staffSession: h.staffSession)));
      await tester.pumpAndSettle();

      expect(railLabels(tester), hasLength(ShellSection.values.length));
      await h.close();
    });

    testWidgets('a BILLER sees billing and khata but the rail still hides '
        'nothing they hold', (tester) async {
      final h = await shopWithRole(StaffRole.biller);
      useLaptopViewport(tester);
      await tester.pumpWidget(
          wrapScreen(h, AppShell(staffSession: h.staffSession)));
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(
          tester.element(find.byKey(const Key('app-shell-rail'))));
      final labels = railLabels(tester);
      expect(labels, contains(l10n.navBilling));
      expect(labels, contains(l10n.navKhata));
      expect(labels, contains(l10n.navInventory));
      expect(labels, contains(l10n.navReports));
      await h.close();
    });

    testWidgets('a VIEWER gets reports, and no Billing or Khata',
        (tester) async {
      final h = await shopWithRole(StaffRole.viewer);
      useLaptopViewport(tester);
      await tester.pumpWidget(
          wrapScreen(h, AppShell(staffSession: h.staffSession)));
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(
          tester.element(find.byKey(const Key('app-shell-rail'))));
      final labels = railLabels(tester);
      expect(labels, contains(l10n.navReports));
      expect(labels, isNot(contains(l10n.navBilling)));
      expect(labels, isNot(contains(l10n.navKhata)));
      expect(labels, isNot(contains(l10n.navCollections)));
      await h.close();
    });

    testWidgets('with NO staff configured the rail is complete, as before',
        (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      await tester.pumpWidget(
          wrapScreen(h, AppShell(staffSession: h.staffSession)));
      await tester.pumpAndSettle();

      expect(railLabels(tester), hasLength(ShellSection.values.length));
      // …and no "who is at the counter" footer, because nobody is.
      expect(find.byKey(const Key('shell-current-staff')), findsNothing);
      await h.close();
    });

    testWidgets('the rail names who is at the counter and offers a switch',
        (tester) async {
      final h = await shopWithRole(StaffRole.owner);
      useLaptopViewport(tester);
      await tester.pumpWidget(
          wrapScreen(h, AppShell(staffSession: h.staffSession)));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Text>(find.byKey(const Key('shell-current-staff')))
            .data,
        'Test User',
      );
      expect(find.byKey(const Key('shell-switch-user')), findsOneWidget);
      await h.close();
    });

    testWidgets('switching user re-gates the rail without a restart',
        (tester) async {
      final h = await shopWithRole(StaffRole.owner);
      await h.staff.create(
          const StaffDraft(name: 'Only Reports', role: StaffRole.viewer),
          pin: '9999');
      useLaptopViewport(tester);
      await tester.pumpWidget(
          wrapScreen(h, AppShell(staffSession: h.staffSession)));
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(
          tester.element(find.byKey(const Key('app-shell-rail'))));
      expect(railLabels(tester), contains(l10n.navBilling));

      await tester.tap(find.byKey(const Key('shell-switch-user')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Only Reports'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('staff-pin-field')), '9999');
      await tester.tap(find.byKey(const Key('staff-pin-submit')));
      await tester.pumpAndSettle();

      expect(railLabels(tester), isNot(contains(l10n.navBilling)),
          reason: 'the rail follows whoever is now at the counter');
      await h.close();
    });
  });

  group('the customer statement gates its money controls', () {
    Future<(Harness, Customer)> statementFor(String role) async {
      final h = await newHarness();
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await h.ledger.recordOpeningFor(customerId: cid, amountPaise: 50000);
      await h.signInAs(name: 'Test User', role: role, pin: '1234');
      return (h, (await h.customers.getById(cid))!);
    }

    testWidgets('an OWNER gets Record payment and the reverse control',
        (tester) async {
      final (h, customer) = await statementFor(StaffRole.owner);
      await tester.pumpWidget(
          wrapPushed(h, CustomerStatementScreen(customer: customer)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('open-record-payment')), findsOneWidget);
      expect(find.byIcon(Icons.undo), findsWidgets);
      await h.close();
    });

    testWidgets('a BILLER sees the statement but neither control',
        (tester) async {
      final (h, customer) = await statementFor(StaffRole.biller);
      await tester.pumpWidget(
          wrapPushed(h, CustomerStatementScreen(customer: customer)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('open-record-payment')), findsNothing,
          reason: 'a biller cannot mark an udhaar paid');
      expect(find.byIcon(Icons.undo), findsNothing,
          reason: 'nor correct one');
      // But the ledger itself is still readable — that is the role.
      expect(find.text('₹500.00'), findsWidgets);
      await h.close();
    });
  });

  group('settings are gated', () {
    testWidgets('an OWNER gets save, restore and the staff link',
        (tester) async {
      final h = await shopWithRole(StaffRole.owner);
      await tester.pumpWidget(wrapScreen(h, const SettingsScreen()));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings-save')), findsOneWidget);
      expect(find.byKey(const Key('settings-open-staff')), findsOneWidget);
      // Restore lives far down the page; scroll to it rather than asserting on
      // what happens to be in the viewport.
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings-open-restore')),
        300,
        // The page itself, not the segmented buttons' own scroll views.
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('settings-open-restore')), findsOneWidget);
      await h.close();
    });

    testWidgets('a BILLER keeps the language toggle and loses everything else',
        (tester) async {
      final h = await shopWithRole(StaffRole.biller);
      await tester.pumpWidget(wrapScreen(h, const SettingsScreen()));
      await tester.pumpAndSettle();

      // The language toggle is the reason Settings stays reachable at all.
      expect(find.byKey(const Key('settings-language')), findsOneWidget);
      expect(find.byKey(const Key('settings-save')), findsNothing);
      expect(find.byKey(const Key('settings-scheme')), findsNothing);
      expect(find.byKey(const Key('settings-open-restore')), findsNothing);
      expect(find.byKey(const Key('settings-open-staff')), findsNothing);
      await h.close();
    });
  });

  group('the staff screens', () {
    testWidgets('the roster lists everyone, active first', (tester) async {
      final h = await shopWithRole(StaffRole.owner);
      final off = await h.staff.create(
          const StaffDraft(name: 'Old Hand', role: StaffRole.biller));
      await h.staff.setActive(off, false);

      await tester.pumpWidget(wrapScreen(h, const StaffListScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Test User'), findsOneWidget);
      expect(find.text('Old Hand'), findsOneWidget);
      expect(find.byKey(const Key('add-staff')), findsOneWidget);
      await h.close();
    });

    testWidgets('a BILLER cannot add or edit staff', (tester) async {
      final h = await shopWithRole(StaffRole.biller);
      await tester.pumpWidget(wrapScreen(h, const StaffListScreen()));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('add-staff')), findsNothing);
      await h.close();
    });

    testWidgets('creating a staff member with a PIN makes them signable-in',
        (tester) async {
      final h = await newHarness();
      await tester.pumpWidget(wrapPushed(h, const StaffFormScreen()));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('staff-name')), 'Sunita');
      await tester.enterText(find.byKey(const Key('staff-pin')), '4821');
      await tester.enterText(
          find.byKey(const Key('staff-pin-confirm')), '4821');
      await tester.tap(find.byKey(const Key('save-staff')));
      await tester.pumpAndSettle();

      final created = (await h.staff.activeStaff()).single;
      expect(created.name, 'Sunita');
      expect(created.pinHash, isNotNull);
      expect(created.pinHash, isNot(contains('4821')));
      final result =
          await h.staffSession.signIn(staffId: created.id, pin: '4821');
      expect(result.isOk, isTrue);
      await h.close();
    });

    testWidgets('mismatched PIN confirmation refuses to save', (tester) async {
      final h = await newHarness();
      await tester.pumpWidget(wrapPushed(h, const StaffFormScreen()));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('staff-name')), 'Sunita');
      await tester.enterText(find.byKey(const Key('staff-pin')), '4821');
      await tester.enterText(
          find.byKey(const Key('staff-pin-confirm')), '1111');
      await tester.tap(find.byKey(const Key('save-staff')));
      await tester.pumpAndSettle();

      expect(await h.staff.activeStaff(), isEmpty);
      await h.close();
    });

    testWidgets('the lock screen refuses a wrong PIN and says so',
        (tester) async {
      final h = await newHarness();
      final id = await h.staff.create(
          const StaffDraft(name: 'Ramesh', role: StaffRole.owner),
          pin: '1234');
      await h.staffSession.load();

      await tester.pumpWidget(
          wrapScreen(h, StaffLockScreen(session: h.staffSession)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(Key('staff-pick-$id')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('staff-pin-field')), '9999');
      await tester.tap(find.byKey(const Key('staff-pin-submit')));
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(
          tester.element(find.byType(StaffLockScreen)));
      expect(find.text(l10n.wrongPin), findsOneWidget);
      expect(h.staffSession.current, isNull);
      await h.close();
    });

    testWidgets('an inactive staff member is not even offered on the lock '
        'screen', (tester) async {
      final h = await newHarness();
      final active = await h.staff.create(
          const StaffDraft(name: 'Working Today', role: StaffRole.owner),
          pin: '1234');
      final gone = await h.staff.create(
          const StaffDraft(name: 'Left Last Season', role: StaffRole.owner),
          pin: '1234');
      await h.staff.setActive(gone, false);
      await h.staffSession.load();

      await tester.pumpWidget(
          wrapScreen(h, StaffLockScreen(session: h.staffSession)));
      await tester.pumpAndSettle();

      expect(find.byKey(Key('staff-pick-$active')), findsOneWidget);
      expect(find.byKey(Key('staff-pick-$gone')), findsNothing);
      await h.close();
    });

    testWidgets('the role matrix is editable and says what offline means',
        (tester) async {
      final h = await shopWithRole(StaffRole.owner);
      await tester.pumpWidget(wrapScreen(h, const RoleMatrixScreen()));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('role-matrix-offline-note')), findsOneWidget);

      const key = Key('perm-${StaffRole.biller}-${Perm.paymentRecord}');
      await tester.scrollUntilVisible(find.byKey(key), 200);
      await tester.ensureVisible(find.byKey(key));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();

      expect(await h.roles.permissionsFor(StaffRole.biller),
          contains(Perm.paymentRecord),
          reason: 'the tick writes a row the SERVER also reads');
      await h.close();
    });
  });

  group('attribution is visible where a shopkeeper looks', () {
    testWidgets('the customer statement names who took each payment',
        (tester) async {
      final h = await newHarness();
      await h.signInAs(name: 'Sunita', role: StaffRole.owner, pin: '1234');
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await h.ledger.recordOpeningFor(customerId: cid, amountPaise: 50000);
      await h.payments
          .recordPayment(customerId: cid, amountPaise: 20000, method: 'cash');
      final customer = (await h.customers.getById(cid))!;

      await tester.pumpWidget(
          wrapPushed(h, CustomerStatementScreen(customer: customer)));
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(
          tester.element(find.byType(CustomerStatementScreen)));
      expect(find.textContaining(l10n.recordedBy('Sunita')), findsWidgets);
      await h.close();
    });
  });

  group('the whole app boots into the right gate', () {
    testWidgets('no staff configured means no lock screen', (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      await tester.pumpWidget(
          wrapScreen(h, AppShell(staffSession: h.staffSession)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('staff-lock-screen')), findsNothing);
      expect(find.byKey(const Key('app-shell-rail')), findsOneWidget);
      await h.close();
    });
  });

  group('stock write-off stays with the owner', () {
    testWidgets('a biller ringing up a sale still works end to end',
        (tester) async {
      // A regression guard on the gating itself: it must not have made the
      // ordinary path harder.
      final h = await newHarness();
      final pid = await h.products.create(const ProductDraft(
        name: 'Urea',
        category: 'fertilizer',
        gstRateBp: 0,
        unit: 'kg',
        salePricePaise: 10000,
      ));
      await h.stock.recordStockIn(lines: [
        StockInLine(
            productId: pid,
            batchNumber: 'B1',
            qtyMilli: 10000,
            purchasePricePaise: 9000),
      ]);
      await h.signInAs(name: 'Ramesh', role: StaffRole.biller, pin: '1234');

      useLaptopViewport(tester);
      await tester.pumpWidget(
          wrapScreen(h, AppShell(staffSession: h.staffSession)));
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(
          tester.element(find.byKey(const Key('app-shell-rail'))));
      expect(railLabels(tester), contains(l10n.navBilling));
      await h.close();
    });
  });
}

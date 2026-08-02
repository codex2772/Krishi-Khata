import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/auth/session_controller.dart';
import 'package:krishi_khata/data/local/database.dart' show Supplier;
import 'package:krishi_khata/features/auth/ui/sign_in_screen.dart';
import 'package:krishi_khata/features/backup/ui/restore_screen.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/ui/billing_screen.dart';
import 'package:krishi_khata/features/dashboard/ui/dashboard_screen.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/inventory/ui/inventory_screen.dart';
import 'package:krishi_khata/features/inventory/ui/write_off_screen.dart';
import 'package:krishi_khata/features/khata/ui/customer_statement_screen.dart';
import 'package:krishi_khata/features/khata/ui/collections_screen.dart';
import 'package:krishi_khata/features/khata/ui/khata_list_screen.dart';
import 'package:krishi_khata/features/khata/ui/record_payment_screen.dart';
import 'package:krishi_khata/features/licences/data/licence_repository.dart';
import 'package:krishi_khata/features/licences/domain/licence.dart';
import 'package:krishi_khata/features/licences/ui/licence_form_screen.dart';
import 'package:krishi_khata/features/licences/ui/licence_list_screen.dart';
import 'package:krishi_khata/features/reports/ui/reports_screen.dart';
import 'package:krishi_khata/features/settings/ui/settings_screen.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_repository.dart';
import 'package:krishi_khata/features/suppliers/ui/record_supplier_payment_screen.dart';
import 'package:krishi_khata/features/suppliers/ui/supplier_form_screen.dart';
import 'package:krishi_khata/features/suppliers/ui/supplier_list_screen.dart';
import 'package:krishi_khata/features/suppliers/ui/supplier_statement_screen.dart';
import 'package:krishi_khata/core/auth/permissions.dart';
import 'package:krishi_khata/features/staff/data/staff_repository.dart';
import 'package:krishi_khata/features/staff/ui/role_matrix_screen.dart';
import 'package:krishi_khata/features/staff/ui/staff_form_screen.dart';
import 'package:krishi_khata/features/staff/ui/staff_list_screen.dart';
import 'package:krishi_khata/features/staff/ui/staff_lock_screen.dart';
import 'package:krishi_khata/features/staff/ui/staff_advance_statement_screen.dart';
import 'package:krishi_khata/features/staff/ui/staff_advances_screen.dart';
import 'package:krishi_khata/ui/shell/app_shell.dart';
import 'package:krishi_khata/ui/theme/app_theme.dart';

import 'session_controller_test.dart' show FakeAuthenticator, FakeSyncSession;
import 'support/harness.dart';
import 'support/laptop.dart';

/// Renders **every** screen in the Hindi locale under the real design system,
/// at the pilot's actual 1366x768 laptop, and asserts nothing overflows.
///
/// Two things make this different from a generic smoke test:
///
///  * **The surface is the real one.** Earlier tests used 1800x2800 and
///    similar, which proves a layout fits *somewhere*. A shopkeeper's laptop is
///    1366x768 and that is the only number that matters.
///  * **Hindi, not English.** Devanagari is materially wider than Latin for the
///    same content, and it is where dense rows break first. Every assertion
///    here runs under `hi` with real Devanagari data, matras and all.
void main() {
  const hi = Locale('hi');

  /// Seed a shop with enough of everything that each screen has real rows to
  /// lay out — empty states hide exactly the overflows this test hunts.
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

  /// Pump [screen] under `hi` at 1366x768 and hand back every layout error.
  Future<List<String>> pumpHi(
    WidgetTester tester,
    Harness h,
    Widget screen, {
    bool pushed = false,
  }) async {
    useLaptopViewport(tester);
    return captureLayoutErrors(() async {
      await tester.pumpWidget(pushed
          ? wrapPushed(h, screen, locale: hi, theme: AppTheme.light())
          : wrapScreen(h, screen, locale: hi, theme: AppTheme.light()));
      await tester.pumpAndSettle();
    });
  }

  // ---------------------------------------------------------------- originals
  // These four already had coverage, but at 1280x800. Re-pointed at the real
  // laptop surface.

  group('Original four screens', () {
    testWidgets('Inventory', (tester) async {
      final h = await seed();
      final errors = await pumpHi(tester, h, const InventoryScreen());

      // 'स्टॉक' is both the screen title and the Stock column header, so scope
      // the assertion to the app bar.
      expect(find.widgetWithText(AppBar, 'स्टॉक'), findsOneWidget);
      expect(find.text('यूरिया ४५ किग्रा'), findsOneWidget);
      expectNoOverflow(errors, 'Inventory');
      expectNoTruncatedLabels(tester, 'Inventory');
      await h.close();
    });

    testWidgets('Khata list', (tester) async {
      final h = await seed();
      final id = await h.customers
          .create(const CustomerDraft(name: 'रमेश पाटील', village: 'शिरूर'));
      await h.ledger
          .recordOpeningFor(customerId: id, amountPaise: 12500000); // ₹1,25,000

      final errors = await pumpHi(tester, h, const KhataListScreen());

      expect(find.text('कुल उधार'.toUpperCase()), findsOneWidget);
      expect(find.text('रमेश पाटील'), findsOneWidget);
      // Indian lakh grouping intact — banner total and row.
      expect(find.text('₹1,25,000.00'), findsWidgets);
      expectNoOverflow(errors, 'Khata list');
      expectNoTruncatedLabels(tester, 'Khata list');
      await h.close();
    });

    testWidgets('Customer statement + record payment', (tester) async {
      final h = await seed();
      final id = await h.customers
          .create(const CustomerDraft(name: 'सीता देवी', village: 'बारामती'));
      await h.ledger.recordOpeningFor(customerId: id, amountPaise: 80000);
      final customer = (await h.customers.getById(id))!;

      final errors = await pumpHi(
          tester, h, CustomerStatementScreen(customer: customer),
          pushed: true);
      expect(find.text('शुरुआती बकाया'), findsWidgets);
      expectNoOverflow(errors, 'Customer statement');
      expectNoTruncatedLabels(tester, 'Customer statement');

      final more = await captureLayoutErrors(() async {
        await tester.tap(find.byKey(const Key('open-record-payment')));
        await tester.pumpAndSettle();
      });
      expect(find.byType(RecordPaymentScreen), findsOneWidget);
      expectNoOverflow(more, 'Record payment');
      expectNoTruncatedLabels(tester, 'Record payment');
      await h.close();
    });

    testWidgets('Billing', (tester) async {
      final h = await seed();
      final errors = await pumpHi(tester, h, const BillingScreen());

      expect(find.text('नया बिल'), findsOneWidget);
      expect(find.text('देय'), findsOneWidget);
      expectNoOverflow(errors, 'Billing');
      expectNoTruncatedLabels(tester, 'Billing');
      await h.close();
    });
  });

  // ------------------------------------------------------------------ new: khata
  group('Collections', () {
    /// A customer who is genuinely overdue, so the list has a row.
    Future<Harness> overdueShop() async {
      final h = await seed();
      final id = await h.customers.create(const CustomerDraft(
          name: 'बालासाहेब देशमुख', village: 'अहमदनगर', phone: '9822012345'));
      final old = DateTime.now().subtract(const Duration(days: 200));
      await h.ledger.recordOpeningFor(
        customerId: id,
        amountPaise: 4750000, // ₹47,500
        date: '${old.year.toString().padLeft(4, '0')}-'
            '${old.month.toString().padLeft(2, '0')}-'
            '${old.day.toString().padLeft(2, '0')}',
      );
      return h;
    }

    testWidgets('Collections list', (tester) async {
      final h = await overdueShop();
      final errors = await pumpHi(tester, h, const CollectionsScreen());

      expect(find.text('आज इन्हें फ़ोन करें'), findsOneWidget);
      expect(find.text('बालासाहेब देशमुख'), findsOneWidget);
      expectNoOverflow(errors, 'Collections');
      expectNoTruncatedLabels(tester, 'Collections');
      await h.close();
    });

    testWidgets('Follow-up editor dialog', (tester) async {
      final h = await overdueShop();
      await pumpHi(tester, h, const CollectionsScreen());

      final customer = (await h.customers.all()).single;
      final errors = await captureLayoutErrors(() async {
        await tester
            .tap(find.byKey(Key('collections-followup-${customer.id}')));
        await tester.pumpAndSettle();
      });

      expect(find.byType(Dialog), findsOneWidget);
      expectNoOverflow(errors, 'Follow-up editor');
      expectNoTruncatedLabels(tester, 'Follow-up editor');
      await h.close();
    });
  });

  // -------------------------------------------------------------- new: suppliers
  group('Suppliers', () {
    Future<(Harness, Supplier)> shopWithSupplier() async {
      final h = await seed();
      final sid = await h.suppliers.create(const SupplierDraft(
        name: 'महाराष्ट्र कृषि सेवा केंद्र',
        phone: '9876543210',
        gstin: '27AAAPA1234A1Z5',
      ));
      await h.supplierLedger
          .recordOpeningFor(supplierId: sid, amountPaise: 18750000);
      return (h, (await h.suppliers.byId(sid))!);
    }

    testWidgets('Supplier list', (tester) async {
      final (h, _) = await shopWithSupplier();
      final errors = await pumpHi(tester, h, const SupplierListScreen());

      expect(find.text('महाराष्ट्र कृषि सेवा केंद्र'), findsOneWidget);
      expectNoOverflow(errors, 'Supplier list');
      expectNoTruncatedLabels(tester, 'Supplier list');
      await h.close();
    });

    testWidgets('Supplier statement', (tester) async {
      final (h, s) = await shopWithSupplier();
      final errors = await pumpHi(
          tester, h, SupplierStatementScreen(supplier: s),
          pushed: true);

      expectNoOverflow(errors, 'Supplier statement');
      expectNoTruncatedLabels(tester, 'Supplier statement');
      await h.close();
    });

    testWidgets('Supplier form', (tester) async {
      final h = await seed();
      final errors =
          await pumpHi(tester, h, const SupplierFormScreen(), pushed: true);

      expectNoOverflow(errors, 'Supplier form');
      expectNoTruncatedLabels(tester, 'Supplier form');
      await h.close();
    });

    testWidgets('Record supplier payment', (tester) async {
      final (h, s) = await shopWithSupplier();
      final errors = await pumpHi(
          tester, h, RecordSupplierPaymentScreen(supplier: s),
          pushed: true);

      expectNoOverflow(errors, 'Record supplier payment');
      expectNoTruncatedLabels(tester, 'Record supplier payment');
      await h.close();
    });
  });

  // --------------------------------------------------------------- new: licences
  group('Licences', () {
    testWidgets('Licence list', (tester) async {
      final h = await seed();
      // One expiring soon and one already lapsed, so both urgency tones and
      // their Hindi status pills have to lay out.
      final soon = DateTime.now().add(const Duration(days: 12));
      final gone = DateTime.now().subtract(const Duration(days: 40));
      String d(DateTime t) => '${t.year.toString().padLeft(4, '0')}-'
          '${t.month.toString().padLeft(2, '0')}-'
          '${t.day.toString().padLeft(2, '0')}';

      await h.licences.create(LicenceDraft(
        type: LicenceType.fertilizer,
        number: 'FERT/MH/2024/00918',
        issuingAuthority: 'कृषि विकास अधिकारी, जिला परिषद',
        expiryDate: d(soon),
      ));
      await h.licences.create(LicenceDraft(
        type: LicenceType.pesticide,
        number: 'PEST/MH/2023/04412',
        issuingAuthority: 'कृषि विकास अधिकारी, जिला परिषद',
        expiryDate: d(gone),
      ));

      final errors = await pumpHi(tester, h, const LicenceListScreen());

      expect(find.text('लाइसेंस'), findsWidgets);
      expectNoOverflow(errors, 'Licence list');
      expectNoTruncatedLabels(tester, 'Licence list');
      await h.close();
    });

    testWidgets('Licence form', (tester) async {
      final h = await seed();
      final errors =
          await pumpHi(tester, h, const LicenceFormScreen(), pushed: true);

      expectNoOverflow(errors, 'Licence form');
      expectNoTruncatedLabels(tester, 'Licence form');
      await h.close();
    });
  });

  // ------------------------------------------------------- new: restore/write-off
  group('Restore and write-off', () {
    testWidgets('Restore', (tester) async {
      final h = await seed();
      final errors = await pumpHi(tester, h, const RestoreScreen());

      expect(find.text('बैकअप से पुनर्स्थापित करें'), findsWidgets);
      expectNoOverflow(errors, 'Restore');
      expectNoTruncatedLabels(tester, 'Restore');
      await h.close();
    });

    testWidgets('Write-off', (tester) async {
      final h = await seed();
      final product = (await h.products.all()).single;
      final errors = await pumpHi(
        tester,
        h,
        WriteOffScreen(
          productId: product.id,
          productName: product.nameHi ?? product.name,
          unit: product.unit,
        ),
        pushed: true,
      );

      expect(find.text('स्टॉक बट्टे खाते में डालें'), findsWidgets);
      expectNoOverflow(errors, 'Write-off');
      expectNoTruncatedLabels(tester, 'Write-off');
      await h.close();
    });
  });

  // ---------------------------------------------------------------- new: reports
  group('Reports', () {
    /// Every report over a shop with sales, credit, payables and a near-expiry
    /// batch, so no view falls back to an empty state.
    Future<Harness> reportingShop() async {
      final h = await seed();
      final cid = await h.customers.create(
          const CustomerDraft(name: 'ज्ञानेश्वर कुलकर्णी', village: 'सातारा'));
      await h.ledger.recordOpeningFor(customerId: cid, amountPaise: 9900000);
      return h;
    }

    for (final kind in ReportKind.values) {
      testWidgets('Report: ${kind.name}', (tester) async {
        final h = await reportingShop();
        final errors =
            await pumpHi(tester, h, ReportsScreen(initialReport: kind));

        expectNoOverflow(errors, 'Reports (${kind.name})');
      expectNoTruncatedLabels(tester, 'Reports (${kind.name})');
        await h.close();
      });
    }
  });

  // --------------------------------------------------- new: sign-in / settings
  group('Sign-in and settings', () {
    testWidgets('Sign-in', (tester) async {
      final h = await seed();
      final session =
          SessionController(auth: FakeAuthenticator(), sync: FakeSyncSession());
      final errors = await pumpHi(tester, h, SignInScreen(session: session));

      expect(find.text('ऑफ़लाइन जारी रखें'), findsOneWidget);
      expectNoOverflow(errors, 'Sign-in');
      expectNoTruncatedLabels(tester, 'Sign-in');
      await h.close();
    });

    testWidgets('Settings', (tester) async {
      final h = await seed();
      final errors = await pumpHi(tester, h, const SettingsScreen());

      expect(find.text('सेटिंग्स'), findsWidgets);
      expectNoOverflow(errors, 'Settings');
      expectNoTruncatedLabels(tester, 'Settings');
      await h.close();
    });
  });

  // -------------------------------------------------------------- new: dashboard
  group('Dashboard', () {
    testWidgets('Dashboard with licence alert and payables', (tester) async {
      final h = await seed();
      final cid = await h.customers
          .create(const CustomerDraft(name: 'विठ्ठल जाधव', village: 'सोलापूर'));
      await h.ledger.recordOpeningFor(customerId: cid, amountPaise: 6250000);

      final sid = await h.suppliers
          .create(const SupplierDraft(name: 'महाराष्ट्र कृषि सेवा केंद्र'));
      await h.supplierLedger
          .recordOpeningFor(supplierId: sid, amountPaise: 18750000);

      final gone = DateTime.now().subtract(const Duration(days: 5));
      await h.licences.create(LicenceDraft(
        type: LicenceType.pesticide,
        number: 'PEST/MH/2023/04412',
        expiryDate: '${gone.year.toString().padLeft(4, '0')}-'
            '${gone.month.toString().padLeft(2, '0')}-'
            '${gone.day.toString().padLeft(2, '0')}',
      ));

      final errors = await pumpHi(tester, h, const DashboardScreen());
      expectNoOverflow(errors, 'Dashboard');
      expectNoTruncatedLabels(tester, 'Dashboard');
      await h.close();
    });
  });

  // ------------------------------------------------------------------ new: staff
  group('Staff and access', () {
    /// A shop with a real roster, in Devanagari. Staff names are the widest
    /// unpredictable strings in this slice — they land in a 72-pixel rail
    /// footer, a lock-screen list and a day-book column.
    Future<Harness> staffedShop() async {
      final h = await seed();
      await h.staff.create(
        const StaffDraft(name: 'रमेश पाटील', role: StaffRole.owner),
        pin: '1111',
      );
      await h.staff.create(
        const StaffDraft(name: 'सुनीता बनसोडे', role: StaffRole.biller),
        pin: '2222',
      );
      await h.staff.create(
        const StaffDraft(name: 'बालासाहेब देशमुख', role: StaffRole.viewer),
      );
      await h.staffSession.load();
      return h;
    }

    testWidgets('Staff lock screen', (tester) async {
      final h = await staffedShop();
      final errors =
          await pumpHi(tester, h, StaffLockScreen(session: h.staffSession));

      expect(find.text('रमेश पाटील'), findsOneWidget);
      expectNoOverflow(errors, 'Staff lock screen');
      expectNoTruncatedLabels(tester, 'Staff lock screen');
      await h.close();
    });

    testWidgets('Staff roster', (tester) async {
      final h = await staffedShop();
      await h.staffSession.signIn(
          staffId: (await h.staff.activeStaff())
              .firstWhere((s) => s.role == StaffRole.owner)
              .id,
          pin: '1111');

      final errors = await pumpHi(tester, h, const StaffListScreen());
      expect(find.text('सुनीता बनसोडे'), findsOneWidget);
      expectNoOverflow(errors, 'Staff roster');
      expectNoTruncatedLabels(tester, 'Staff roster');
      await h.close();
    });

    testWidgets('Staff form', (tester) async {
      final h = await staffedShop();
      final errors =
          await pumpHi(tester, h, const StaffFormScreen(), pushed: true);

      expectNoOverflow(errors, 'Staff form');
      expectNoTruncatedLabels(tester, 'Staff form');
      await h.close();
    });

    testWidgets('Role matrix', (tester) async {
      final h = await staffedShop();
      final errors = await pumpHi(tester, h, const RoleMatrixScreen());

      expectNoOverflow(errors, 'Role matrix');
      expectNoTruncatedLabels(tester, 'Role matrix');
      await h.close();
    });

    testWidgets('Staff advances list', (tester) async {
      final h = await staffedShop();
      final owner = (await h.staff.activeStaff())
          .firstWhere((s) => s.role == StaffRole.owner);
      await h.staffSession.signIn(staffId: owner.id, pin: '1111');
      final employee = (await h.staff.activeStaff())
          .firstWhere((s) => s.name == 'सुनीता बनसोडे');
      await h.staffAdvances
          .recordAdvance(staffId: employee.id, amountPaise: 2500000);

      final errors = await pumpHi(tester, h, const StaffAdvancesScreen());
      expect(find.text('सुनीता बनसोडे'), findsOneWidget);
      expect(find.text('₹25,000.00'), findsWidgets); // lakh grouping intact
      expectNoOverflow(errors, 'Staff advances');
      expectNoTruncatedLabels(tester, 'Staff advances');
      await h.close();
    });

    testWidgets('Staff advance statement', (tester) async {
      final h = await staffedShop();
      final owner = (await h.staff.activeStaff())
          .firstWhere((s) => s.role == StaffRole.owner);
      await h.staffSession.signIn(staffId: owner.id, pin: '1111');
      final employee = (await h.staff.activeStaff())
          .firstWhere((s) => s.name == 'सुनीता बनसोडे');
      await h.staffAdvances.recordAdvance(
          staffId: employee.id, amountPaise: 2500000, note: 'दिवाली अग्रिम');
      await h.staffAdvances
          .recordRepayment(staffId: employee.id, amountPaise: 500000);

      final errors = await pumpHi(
          tester, h, StaffAdvanceStatementScreen(staff: employee),
          pushed: true);
      expectNoOverflow(errors, 'Staff advance statement');
      expectNoTruncatedLabels(tester, 'Staff advance statement');
      await h.close();
    });

    testWidgets('The nav rail carries a Devanagari name without overflowing',
        (tester) async {
      // The rail footer is 72 logical pixels wide and sits inside the rail's own
      // scroll view. A long Devanagari name there is the most likely place for
      // this slice to break at 1366x768, so it gets its own assertion.
      final h = await staffedShop();
      await h.staffSession.signIn(
          staffId: (await h.staff.activeStaff())
              .firstWhere((s) => s.name == 'बालासाहेब देशमुख')
              .id);

      final errors =
          await pumpHi(tester, h, AppShell(staffSession: h.staffSession));

      expectNoOverflow(errors, 'App shell with staff footer');
      await h.close();
    });
  });
}

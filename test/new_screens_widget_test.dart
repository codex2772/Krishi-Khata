import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/config/config_keys.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/ui/billing_screen.dart';
import 'package:krishi_khata/features/dashboard/ui/dashboard_screen.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/khata/ui/collections_screen.dart';
import 'package:krishi_khata/features/licences/data/licence_repository.dart';
import 'package:krishi_khata/features/licences/domain/licence.dart';
import 'package:krishi_khata/features/licences/ui/licence_list_screen.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_repository.dart';

import 'support/harness.dart';
import 'support/laptop.dart';

/// Widget tests for the UI paths `docs/STATUS.md` named as untested: the
/// collections list, the dashboard's licence-alert card and its "I owe" /
/// overdue tiles, and the billing pesticide-licence warning dialog.
///
/// Each of these had repository-level coverage only — the predicate was tested,
/// the screen that acts on it was not. These drive the widgets.
String _iso(DateTime t) => '${t.year.toString().padLeft(4, '0')}-'
    '${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')}';

void main() {
  // =========================================================== collections
  group('Collections list', () {
    /// [ageDays] old opening balance for one customer.
    Future<String> owe(Harness h, String name, int paise, int ageDays,
        {String? village, String? phone}) async {
      final id = await h.customers
          .create(CustomerDraft(name: name, village: village, phone: phone));
      await h.ledger.recordOpeningFor(
        customerId: id,
        amountPaise: paise,
        date: _iso(DateTime.now().subtract(Duration(days: ageDays))),
      );
      return id;
    }

    testWidgets('lists only overdue customers, worst first', (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      await owe(h, 'Small Debt', 100000, 200, village: 'Shirur');
      await owe(h, 'Big Debt', 5000000, 200, village: 'Baramati');
      await owe(h, 'Recent Buyer', 900000, 2, village: 'Pune'); // not overdue

      await tester.pumpWidget(wrapScreen(h, const CollectionsScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Big Debt'), findsOneWidget);
      expect(find.text('Small Debt'), findsOneWidget);
      expect(find.text('Recent Buyer'), findsNothing,
          reason: 'a customer inside the overdue window is not to be chased');

      // Worst first: Big Debt must render above Small Debt.
      final big = tester.getTopLeft(find.text('Big Debt')).dy;
      final small = tester.getTopLeft(find.text('Small Debt')).dy;
      expect(big, lessThan(small));
      await h.close();
    });

    testWidgets('a customer with nothing overdue gets an empty state',
        (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      await owe(h, 'Recent Buyer', 900000, 2);

      await tester.pumpWidget(wrapScreen(h, const CollectionsScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Recent Buyer'), findsNothing);
      expect(find.textContaining('Nobody is overdue'), findsOneWidget);
      await h.close();
    });

    testWidgets('call and WhatsApp actions exist per row', (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      final id = await owe(h, 'Balasaheb', 4750000, 200, phone: '9822012345');

      await tester.pumpWidget(wrapScreen(h, const CollectionsScreen()));
      await tester.pumpAndSettle();

      expect(find.byKey(Key('collections-call-$id')), findsOneWidget);
      expect(find.byKey(Key('collections-whatsapp-$id')), findsOneWidget);
      expect(find.byKey(Key('collections-followup-$id')), findsOneWidget);
      await h.close();
    });

    testWidgets('the follow-up editor opens and writes NOTHING to the ledger',
        (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      final id = await owe(h, 'Balasaheb', 4750000, 200);

      final before = await h.db
          .customSelect('SELECT COUNT(*) AS n FROM ledger_entries')
          .getSingle()
          .then((r) => r.read<int>('n'));

      await tester.pumpWidget(wrapScreen(h, const CollectionsScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('collections-followup-$id')));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);

      final after = await h.db
          .customSelect('SELECT COUNT(*) AS n FROM ledger_entries')
          .getSingle()
          .then((r) => r.read<int>('n'));
      expect(after, before,
          reason: 'follow-up state is mutable and deliberately NOT a ledger '
              'entry (DECISIONS §19)');
      await h.close();
    });
  });

  // ====================================================== dashboard tiles
  group('Dashboard licence alert card', () {
    testWidgets('an expired licence raises the card and says stop trading',
        (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      await h.licences.create(LicenceDraft(
        type: LicenceType.pesticide,
        number: 'PEST/MH/2023/04412',
        expiryDate: _iso(DateTime.now().subtract(const Duration(days: 5))),
      ));

      await tester.pumpWidget(wrapScreen(h, const DashboardScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Licences needing attention'), findsOneWidget);
      expect(find.textContaining('PEST/MH/2023/04412'), findsOneWidget);
      expect(find.textContaining('Trading on a lapsed licence'), findsOneWidget,
          reason: 'an expired licence must say so in words, not just a colour');
      await h.close();
    });

    testWidgets('a licence expiring soon alerts WITHOUT the offence warning',
        (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      await h.licences.create(LicenceDraft(
        type: LicenceType.fertilizer,
        number: 'FERT/MH/2024/00918',
        expiryDate: _iso(DateTime.now().add(const Duration(days: 12))),
      ));

      await tester.pumpWidget(wrapScreen(h, const DashboardScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Licences needing attention'), findsOneWidget);
      expect(find.textContaining('Trading on a lapsed licence'), findsNothing,
          reason: 'a valid-but-expiring licence is not an offence');
      await h.close();
    });

    testWidgets('a healthy licence raises no card at all', (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      await h.licences.create(LicenceDraft(
        type: LicenceType.fertilizer,
        number: 'FERT/MH/2024/00918',
        expiryDate: _iso(DateTime.now().add(const Duration(days: 400))),
      ));

      await tester.pumpWidget(wrapScreen(h, const DashboardScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Licences needing attention'), findsNothing);
      await h.close();
    });

    testWidgets('the card opens the licence screen', (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      await h.licences.create(LicenceDraft(
        type: LicenceType.pesticide,
        number: 'PEST/MH/2023/04412',
        expiryDate: _iso(DateTime.now().subtract(const Duration(days: 5))),
      ));

      await tester.pumpWidget(wrapScreen(h, const DashboardScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dashboard-open-licences')));
      await tester.pumpAndSettle();

      expect(find.byType(LicenceListScreen), findsOneWidget);
      await h.close();
    });
  });

  group('Dashboard "I owe" and overdue tiles', () {
    testWidgets('"I owe" shows the derived payable, not a stored total',
        (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      final sid =
          await h.suppliers.create(const SupplierDraft(name: 'Agri Supplies'));
      await h.supplierLedger
          .recordOpeningFor(supplierId: sid, amountPaise: 18750000);

      await tester.pumpWidget(wrapScreen(h, const DashboardScreen()));
      await tester.pumpAndSettle();

      expect(find.text('I owe'), findsOneWidget);
      expect(find.text('₹1,87,500.00'), findsWidgets);
      await h.close();
    });

    testWidgets('a supplier payment moves "I owe" down by exactly that amount',
        (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      final sid =
          await h.suppliers.create(const SupplierDraft(name: 'Agri Supplies'));
      await h.supplierLedger
          .recordOpeningFor(supplierId: sid, amountPaise: 18750000);
      await h.supplierPayments.recordPayment(
          supplierId: sid, amountPaise: 5000000, method: 'cash');

      await tester.pumpWidget(wrapScreen(h, const DashboardScreen()));
      await tester.pumpAndSettle();

      expect(find.text('₹1,37,500.00'), findsWidgets); // 1,87,500 − 50,000
      await h.close();
    });

    testWidgets('overdue counts only debt past the configured threshold',
        (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      await h.config.setString(ConfigKeys.overdueAfterDays, '30');

      final oldId =
          await h.customers.create(const CustomerDraft(name: 'Old Debt'));
      await h.ledger.recordOpeningFor(
        customerId: oldId,
        amountPaise: 4000000, // ₹40,000, 200 days old → overdue
        date: _iso(DateTime.now().subtract(const Duration(days: 200))),
      );
      final freshId =
          await h.customers.create(const CustomerDraft(name: 'Fresh Debt'));
      await h.ledger.recordOpeningFor(
        customerId: freshId,
        amountPaise: 900000, // ₹9,000, 2 days old → NOT overdue
        date: _iso(DateTime.now().subtract(const Duration(days: 2))),
      );

      await tester.pumpWidget(wrapScreen(h, const DashboardScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Overdue'), findsOneWidget);
      // Only the 200-day-old balance is overdue; the 2-day-old one is not.
      expect(find.text('₹40,000.00'), findsWidgets);
      await h.close();
    });

    testWidgets('the 90-day footnote renders in full, not truncated',
        (tester) async {
      final h = await newHarness();
      useLaptopViewport(tester);
      final id =
          await h.customers.create(const CustomerDraft(name: 'Very Old Debt'));
      await h.ledger.recordOpeningFor(
        customerId: id,
        amountPaise: 4000000,
        date: _iso(DateTime.now().subtract(const Duration(days: 200))),
      );

      await tester.pumpWidget(wrapScreen(h, const DashboardScreen()));
      await tester.pumpAndSettle();

      expect(find.textContaining('past 90 days'), findsOneWidget);
      // The regression this guards: the footnote used to ellipsize inside the
      // 210px tile, hiding the count that is the whole point of the line.
      expectNoTruncatedLabels(tester, 'Dashboard tiles');
      await h.close();
    });
  });

  // ============================================ billing pesticide warning
  group('Billing pesticide-licence warning', () {
    /// A shop selling a pesticide, with its pesticide licence in [expiry].
    Future<(Harness, String)> pesticideShop({String? expiry}) async {
      final h = await newHarness();
      final pid = await h.products.create(const ProductDraft(
        name: 'Sulphur Dust',
        category: 'pesticide',
        gstRateBp: 500,
        unit: 'kg',
        barcode: '8901',
        salePricePaise: 60000,
        requiresPesticideLicense: true,
      ));
      await h.stock.recordStockIn(lines: [
        StockInLine(
          productId: pid,
          batchNumber: 'B-1',
          qtyMilli: 100000,
          purchasePricePaise: 50000,
        ),
      ]);
      if (expiry != null) {
        await h.licences.create(LicenceDraft(
          type: LicenceType.pesticide,
          number: 'PEST/MH/2023/04412',
          expiryDate: expiry,
        ));
      }
      return (h, pid);
    }

    Future<void> scanAndSave(WidgetTester tester) async {
      await tester.enterText(find.byKey(const Key('bill-scan')), '8901');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save-bill')));
      await tester.pumpAndSettle();
    }

    testWidgets('an EXPIRED pesticide licence warns before the sale saves',
        (tester) async {
      final (h, pid) = await pesticideShop(
          expiry: _iso(DateTime.now().subtract(const Duration(days: 5))));
      useLaptopViewport(tester);
      await tester.pumpWidget(wrapPushed(h, const BillingScreen()));
      await tester.pumpAndSettle();
      await scanAndSave(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('pesticide licence has expired'),
          findsOneWidget);
      expect(find.byKey(const Key('billing-sell-anyway')), findsOneWidget);

      // Nothing is committed while the question is on screen.
      expect(await h.db.productStockMilli(pid), 100000);
      await h.close();
    });

    testWidgets('cancelling the warning does NOT record the sale',
        (tester) async {
      final (h, pid) = await pesticideShop(
          expiry: _iso(DateTime.now().subtract(const Duration(days: 5))));
      useLaptopViewport(tester);
      await tester.pumpWidget(wrapPushed(h, const BillingScreen()));
      await tester.pumpAndSettle();
      await scanAndSave(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(await h.db.productStockMilli(pid), 100000,
          reason: 'stock must not move when the shopkeeper backs out');
      final sales = await h.db
          .customSelect('SELECT COUNT(*) AS n FROM sales')
          .getSingle();
      expect(sales.read<int>('n'), 0);
      await h.close();
    });

    testWidgets('"Record anyway" warns but still lets the sale through',
        (tester) async {
      final (h, pid) = await pesticideShop(
          expiry: _iso(DateTime.now().subtract(const Duration(days: 5))));
      useLaptopViewport(tester);
      await tester.pumpWidget(wrapPushed(h, const BillingScreen()));
      await tester.pumpAndSettle();
      await scanAndSave(tester);

      await tester.tap(find.byKey(const Key('billing-sell-anyway')));
      await tester.pumpAndSettle();

      // The warning informs; it does not block. A shop mid-transaction with a
      // farmer at the counter still gets to finish (DECISIONS §21).
      expect(await h.db.productStockMilli(pid), 99000);
      await h.close();
    });

    testWidgets('a VALID pesticide licence raises no dialog', (tester) async {
      final (h, pid) = await pesticideShop(
          expiry: _iso(DateTime.now().add(const Duration(days: 300))));
      useLaptopViewport(tester);
      await tester.pumpWidget(wrapPushed(h, const BillingScreen()));
      await tester.pumpAndSettle();
      await scanAndSave(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(await h.db.productStockMilli(pid), 99000);
      await h.close();
    });

    testWidgets('NO licence on file is a data gap, not an offence — no dialog',
        (tester) async {
      final (h, pid) = await pesticideShop(); // nothing on file
      useLaptopViewport(tester);
      await tester.pumpWidget(wrapPushed(h, const BillingScreen()));
      await tester.pumpAndSettle();
      await scanAndSave(tester);

      expect(find.byType(AlertDialog), findsNothing,
          reason: 'billing must not cry wolf on every sale in a shop that '
              'simply has not entered its licences yet');
      expect(await h.db.productStockMilli(pid), 99000);
      await h.close();
    });

    testWidgets('a non-pesticide sale never asks, even with a lapsed licence',
        (tester) async {
      final h = await newHarness();
      final pid = await h.products.create(const ProductDraft(
        name: 'Urea 45kg',
        category: 'fertilizer',
        gstRateBp: 500,
        unit: 'kg',
        barcode: '8901',
        salePricePaise: 26600,
      ));
      await h.stock.recordStockIn(lines: [
        StockInLine(
          productId: pid,
          batchNumber: 'B-1',
          qtyMilli: 100000,
          purchasePricePaise: 26000,
        ),
      ]);
      await h.licences.create(LicenceDraft(
        type: LicenceType.pesticide,
        number: 'PEST/MH/2023/04412',
        expiryDate: _iso(DateTime.now().subtract(const Duration(days: 5))),
      ));

      useLaptopViewport(tester);
      await tester.pumpWidget(wrapPushed(h, const BillingScreen()));
      await tester.pumpAndSettle();
      await scanAndSave(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(await h.db.productStockMilli(pid), 99000);
      await h.close();
    });
  });
}

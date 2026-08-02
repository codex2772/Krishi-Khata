import 'package:drift/drift.dart' show OrderingTerm, Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/auth/permissions.dart';
import 'package:krishi_khata/core/auth/pin_hasher.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/reports/domain/reports.dart';
import 'package:krishi_khata/features/staff/data/staff_repository.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_repository.dart';

import 'support/harness.dart';

/// Staff, roles and enforcement — the LOCAL half.
///
/// The server half cannot be proved from here at all, and this file deliberately
/// does not pretend otherwise: RLS and the sync-rule bucket are exercised
/// against a live Postgres in `test_native/sync_round_trip_test.dart`. What is
/// provable here is that the device refuses the same things the server does, and
/// that attribution is written and cannot be rewritten.
void main() {
  // A product with stock, so a sale has something to sell.
  Future<String> stockedProduct(Harness h) async {
    final pid = await h.products.create(const ProductDraft(
      name: 'Urea 45kg',
      category: 'fertilizer',
      gstRateBp: 0,
      unit: 'kg',
      salePricePaise: 100000,
    ));
    await h.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B1',
        qtyMilli: 100000,
        purchasePricePaise: 90000,
      ),
    ]);
    return pid;
  }

  Future<SaleResult> sellOnCredit(Harness h, String pid, String customerId,
      {int paise = 100000}) {
    return h.billing.recordSale(SaleRequest(
      customerId: customerId,
      paymentType: 'credit',
      amountPaidPaise: 0,
      lines: [
        SaleLineInput(
          productId: pid,
          qtyMilli: 1000,
          unitPricePaise: paise,
          gstRateBp: 0,
        ),
      ],
    ));
  }

  group('the role matrix is data, not code', () {
    test('a new store is seeded with the three placeholder roles', () async {
      final h = await newHarness();
      final matrix = await h.roles.matrix();

      expect(matrix.keys, containsAll(StaffRole.all));
      expect(matrix[StaffRole.owner], containsAll(Perm.all),
          reason: 'the owner holds everything');
      expect(matrix[StaffRole.biller], contains(Perm.saleRecord));
      expect(matrix[StaffRole.biller], contains(Perm.khataView));
      expect(matrix[StaffRole.biller], isNot(contains(Perm.paymentRecord)),
          reason: 'the whole point of the biller role');
      expect(matrix[StaffRole.biller], isNot(contains(Perm.ledgerReverse)));
      expect(matrix[StaffRole.viewer], contains(Perm.reportsView));
      expect(matrix[StaffRole.viewer], isNot(contains(Perm.saleRecord)));
      expect(matrix[StaffRole.viewer], isNot(contains(Perm.khataView)),
          reason: 'reports only — the Khata section is not in their rail. The '
              'server is deliberately more permissive here; see '
              'docs/DECISIONS.md §24.');
      await h.close();
    });

    test('re-seeding never overwrites a shop that has edited the matrix',
        () async {
      final h = await newHarness();
      // The shop decides its billers may take payments after all.
      await h.roles.grant(StaffRole.biller, Perm.paymentRecord);
      // …and that they may no longer receive stock.
      await h.roles.revoke(StaffRole.biller, Perm.stockIn);

      await h.roles.seedMissing();

      final biller = await h.roles.permissionsFor(StaffRole.biller);
      expect(biller, contains(Perm.paymentRecord));
      expect(biller, isNot(contains(Perm.stockIn)),
          reason: 'a deliberate revoke must survive a re-seed');
      await h.close();
    });

    test('a permission granted at runtime changes what a session may do',
        () async {
      final h = await newHarness();
      await h.signInAs(name: 'Sunita', role: StaffRole.biller, pin: '1234');
      expect(h.staffSession.can(Perm.paymentRecord), isFalse);

      await h.roles.grant(StaffRole.biller, Perm.paymentRecord);
      await h.staffSession.refreshPermissions();

      expect(h.staffSession.can(Perm.paymentRecord), isTrue,
          reason: 'the matrix is read at runtime (CLAUDE.md §8)');
      await h.close();
    });
  });

  group('PIN storage', () {
    test('a PIN is stretched, salted, and verifiable', () {
      // A low cost factor keeps the test fast; the property under test is the
      // encoding and the round-trip, not the wall-clock cost.
      const hasher = PinHasher(iterations: 1000);
      final salt = hasher.newSalt();
      final hash = hasher.hash('4821', salt);

      expect(hash, startsWith(r'pbkdf2$sha256$1000$'));
      expect(hash, isNot(contains('4821')));
      expect(hasher.verify(pin: '4821', salt: salt, encodedHash: hash), isTrue);
      expect(hasher.verify(pin: '4822', salt: salt, encodedHash: hash), isFalse);
    });

    test('the same PIN twice produces different stored hashes', () {
      const hasher = PinHasher(iterations: 1000);
      final a = hasher.hash('1234', hasher.newSalt());
      final b = hasher.hash('1234', hasher.newSalt());
      expect(a, isNot(equals(b)), reason: 'per-staff salt');
    });

    test('a hash written at one cost still verifies after the cost is raised',
        () {
      const old = PinHasher(iterations: 1000);
      final salt = old.newSalt();
      final hash = old.hash('1234', salt);

      const upgraded = PinHasher(iterations: 5000);
      expect(upgraded.verify(pin: '1234', salt: salt, encodedHash: hash), isTrue,
          reason: 'the iteration count travels with the hash');
    });

    test('a PIN shorter than four characters is refused', () async {
      final h = await newHarness();
      expect(
        () => h.staff.create(
            const StaffDraft(name: 'X', role: StaffRole.biller),
            pin: '12'),
        throwsA(isA<ArgumentError>()),
      );
      await h.close();
    });
  });

  group('local sign-in', () {
    test('the right PIN signs in and resolves the role permissions', () async {
      final h = await newHarness();
      final id = await h.staff.create(
        const StaffDraft(name: 'Ramesh', role: StaffRole.biller),
        pin: '1234',
      );

      final result = await h.staffSession.signIn(staffId: id, pin: '1234');

      expect(result.isOk, isTrue);
      expect(h.staffSession.staffName, 'Ramesh');
      expect(h.staffSession.role, StaffRole.biller);
      expect(h.staffSession.can(Perm.saleRecord), isTrue);
      expect(h.staffSession.can(Perm.paymentRecord), isFalse);
      await h.close();
    });

    test('the wrong PIN is refused and nobody is signed in', () async {
      final h = await newHarness();
      final id = await h.staff.create(
        const StaffDraft(name: 'Ramesh', role: StaffRole.biller),
        pin: '1234',
      );

      final result = await h.staffSession.signIn(staffId: id, pin: '9999');

      expect(result.isOk, isFalse);
      expect(result.failure, StaffSignInFailure.wrongPin);
      expect(h.staffSession.current, isNull);
      await h.close();
    });

    test('an INACTIVE staff member cannot sign in even with the right PIN',
        () async {
      final h = await newHarness();
      final id = await h.staff.create(
        const StaffDraft(name: 'Former employee', role: StaffRole.owner),
        pin: '1234',
      );
      await h.staff.setActive(id, false);

      final result = await h.staffSession.signIn(staffId: id, pin: '1234');

      expect(result.isOk, isFalse);
      expect(result.failure, StaffSignInFailure.inactive,
          reason: 'switching someone off must mean they cannot get in, '
              'whether or not they remember the digits');
      expect(h.staffSession.current, isNull);
      await h.close();
    });

    test('a soft-deleted staff member cannot sign in', () async {
      final h = await newHarness();
      final id = await h.staff.create(
        const StaffDraft(name: 'Gone', role: StaffRole.owner),
        pin: '1234',
      );
      await h.staff.softDelete(id);

      final result = await h.staffSession.signIn(staffId: id, pin: '1234');
      expect(result.failure, StaffSignInFailure.notFound);
      await h.close();
    });

    test('someone deactivated while signed in is dropped at the next refresh',
        () async {
      final h = await newHarness();
      final id = await h.signInAs(
          name: 'Sunita', role: StaffRole.owner, pin: '1234');
      expect(h.staffSession.can(Perm.settingsManage), isTrue);

      await h.staff.setActive(id, false);
      await h.staffSession.refreshPermissions();

      expect(h.staffSession.current, isNull);
      expect(h.staffSession.isLocked, isTrue);
      await h.close();
    });

    test('switching users does not touch the cloud session', () async {
      // The shape of the promise: the switch is a local read and a field swap.
      // There is no Authenticator here at all to call.
      final h = await newHarness();
      final biller =
          await h.signInAs(name: 'Ramesh', role: StaffRole.biller, pin: '1111');
      final owner = await h.staff.create(
        const StaffDraft(name: 'Owner', role: StaffRole.owner),
        pin: '2222',
      );

      expect(h.staffSession.staffId, biller);
      await h.staffSession.signIn(staffId: owner, pin: '2222');
      expect(h.staffSession.staffId, owner);
      expect(h.staffSession.can(Perm.paymentRecord), isTrue);
      await h.close();
    });

    test('a staff member with no PIN signs in by being chosen', () async {
      final h = await newHarness();
      final id = await h.staff
          .create(const StaffDraft(name: 'Counter', role: StaffRole.biller));

      final result = await h.staffSession.signIn(staffId: id);
      expect(result.isOk, isTrue,
          reason: 'a one-room shop may deliberately run without PINs');
      await h.close();
    });
  });

  group('single-user mode is untouched', () {
    test('with no staff configured every permission answers yes', () async {
      final h = await newHarness();
      expect(h.staffSession.isConfigured, isFalse);
      expect(h.staffSession.isLocked, isFalse);
      for (final p in Perm.all) {
        expect(h.staffSession.can(p), isTrue, reason: p);
      }
      await h.close();
    });

    test('sales, payments and reversals all work with no staff', () async {
      final h = await newHarness();
      final pid = await stockedProduct(h);
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));

      await sellOnCredit(h, pid, cid);
      await h.payments.recordPayment(
          customerId: cid, amountPaise: 40000, method: 'cash');
      final entries = await h.db.select(h.db.ledgerEntries).get();
      await h.ledger.recordReversal(entries.first);
      await h.stock.recordWriteOff(
          productId: pid, qtyMilli: 1000, reason: 'expired');

      expect(await h.db.customerOutstandingPaise(cid), isNotNull);
      await h.close();
    });

    test('rows written with no staff carry a NULL staff_id, not a fake one',
        () async {
      final h = await newHarness();
      final pid = await stockedProduct(h);
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await sellOnCredit(h, pid, cid);

      final sale = await h.db.select(h.db.sales).getSingle();
      final entry = await h.db.select(h.db.ledgerEntries).getSingle();
      expect(sale.staffId, isNull);
      expect(entry.staffId, isNull,
          reason: 'null means "single-user shop", not "unknown person"');
      await h.close();
    });

    test('adding the first staff member flips the app into locked mode',
        () async {
      final h = await newHarness();
      expect(h.staffSession.isConfigured, isFalse);

      await h.staff.create(
          const StaffDraft(name: 'Owner', role: StaffRole.owner), pin: '1234');
      await h.staffSession.load();

      expect(h.staffSession.isConfigured, isTrue);
      expect(h.staffSession.isLocked, isTrue);
      await h.close();
    });
  });

  group('a BILLER is refused at the write, not only in the widget', () {
    Future<Harness> billerShop() async {
      final h = await newHarness();
      await h.signInAs(name: 'Ramesh', role: StaffRole.biller, pin: '1234');
      return h;
    }

    test('may ring up a credit sale', () async {
      final h = await billerShop();
      final pid = await stockedProduct(h);
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));

      final result = await sellOnCredit(h, pid, cid);
      expect(result.creditPaise, 100000);
      await h.close();
    });

    test('may NOT record a payment', () async {
      final h = await billerShop();
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));

      await expectLater(
        h.payments.recordPayment(
            customerId: cid, amountPaise: 5000, method: 'cash'),
        throwsA(isA<PermissionDenied>().having(
            (e) => e.permission, 'permission', Perm.paymentRecord)),
      );
      // And nothing was half-written.
      expect(await h.db.select(h.db.payments).get(), isEmpty);
      expect(await h.db.select(h.db.ledgerEntries).get(), isEmpty);
      await h.close();
    });

    test('may NOT reverse a ledger entry', () async {
      final h = await billerShop();
      final pid = await stockedProduct(h);
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await sellOnCredit(h, pid, cid);
      final entry = await h.db.select(h.db.ledgerEntries).getSingle();

      // A closure, not a future: `recordReversal` refuses before it ever
      // returns one — the check is the first line of the method.
      expect(
        () => h.ledger.recordReversal(entry),
        throwsA(isA<PermissionDenied>().having(
            (e) => e.permission, 'permission', Perm.ledgerReverse)),
      );
      expect(await h.db.select(h.db.ledgerEntries).get(), hasLength(1));
      await h.close();
    });

    test('may NOT write stock off', () async {
      final h = await billerShop();
      final pid = await stockedProduct(h);

      await expectLater(
        h.stock.recordWriteOff(
            productId: pid, qtyMilli: 1000, reason: 'expired'),
        throwsA(isA<PermissionDenied>().having(
            (e) => e.permission, 'permission', Perm.stockWriteOff)),
      );
      await h.close();
    });

    test('may NOT pay a supplier', () async {
      final h = await billerShop();
      final sid = await h.suppliers.create(const SupplierDraft(name: 'Distro'));

      await expectLater(
        h.supplierPayments.recordPayment(
            supplierId: sid, amountPaise: 1000, method: 'cash'),
        throwsA(isA<PermissionDenied>()),
      );
      await h.close();
    });

    test('may receive stock', () async {
      final h = await billerShop();
      await stockedProduct(h); // would throw if stock.in were refused
      await h.close();
    });
  });

  group('a VIEWER is refused every write', () {
    Future<Harness> viewerShop() async {
      final h = await newHarness();
      await h.signInAs(name: 'Accountant', role: StaffRole.viewer, pin: '1234');
      return h;
    }

    test('may not ring up a sale', () async {
      // Stock has to exist before the viewer signs in — they cannot create it.
      final h = await newHarness();
      final pid = await stockedProduct(h);
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await h.signInAs(name: 'Accountant', role: StaffRole.viewer, pin: '1234');

      await expectLater(
        sellOnCredit(h, pid, cid),
        throwsA(isA<PermissionDenied>()
            .having((e) => e.permission, 'permission', Perm.saleRecord)),
      );
      await h.close();
    });

    test('may not take a payment or receive stock', () async {
      final h = await viewerShop();
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));

      await expectLater(
        h.payments
            .recordPayment(customerId: cid, amountPaise: 1, method: 'cash'),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        h.stock.recordStockIn(lines: const []),
        throwsA(isA<PermissionDenied>()),
      );
      await h.close();
    });

    test('may still read reports', () async {
      final h = await viewerShop();
      expect(h.staffSession.can(Perm.reportsView), isTrue);
      final book = await h.reports.dayBook(DateRange.today());
      expect(book.rows, isEmpty);
      await h.close();
    });
  });

  group('an OWNER may do everything', () {
    test('sale, payment, reversal, write-off and settings all go through',
        () async {
      final h = await newHarness();
      await h.signInAs(name: 'Malik', role: StaffRole.owner, pin: '1234');

      final pid = await stockedProduct(h);
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await sellOnCredit(h, pid, cid);
      await h.payments
          .recordPayment(customerId: cid, amountPaise: 40000, method: 'cash');
      final debit = await (h.db.select(h.db.ledgerEntries)
            ..where((t) => t.type.equals('debit')))
          .getSingle();
      await h.ledger.recordReversal(debit);
      await h.stock
          .recordWriteOff(productId: pid, qtyMilli: 1000, reason: 'expired');

      expect(h.staffSession.can(Perm.settingsManage), isTrue);
      expect(h.staffSession.can(Perm.backupRestore), isTrue);
      expect(h.staffSession.can(Perm.staffManage), isTrue);
      await h.close();
    });
  });

  group('attribution', () {
    test('a sale records who rang it up, on the document AND both ledgers',
        () async {
      final h = await newHarness();
      final staffId =
          await h.signInAs(name: 'Ramesh', role: StaffRole.biller, pin: '1234');
      final pid = await stockedProduct(h);
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await sellOnCredit(h, pid, cid);

      final sale = await h.db.select(h.db.sales).getSingle();
      final debit = await h.db.select(h.db.ledgerEntries).getSingle();
      final saleOut = await (h.db.select(h.db.stockMovements)
            ..where((t) => t.type.equals('sale_out')))
          .getSingle();

      expect(sale.staffId, staffId);
      expect(debit.staffId, staffId);
      expect(saleOut.staffId, staffId);
      await h.close();
    });

    test('a payment records who took the money', () async {
      final h = await newHarness();
      final staffId =
          await h.signInAs(name: 'Malik', role: StaffRole.owner, pin: '1234');
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await h.payments
          .recordPayment(customerId: cid, amountPaise: 5000, method: 'cash');

      final payment = await h.db.select(h.db.payments).getSingle();
      final credit = await h.db.select(h.db.ledgerEntries).getSingle();
      expect(payment.staffId, staffId);
      expect(credit.staffId, staffId);
      await h.close();
    });

    test('a write-off records who declared the stock gone', () async {
      final h = await newHarness();
      final staffId =
          await h.signInAs(name: 'Malik', role: StaffRole.owner, pin: '1234');
      final pid = await stockedProduct(h);
      await h.stock
          .recordWriteOff(productId: pid, qtyMilli: 1000, reason: 'damaged');

      final movement = await (h.db.select(h.db.stockMovements)
            ..where((t) => t.type.equals('write_off')))
          .getSingle();
      expect(movement.staffId, staffId);
      expect(movement.reason, 'damaged');
      await h.close();
    });

    test('two staff on one laptop are attributed separately', () async {
      final h = await newHarness();
      final ramesh =
          await h.signInAs(name: 'Ramesh', role: StaffRole.owner, pin: '1111');
      final pid = await stockedProduct(h);
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await sellOnCredit(h, pid, cid);

      final sunita = await h.staff.create(
          const StaffDraft(name: 'Sunita', role: StaffRole.owner),
          pin: '2222');
      await h.staffSession.signIn(staffId: sunita, pin: '2222');
      await h.payments
          .recordPayment(customerId: cid, amountPaise: 5000, method: 'cash');

      final entries = await (h.db.select(h.db.ledgerEntries)
            ..orderBy([(t) => OrderingTerm(expression: t.createdAt)]))
          .get();
      expect(entries.map((e) => e.staffId),
          containsAllInOrder([ramesh, sunita]));
      await h.close();
    });

    test('attribution on a ledger row is immutable — the guard refuses',
        () async {
      final h = await newHarness();
      await h.signInAs(name: 'Ramesh', role: StaffRole.owner, pin: '1234');
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await h.payments
          .recordPayment(customerId: cid, amountPaise: 5000, method: 'cash');
      final entry = await h.db.select(h.db.ledgerEntries).getSingle();

      // Rewriting who took the money would be the single most valuable edit for
      // anyone dishonest. It is the same append-only guard that blocks it as
      // blocks changing the amount (CLAUDE.md §4).
      await expectLater(
        h.db.customUpdate(
          'UPDATE ledger_entries SET staff_id = ? WHERE id = ?',
          variables: [
            const Variable<String>('somebody-else'),
            Variable<String>(entry.id),
          ],
        ),
        throwsA(isA<StateError>()),
      );

      final after = await h.db.select(h.db.ledgerEntries).getSingle();
      expect(after.staffId, entry.staffId);
      await h.close();
    });

    test('a stock movement cannot be re-attributed either', () async {
      final h = await newHarness();
      await h.signInAs(name: 'Ramesh', role: StaffRole.owner, pin: '1234');
      await stockedProduct(h);

      await expectLater(
        h.db.customUpdate(
            "UPDATE stock_movements SET staff_id = 'x' WHERE 1 = 1"),
        throwsA(isA<StateError>()),
      );
      await h.close();
    });

    test('the day book names who did each thing', () async {
      final h = await newHarness();
      await h.signInAs(name: 'Ramesh', role: StaffRole.owner, pin: '1111');
      final pid = await stockedProduct(h);
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await sellOnCredit(h, pid, cid);

      final sunita = await h.staff.create(
          const StaffDraft(name: 'Sunita', role: StaffRole.owner),
          pin: '2222');
      await h.staffSession.signIn(staffId: sunita, pin: '2222');
      await h.payments
          .recordPayment(customerId: cid, amountPaise: 5000, method: 'cash');

      final book = await h.reports.dayBook(DateRange.today());
      final sale =
          book.rows.firstWhere((r) => r.kind == DayBookKind.sale);
      final payment =
          book.rows.firstWhere((r) => r.kind == DayBookKind.payment);

      expect(sale.staffName, 'Ramesh');
      expect(payment.staffName, 'Sunita');
      await h.close();
    });

    test('a deactivated employee still appears on the rows they wrote',
        () async {
      final h = await newHarness();
      final id =
          await h.signInAs(name: 'Ramesh', role: StaffRole.owner, pin: '1111');
      final pid = await stockedProduct(h);
      final cid = await h.customers.create(const CustomerDraft(name: 'Farmer'));
      await sellOnCredit(h, pid, cid);

      await h.staff.setActive(id, false);

      final book = await h.reports.dayBook(DateRange.today());
      expect(book.rows.single.staffName, 'Ramesh',
          reason: 'attribution outlives employment — that is why it exists');
      await h.close();
    });
  });

  group('permission checks are on the service, not the screen', () {
    test('a service handed a bare actor enforces without any UI at all',
        () async {
      // Proves the check is not something a widget does on the way in: this
      // BillingService has never met a widget.
      final h = await newHarness(
        actor: const StaffActor(
          staffId: 'nobody',
          staffName: 'Nobody',
          permissions: {Perm.stockIn},
        ),
      );
      await expectLater(
        h.billing.recordSale(const SaleRequest(
          paymentType: 'cash',
          amountPaidPaise: 0,
          lines: [
            SaleLineInput(
                productId: 'p', qtyMilli: 1000, unitPricePaise: 1, gstRateBp: 0)
          ],
        )),
        throwsA(isA<PermissionDenied>()),
      );
      await h.close();
    });

    test('PermissionDenied names both the person and the permission', () {
      const denied = PermissionDenied(Perm.paymentRecord, staffName: 'Ramesh');
      expect(denied.toString(), contains('Ramesh'));
      expect(denied.toString(), contains(Perm.paymentRecord));
    });
  });
}

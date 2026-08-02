import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/auth/permissions.dart';
import 'package:krishi_khata/data/local/append_only_guard.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/staff/data/staff_repository.dart';
import 'package:krishi_khata/features/reports/domain/reports.dart';
import 'package:krishi_khata/features/staff/domain/staff_advance.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_repository.dart';

import 'support/harness.dart';

/// The FOURTH append-only ledger: staff salary advances.
///
/// Same four properties the other three are held to (CLAUDE.md §4): the balance
/// is derived by SUM and never stored, a mistake is corrected by appending a
/// reversal rather than editing, the guard refuses UPDATE/DELETE outright, and
/// money is integer paise. Plus one this ledger needs specifically — an advance
/// must never contaminate a farmer's udhaar or a distributor's payable.
///
/// **Out of scope, deliberately and permanently:** attendance, leave, salary
/// structures, payslips, statutory deductions. There is nothing here to test for
/// them because there is nothing to build.
void main() {
  /// An owner (the only seeded role holding `staff_advance.manage`) plus one
  /// employee to give advances to. Returns the employee's id.
  Future<String> shopWithEmployee(Harness h, {String name = 'Ramesh'}) async {
    await h.signInAs(name: 'Malik', role: StaffRole.owner, pin: '1111');
    return h.staff
        .create(StaffDraft(name: name, role: StaffRole.biller), pin: '2222');
  }

  group('the balance is derived, never stored', () {
    test('advances add up and repayments subtract, exactly', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);

      await h.staffAdvances
          .recordAdvance(staffId: emp, amountPaise: 200000); // ₹2,000
      await h.staffAdvances
          .recordAdvance(staffId: emp, amountPaise: 50000); // ₹500
      await h.staffAdvances
          .recordRepayment(staffId: emp, amountPaise: 80000); // ₹800

      expect(await h.db.staffAdvanceBalancePaise(emp), 170000); // ₹1,700
      await h.close();
    });

    test('an opening advance is carried in as a positive entry', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);

      await h.staffAdvances
          .recordOpeningFor(staffId: emp, amountPaise: 125000);
      await h.staffAdvances.recordRepayment(staffId: emp, amountPaise: 25000);

      expect(await h.db.staffAdvanceBalancePaise(emp), 100000);
      await h.close();
    });

    test('repaying more than was advanced leaves the SHOP owing — a negative '
        'balance, not a clamped zero', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);

      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 50000);
      await h.staffAdvances.recordRepayment(staffId: emp, amountPaise: 70000);

      expect(await h.db.staffAdvanceBalancePaise(emp), -20000,
          reason: 'the ledger records what happened; clamping would hide a '
              'real ₹200 the employee is owed');
      await h.close();
    });

    test('there is no stored balance column to go stale', () async {
      final h = await newHarness();
      final columns = await h.db
          .customSelect('PRAGMA table_info(staff_advance_entries)')
          .get();
      final names = columns.map((r) => r.read<String>('name')).toSet();

      expect(names, contains('amount_paise'));
      expect(names, isNot(contains('balance')));
      expect(names, isNot(contains('balance_paise')));
      expect(names, isNot(contains('outstanding_paise')));
      // And no updated_at / deleted_at: the row is frozen once written.
      expect(names, isNot(contains('updated_at')));
      expect(names, isNot(contains('deleted_at')));
      await h.close();
    });

    test('the running balance accumulates in chronological order', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);

      await h.staffAdvances.recordOpeningFor(
          staffId: emp, amountPaise: 100000, date: '2026-01-01');
      await h.staffAdvances.recordAdvance(
          staffId: emp, amountPaise: 50000, date: '2026-02-01');
      await h.staffAdvances.recordRepayment(
          staffId: emp, amountPaise: 30000, date: '2026-03-01');

      final rows = await h.staffAdvances.watchStatement(emp).first;
      expect(rows.map((r) => r.runningBalancePaise), [100000, 150000, 120000]);
      await h.close();
    });

    test('the store total sums every employee', () async {
      final h = await newHarness();
      final a = await shopWithEmployee(h, name: 'Ramesh');
      final b = await h.staff.create(
          const StaffDraft(name: 'Sunita', role: StaffRole.biller));

      await h.staffAdvances.recordAdvance(staffId: a, amountPaise: 200000);
      await h.staffAdvances.recordAdvance(staffId: b, amountPaise: 150000);
      await h.staffAdvances.recordRepayment(staffId: b, amountPaise: 50000);

      expect(await h.db.watchTotalStaffAdvancePaise(h.storeId).first, 300000);
      await h.close();
    });

    test('the balances list includes staff who have never taken an advance',
        () async {
      final h = await newHarness();
      final owed = await shopWithEmployee(h, name: 'Ramesh');
      await h.staff.create(
          const StaffDraft(name: 'Never Borrowed', role: StaffRole.biller));
      await h.staffAdvances.recordAdvance(staffId: owed, amountPaise: 100000);

      final rows = await h.staffAdvances.watchBalances().first;
      final byName = {for (final r in rows) r.staff.name: r.balancePaise};

      expect(byName['Ramesh'], 100000);
      expect(byName['Never Borrowed'], 0,
          reason: 'you open this screen to GIVE an advance as often as to '
              'check one');
      await h.close();
    });
  });

  group('corrections are appended, never applied in place', () {
    test('a reversal cancels the entry WITHOUT mutating it', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      await h.staffAdvances.recordAdvance(
          staffId: emp, amountPaise: 200000, note: 'typo — meant 2,000 not 20,000');

      final original =
          await h.db.select(h.db.staffAdvanceEntries).getSingle();
      await h.staffAdvances.recordReversal(original);

      final all = await h.db.select(h.db.staffAdvanceEntries).get();
      expect(all, hasLength(2), reason: 'the correction is a NEW row');
      expect(await h.db.staffAdvanceBalancePaise(emp), 0);

      // The original is byte-for-byte what it was.
      final stillThere =
          all.firstWhere((e) => e.id == original.id);
      expect(stillThere.amountPaise, 200000);
      expect(stillThere.type, StaffAdvanceType.advance);
      expect(stillThere.note, original.note);
      expect(stillThere.createdAt, original.createdAt);

      // …and the reversal points back at what it cancelled.
      final reversal = all.firstWhere((e) => e.id != original.id);
      expect(reversal.type, StaffAdvanceType.adjustment);
      expect(reversal.amountPaise, -200000);
      expect(reversal.sourceId, original.id);
      await h.close();
    });

    test('a signed adjustment corrects in either direction', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 100000);

      await h.staffAdvances
          .recordAdjustment(staffId: emp, amountPaise: -10000, note: 'rounded');
      expect(await h.db.staffAdvanceBalancePaise(emp), 90000);

      await h.staffAdvances.recordAdjustment(staffId: emp, amountPaise: 5000);
      expect(await h.db.staffAdvanceBalancePaise(emp), 95000);
      await h.close();
    });

    test('a zero adjustment is refused — it would be a row that says nothing',
        () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      expect(
        () => h.staffAdvances.recordAdjustment(staffId: emp, amountPaise: 0),
        throwsA(isA<ArgumentError>()),
      );
      await h.close();
    });

    test('a zero or negative advance/repayment is refused', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      // Closures, not futures: these methods validate before they return one.
      expect(
        () => h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 0),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => h.staffAdvances.recordRepayment(staffId: emp, amountPaise: -1),
        throwsA(isA<ArgumentError>()),
      );
      await h.close();
    });
  });

  group('the append-only guard fires', () {
    test('staff_advance_entries is a protected table', () {
      expect(AppendOnlyGuard.protectedTables, contains('staff_advance_entries'));
      expect(
          AppendOnlyGuard.isBlockedStatement(
              'UPDATE staff_advance_entries SET amount_paise = 1'),
          isTrue);
      expect(
          AppendOnlyGuard.isBlockedStatement(
              'DELETE FROM staff_advance_entries WHERE id = ?'),
          isTrue);
      expect(
          AppendOnlyGuard.isBlockedStatement(
              'SELECT * FROM staff_advance_entries'),
          isFalse);
    });

    test('an UPDATE on a real advance row is refused at the data layer',
        () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 100000);
      final entry = await h.db.select(h.db.staffAdvanceEntries).getSingle();

      await expectLater(
        h.db.customUpdate(
          'UPDATE staff_advance_entries SET amount_paise = 1 WHERE id = ?',
          variables: [Variable<String>(entry.id)],
        ),
        throwsA(isA<StateError>()),
      );
      expect(await h.db.staffAdvanceBalancePaise(emp), 100000);
      await h.close();
    });

    test('a DELETE is refused too', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 100000);

      await expectLater(
        h.db.customUpdate('DELETE FROM staff_advance_entries'),
        throwsA(isA<StateError>()),
      );
      expect(await h.db.select(h.db.staffAdvanceEntries).get(), hasLength(1));
      await h.close();
    });
  });

  group('advances do not leak into the other three ledgers', () {
    test('an advance changes NO customer balance and NO supplier payable',
        () async {
      // The supplier ledger asserts this explicitly (DECISIONS §17) and so does
      // this one. Four ledgers in four tables is only worth the separation if
      // something checks that the separation holds.
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      final customerId =
          await h.customers.create(const CustomerDraft(name: 'Farmer'));
      final supplierId =
          await h.suppliers.create(const SupplierDraft(name: 'Distro'));

      await h.ledger
          .recordOpeningFor(customerId: customerId, amountPaise: 500000);
      await h.supplierLedger
          .recordOpeningFor(supplierId: supplierId, amountPaise: 300000);

      final khataBefore = await h.db.customerOutstandingPaise(customerId);
      final payableBefore = await h.db.supplierPayablePaise(supplierId);

      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 200000);
      await h.staffAdvances.recordRepayment(staffId: emp, amountPaise: 50000);

      expect(await h.db.customerOutstandingPaise(customerId), khataBefore);
      expect(await h.db.supplierPayablePaise(supplierId), payableBefore);
      expect(await h.db.staffAdvanceBalancePaise(emp), 150000);
      await h.close();
    });

    test('the totals stay in their own tables', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      final customerId =
          await h.customers.create(const CustomerDraft(name: 'Farmer'));
      final supplierId =
          await h.suppliers.create(const SupplierDraft(name: 'Distro'));

      await h.ledger
          .recordOpeningFor(customerId: customerId, amountPaise: 500000);
      await h.supplierLedger
          .recordOpeningFor(supplierId: supplierId, amountPaise: 300000);
      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 200000);

      expect(await h.db.watchTotalOutstandingPaise(h.storeId).first, 500000);
      expect(await h.db.watchTotalPayablePaise(h.storeId).first, 300000);
      expect(await h.db.watchTotalStaffAdvancePaise(h.storeId).first, 200000);
      await h.close();
    });

    test('an advance does not appear in the day book', () async {
      // Money left the till, but it is not a sale and not a collection. Showing
      // it as either would misstate the day's takings.
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 200000);

      final book = await h.reports.dayBook(DateRange.today());
      expect(book.rows, isEmpty);
      expect(book.cashSalesPaise, 0);
      expect(book.paymentsPaise, 0);
      await h.close();
    });

    test('a customer ledger row never lands in the advance table, and vice '
        'versa', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      final customerId =
          await h.customers.create(const CustomerDraft(name: 'Farmer'));

      await h.ledger
          .recordOpeningFor(customerId: customerId, amountPaise: 500000);
      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 200000);

      expect(await h.db.select(h.db.ledgerEntries).get(), hasLength(1));
      expect(await h.db.select(h.db.staffAdvanceEntries).get(), hasLength(1));
      // Not a WHERE clause anybody has to remember — different tables.
      final advance = await h.db.select(h.db.staffAdvanceEntries).getSingle();
      expect(advance.staffId, emp);
      await h.close();
    });
  });

  group('permissions', () {
    test('a BILLER cannot write themselves an advance', () async {
      final h = await newHarness();
      await h.signInAs(name: 'Ramesh', role: StaffRole.biller, pin: '1234');
      final me = h.staffSession.staffId!;

      expect(
        () => h.staffAdvances.recordAdvance(staffId: me, amountPaise: 500000),
        throwsA(isA<PermissionDenied>().having(
            (e) => e.permission, 'permission', Perm.staffAdvanceManage)),
      );
      expect(await h.db.select(h.db.staffAdvanceEntries).get(), isEmpty);
      await h.close();
    });

    test('a BILLER cannot record a repayment or reverse an entry', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 100000);
      final entry = await h.db.select(h.db.staffAdvanceEntries).getSingle();

      // Hand over to a biller.
      final biller = await h.staff.create(
          const StaffDraft(name: 'Sunita', role: StaffRole.biller),
          pin: '3333');
      await h.staffSession.signIn(staffId: biller, pin: '3333');

      expect(
        () => h.staffAdvances.recordRepayment(staffId: emp, amountPaise: 1000),
        throwsA(isA<PermissionDenied>()),
      );
      expect(
        () => h.staffAdvances.recordReversal(entry),
        throwsA(isA<PermissionDenied>()
            .having((e) => e.permission, 'permission', Perm.ledgerReverse)),
      );
      await h.close();
    });

    test('with no staff configured the whole thing still works', () async {
      // Single-user mode: no permission is denied and nothing is attributed,
      // exactly as everywhere else.
      final h = await newHarness();
      final emp = await h.staff
          .create(const StaffDraft(name: 'Ramesh', role: StaffRole.biller));

      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 100000);
      final entry = await h.db.select(h.db.staffAdvanceEntries).getSingle();

      expect(entry.recordedByStaffId, isNull);
      expect(await h.db.staffAdvanceBalancePaise(emp), 100000);
      await h.close();
    });
  });

  group('attribution', () {
    test('every row records BOTH who received it and who handed it over',
        () async {
      final h = await newHarness();
      final owner = h.staffSession.staffId; // null until shopWithEmployee signs in
      expect(owner, isNull);

      final emp = await shopWithEmployee(h);
      final giver = h.staffSession.staffId;

      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 200000);
      final entry = await h.db.select(h.db.staffAdvanceEntries).getSingle();

      expect(entry.staffId, emp, reason: 'who received it');
      expect(entry.recordedByStaffId, giver, reason: 'who handed it over');
      expect(entry.staffId, isNot(entry.recordedByStaffId));
      await h.close();
    });

    test('attribution on an advance is immutable', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      await h.staffAdvances.recordAdvance(staffId: emp, amountPaise: 100000);

      await expectLater(
        h.db.customUpdate(
            "UPDATE staff_advance_entries SET recorded_by_staff_id = 'x'"),
        throwsA(isA<StateError>()),
      );
      await h.close();
    });
  });

  group('the backup covers the fourth ledger', () {
    test('advances are exported as CSV alongside the other three', () async {
      final h = await newHarness();
      final emp = await shopWithEmployee(h);
      await h.staffAdvances.recordAdvance(
          staffId: emp, amountPaise: 200000, note: 'festival advance');
      await h.staffAdvances.recordRepayment(staffId: emp, amountPaise: 50000);

      final csv = await h.backup.exportStaffAdvanceEntriesCsv();
      final lines = csv.trim().split('\n');

      expect(lines.first, contains('staff_id'));
      expect(lines.first, contains('recorded_by_staff_id'));
      expect(lines, hasLength(3)); // header + two entries
      expect(csv, contains('200000'));
      expect(csv, contains('-50000'), reason: 'the sign is the data');
      expect(csv, contains('festival advance'));
      await h.close();
    });
  });
}

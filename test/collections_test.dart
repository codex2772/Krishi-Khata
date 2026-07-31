import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_repository.dart';

import 'support/harness.dart';

const _today = '2026-07-31';

String daysAgo(int n) => DateTime.parse(_today)
    .subtract(Duration(days: n))
    .toIso8601String()
    .substring(0, 10);

void main() {
  late Harness h;

  setUp(() async => h = await newHarness());
  tearDown(() async => h.close());

  Future<String> customer(String name) => h.customers.create(
      CustomerDraft(name: name, phone: '98765${name.hashCode.abs() % 100000}'));

  /// Charges and payments straight into the ledger with controlled dates, so
  /// ageing can be tested without inventing months of sales history.
  Future<void> charge(String customerId, String date, int paise) => h.ledger
      .recordOpeningFor(customerId: customerId, amountPaise: paise, date: date);

  Future<void> pay(String customerId, int paise, {String? date}) =>
      h.payments.recordPayment(
        customerId: customerId,
        amountPaise: paise,
        method: 'cash',
        date: date ?? _today,
      );

  group('Aging over the real ledger', () {
    test('buckets a customer built from actual ledger rows', () async {
      final c = await customer('Ramesh');
      await charge(c, daysAgo(100), 100000);
      await charge(c, daysAgo(45), 50000);
      await charge(c, daysAgo(5), 25000);

      final aging = await h.collections.agingFor(c, asOf: _today);

      expect(aging.buckets.days90plus, 100000);
      expect(aging.buckets.days31to60, 50000);
      expect(aging.buckets.days0to30, 25000);
      expect(aging.outstandingPaise, 175000);
    });

    test('a payment settles the oldest charge, changing the buckets', () async {
      final c = await customer('Suresh');
      await charge(c, daysAgo(120), 60000);
      await charge(c, daysAgo(10), 40000);

      expect((await h.collections.agingFor(c, asOf: _today)).buckets.days90plus,
          60000);

      await pay(c, 60000);

      final after = await h.collections.agingFor(c, asOf: _today);
      expect(after.buckets.days90plus, 0,
          reason: 'FIFO retires the oldest charge first');
      expect(after.buckets.days0to30, 40000);
    });
  });

  group('Reconciliation with the khata ledger', () {
    test('aging totals equal total outstanding, customer by customer',
        () async {
      final a = await customer('Anil');
      final b = await customer('Bhim');
      await charge(a, daysAgo(95), 123456);
      await charge(a, daysAgo(20), 77777);
      await pay(a, 100000);
      await charge(b, daysAgo(200), 50000);
      await pay(b, 80000); // overpaid — b is in credit

      for (final id in [a, b]) {
        final aging = await h.collections.agingFor(id, asOf: _today);
        expect(aging.outstandingPaise, await h.db.customerOutstandingPaise(id),
            reason: 'per-customer aging must match the ledger sum');
        expect(aging.buckets.outstandingPaise, aging.outstandingPaise,
            reason: 'buckets minus advances must reconcile');
      }
    });

    test('the aging summary reconciles to the khata total', () async {
      final a = await customer('Anil');
      final b = await customer('Bhim');
      final c = await customer('Chandra');
      await charge(a, daysAgo(100), 250000);
      await charge(b, daysAgo(40), 125000);
      await charge(c, daysAgo(5), 60000);
      await pay(a, 50000);
      await pay(b, 200000); // overpays: b ends in credit

      final summary =
          await h.collections.summary(overdueAfterDays: 30, asOf: _today);
      final ledgerTotal =
          await h.db.watchTotalOutstandingPaise(h.storeId).first;

      expect(summary.totalOutstandingPaise, ledgerTotal,
          reason: 'the aging report and the khata ledger must agree');
      expect(summary.buckets.outstandingPaise, ledgerTotal,
          reason: 'bucket totals must reconcile to the ledger, not drift');
    });

    test('supplier entries never leak into customer aging', () async {
      final c = await customer('Ramesh');
      await charge(c, daysAgo(50), 100000);
      final sid = await h.suppliers
          .create(const SupplierDraft(name: 'Agro Distributors'));
      await h.supplierLedger
          .recordOpeningFor(supplierId: sid, amountPaise: 900000);

      final summary =
          await h.collections.summary(overdueAfterDays: 30, asOf: _today);

      expect(summary.totalOutstandingPaise, 100000,
          reason: 'payables are a different ledger entirely (DECISIONS §17)');
      expect(summary.rows, hasLength(1));
    });
  });

  group('Collections list', () {
    test('lists only overdue customers, worst first', () async {
      final big = await customer('Big');
      final small = await customer('Small');
      final recent = await customer('Recent');
      await charge(big, daysAgo(120), 500000);
      await charge(small, daysAgo(60), 100000);
      await charge(recent, daysAgo(3), 900000); // large but not yet overdue

      final list = await h.collections
          .collectionsList(overdueAfterDays: 30, asOf: _today);

      expect(list.map((r) => r.customer.name), ['Big', 'Small']);
      expect(list.first.overduePaise, 500000);
      expect(list.first.oldestOpenAgeDays, 120);
    });

    test('a customer in credit never appears on the call list', () async {
      final c = await customer('Prepaid');
      await charge(c, daysAgo(200), 50000);
      await pay(c, 80000); // paid more than owed

      final list = await h.collections
          .collectionsList(overdueAfterDays: 30, asOf: _today);

      expect(list, isEmpty,
          reason: 'an advance must never put someone on the chase list');
      final aging = await h.collections.agingFor(c, asOf: _today);
      expect(aging.buckets.unappliedCreditPaise, 30000);
    });

    test('a broken promise outranks a bigger debt', () async {
      final bigger = await customer('Bigger');
      final promised = await customer('Promised');
      await charge(bigger, daysAgo(60), 900000);
      await charge(promised, daysAgo(60), 100000);
      await h.collections.saveFollowup(
          customerId: promised, promiseDate: daysAgo(5), note: 'said Tuesday');

      final list = await h.collections
          .collectionsList(overdueAfterDays: 30, asOf: _today);

      expect(list.first.customer.name, 'Promised',
          reason: 'someone who broke a promise is chased before a bigger debt');
      expect(list.first.promiseBroken(_today), isTrue);
      expect(list.last.customer.name, 'Bigger');
    });

    test('the overdue threshold is configuration, not a constant', () async {
      final c = await customer('Ramesh');
      await charge(c, daysAgo(45), 100000);

      expect(
          await h.collections
              .collectionsList(overdueAfterDays: 30, asOf: _today),
          hasLength(1));
      expect(
          await h.collections
              .collectionsList(overdueAfterDays: 60, asOf: _today),
          isEmpty,
          reason: 'a shop that allows a season should see nobody yet');
    });
  });

  group('Follow-up state', () {
    test('promise-to-pay persists and is editable', () async {
      final c = await customer('Ramesh');
      await h.collections.saveFollowup(
          customerId: c, promiseDate: '2026-08-15', note: 'after harvest');

      var f = await h.collections.followupFor(c);
      expect(f!.promiseDate, '2026-08-15');
      expect(f.note, 'after harvest');

      // Editable, unlike a ledger row.
      await h.collections.saveFollowup(
          customerId: c,
          promiseDate: '2026-08-30',
          note: 'slipped a fortnight');
      f = await h.collections.followupFor(c);
      expect(f!.promiseDate, '2026-08-30');
      expect(f.note, 'slipped a fortnight');

      final count = await h.db
          .customSelect('SELECT COUNT(*) AS n FROM customer_followups')
          .getSingle();
      expect(count.read<int>('n'), 1,
          reason: 'one live follow-up per customer');
    });

    test('a follow-up writes NOTHING to the ledger', () async {
      final c = await customer('Ramesh');
      await charge(c, daysAgo(40), 100000);

      final before = await h.db.customerOutstandingPaise(c);
      final rowsBefore = await h.db
          .customSelect('SELECT COUNT(*) AS n FROM ledger_entries')
          .getSingle();

      await h.collections.saveFollowup(
          customerId: c, promiseDate: '2026-08-15', note: 'promised');
      await h.collections.clearFollowup(c);

      expect(await h.db.customerOutstandingPaise(c), before);
      final rowsAfter = await h.db
          .customSelect('SELECT COUNT(*) AS n FROM ledger_entries')
          .getSingle();
      expect(rowsAfter.read<int>('n'), rowsBefore.read<int>('n'),
          reason: 'follow-up state is a note, never a financial fact');
    });

    test('clearing a follow-up hides it but keeps the row', () async {
      final c = await customer('Ramesh');
      await h.collections.saveFollowup(customerId: c, note: 'called once');
      await h.collections.clearFollowup(c);

      expect(await h.collections.followupFor(c), isNull);
      final all = await h.db
          .customSelect('SELECT COUNT(*) AS n FROM customer_followups')
          .getSingle();
      expect(all.read<int>('n'), 1, reason: 'soft-delete, per CLAUDE.md §6');
    });

    test('blank promise and note are stored as null, not empty strings',
        () async {
      final c = await customer('Ramesh');
      await h.collections
          .saveFollowup(customerId: c, promiseDate: '  ', note: '');

      final f = await h.collections.followupFor(c);
      expect(f!.promiseDate, isNull);
      expect(f.note, isNull);
    });
  });

  group('Dashboard figures', () {
    test('overdue total and customers past 90 days', () async {
      final a = await customer('Anil');
      final b = await customer('Bhim');
      final c = await customer('Chandra');
      await charge(a, daysAgo(120), 100000);
      await charge(b, daysAgo(95), 200000);
      await charge(c, daysAgo(10), 400000);

      final summary =
          await h.collections.summary(overdueAfterDays: 30, asOf: _today);

      expect(summary.customersPast90, 2);
      expect(summary.totalOverduePaise, 300000);
      expect(summary.totalOutstandingPaise, 700000);
    });

    test('a settled customer drops out of the summary entirely', () async {
      final c = await customer('Settled');
      await charge(c, daysAgo(50), 100000);
      await pay(c, 100000);

      final summary =
          await h.collections.summary(overdueAfterDays: 30, asOf: _today);
      expect(summary.rows, isEmpty);
      expect(summary.totalOutstandingPaise, 0);

      final withZeroes = await h.collections
          .summary(overdueAfterDays: 30, asOf: _today, onlyWithBalance: false);
      expect(withZeroes.rows, hasLength(1));
    });
  });

  group('Immutability still holds', () {
    test('the ledger stays append-only while collections read it', () async {
      final c = await customer('Ramesh');
      await charge(c, daysAgo(40), 100000);
      await h.collections.agingFor(c, asOf: _today);

      await expectLater(
        h.db.customUpdate(
          'UPDATE ledger_entries SET amount_paise = 1 WHERE customer_id = ?',
          variables: [Variable<String>(c)],
        ),
        throwsA(isA<StateError>()),
      );
    });
  });
}

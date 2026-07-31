import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/features/khata/domain/aging.dart';

/// `asOf` for every test, so ages are arithmetic and not "whenever this ran".
const _today = '2026-07-31';

LedgerFact charge(String id, String date, int paise) =>
    LedgerFact(id: id, date: date, amountPaise: paise);

LedgerFact payment(String id, String date, int paise) =>
    LedgerFact(id: id, date: date, amountPaise: -paise);

/// n days before [_today].
String daysAgo(int n) => DateTime.parse(_today)
    .subtract(Duration(days: n))
    .toIso8601String()
    .substring(0, 10);

void main() {
  group('FIFO allocation', () {
    test('a payment settles the OLDEST charge first', () {
      final aging = allocateFifo([
        charge('c1', daysAgo(100), 100000), // ₹1,000, oldest
        charge('c2', daysAgo(10), 200000), // ₹2,000, recent
        payment('p1', daysAgo(1), 100000), // ₹1,000 paid
      ], asOf: _today);

      // The old charge is gone; the recent one is untouched.
      expect(aging.openLots, hasLength(1));
      expect(aging.openLots.single.entryId, 'c2');
      expect(aging.openLots.single.outstandingPaise, 200000);
      expect(aging.buckets.days90plus, 0,
          reason: 'the 100-day-old charge was paid off');
      expect(aging.buckets.days0to30, 200000);
    });

    test('a payment spills over into the next charge when it more than covers',
        () {
      final aging = allocateFifo([
        charge('c1', daysAgo(100), 100000),
        charge('c2', daysAgo(50), 100000),
        charge('c3', daysAgo(5), 100000),
        payment('p1', daysAgo(1), 250000), // covers c1, c2 and half of c3
      ], asOf: _today);

      expect(aging.openLots, hasLength(1));
      expect(aging.openLots.single.entryId, 'c3');
      expect(aging.openLots.single.outstandingPaise, 50000);
      expect(aging.openLots.single.originalPaise, 100000,
          reason: 'the original charge is reported alongside what is left');
    });

    test('a partial payment leaves the oldest charge partly open', () {
      final aging = allocateFifo([
        charge('c1', daysAgo(95), 100000),
        payment('p1', daysAgo(1), 30000),
      ], asOf: _today);

      expect(aging.openLots.single.outstandingPaise, 70000);
      expect(aging.buckets.days90plus, 70000,
          reason: 'the remainder keeps the age of the charge it belongs to');
    });

    test('several payments accumulate against the queue of charges', () {
      final aging = allocateFifo([
        charge('c1', daysAgo(120), 50000),
        charge('c2', daysAgo(80), 50000),
        charge('c3', daysAgo(20), 50000),
        payment('p1', daysAgo(10), 30000),
        payment('p2', daysAgo(5), 40000),
      ], asOf: _today);

      // ₹700 of payments against ₹500 + ₹500 + ₹500 of charges, oldest first:
      // c1 fully paid (500), c2 gets 200 leaving 300, c3 untouched.
      expect(aging.openLots.map((l) => l.entryId), ['c2', 'c3']);
      expect(aging.openLots.first.outstandingPaise, 30000);
      expect(aging.openLots.last.outstandingPaise, 50000);
    });

    test('order of arrival does not change the answer', () {
      final facts = [
        payment('p1', daysAgo(5), 60000),
        charge('c2', daysAgo(20), 50000),
        charge('c1', daysAgo(70), 50000),
      ];
      final forwards = allocateFifo(facts, asOf: _today);
      final backwards = allocateFifo(facts.reversed.toList(), asOf: _today);

      expect(forwards.openLots.map((l) => l.entryId),
          backwards.openLots.map((l) => l.entryId));
      expect(forwards.buckets.days0to30, backwards.buckets.days0to30);
      // c1 (₹500) fully paid, c2 has ₹400 left.
      expect(forwards.openLots.single.entryId, 'c2');
      expect(forwards.openLots.single.outstandingPaise, 40000);
    });

    test('a payment dated before the charge it settles still applies', () {
      // Farmers pay in advance before the season; the money is still theirs to
      // spend against later charges.
      final aging = allocateFifo([
        payment('p1', daysAgo(60), 100000),
        charge('c1', daysAgo(10), 60000),
      ], asOf: _today);

      expect(aging.openLots, isEmpty);
      expect(aging.buckets.unappliedCreditPaise, 40000);
      expect(aging.outstandingPaise, -40000);
    });
  });

  group('Bucket boundaries', () {
    test('exactly 30, 60 and 90 days fall in the LOWER bucket', () {
      final aging = allocateFifo([
        charge('a', daysAgo(30), 1000),
        charge('b', daysAgo(60), 2000),
        charge('c', daysAgo(90), 3000),
      ], asOf: _today);

      expect(aging.buckets.days0to30, 1000, reason: '30 days is still 0–30');
      expect(aging.buckets.days31to60, 2000, reason: '60 days is still 31–60');
      expect(aging.buckets.days61to90, 3000, reason: '90 days is still 61–90');
      expect(aging.buckets.days90plus, 0);
    });

    test('one day past each boundary moves up a bucket', () {
      final aging = allocateFifo([
        charge('a', daysAgo(31), 1000),
        charge('b', daysAgo(61), 2000),
        charge('c', daysAgo(91), 3000),
      ], asOf: _today);

      expect(aging.buckets.days0to30, 0);
      expect(aging.buckets.days31to60, 1000);
      expect(aging.buckets.days61to90, 2000);
      expect(aging.buckets.days90plus, 3000);
    });

    test('today and a future-dated charge are both "current"', () {
      final aging = allocateFifo([
        charge('a', _today, 1000),
        charge('b', '2026-12-31', 2000),
      ], asOf: _today);

      expect(aging.buckets.days0to30, 3000);
      expect(aging.openLots.every((l) => l.ageDays >= 0), isTrue,
          reason: 'a future charge is age 0, never negative');
    });

    test('the boundary classifier itself', () {
      expect(AgingBuckets.bucketIndexFor(0), 0);
      expect(AgingBuckets.bucketIndexFor(30), 0);
      expect(AgingBuckets.bucketIndexFor(31), 1);
      expect(AgingBuckets.bucketIndexFor(60), 1);
      expect(AgingBuckets.bucketIndexFor(61), 2);
      expect(AgingBuckets.bucketIndexFor(90), 2);
      expect(AgingBuckets.bucketIndexFor(91), 3);
    });
  });

  group('Credit balances are not overdue', () {
    test('a customer in credit shows nothing overdue', () {
      final aging = allocateFifo([
        charge('c1', daysAgo(200), 50000),
        payment('p1', daysAgo(1), 80000), // overpaid by ₹300
      ], asOf: _today);

      expect(aging.outstandingPaise, -30000);
      expect(aging.buckets.unappliedCreditPaise, 30000);
      expect(aging.openLots, isEmpty);
      expect(aging.overduePaise(30), 0,
          reason: 'a customer holding an advance must never be chased');
    });

    test('an advance offsets an old charge before anything looks overdue', () {
      final aging = allocateFifo([
        payment('p1', daysAgo(120), 100000), // ₹1,000 advance
        charge('c1', daysAgo(100), 60000), // later ₹600 charge
      ], asOf: _today);

      expect(aging.openLots, isEmpty);
      expect(aging.overduePaise(30), 0);
      expect(aging.outstandingPaise, -40000);
    });

    test('overdue counts only charges older than the threshold', () {
      final aging = allocateFifo([
        charge('old', daysAgo(95), 100000),
        charge('new', daysAgo(5), 200000),
      ], asOf: _today);

      expect(aging.overduePaise(30), 100000,
          reason: 'only the 95-day-old charge is past 30 days');
      expect(aging.overduePaise(90), 100000);
      expect(aging.overduePaise(120), 0);
    });

    test('oldest open age drives the "chase this first" ordering', () {
      final aging = allocateFifo([
        charge('c1', daysAgo(45), 10000),
        charge('c2', daysAgo(200), 10000),
      ], asOf: _today);

      expect(aging.oldestOpenAgeDays, 200);
      expect(CustomerAging.empty.oldestOpenAgeDays, 0);
    });
  });

  group('Reconciliation', () {
    test('buckets minus unapplied credit equals the ledger balance', () {
      final cases = <List<LedgerFact>>[
        [charge('a', daysAgo(10), 12345)],
        [charge('a', daysAgo(100), 50000), payment('p', daysAgo(2), 20000)],
        [charge('a', daysAgo(100), 50000), payment('p', daysAgo(2), 90000)],
        [
          charge('a', daysAgo(95), 33333),
          charge('b', daysAgo(45), 22222),
          charge('c', daysAgo(5), 11111),
          payment('p1', daysAgo(3), 40000),
          payment('p2', daysAgo(1), 7),
        ],
        [payment('p', daysAgo(5), 1)],
      ];

      for (final facts in cases) {
        final aging = allocateFifo(facts, asOf: _today);
        final ledgerSum = facts.fold<int>(0, (a, f) => a + f.amountPaise);

        expect(aging.outstandingPaise, ledgerSum,
            reason: 'outstanding must be the plain ledger sum');
        expect(aging.buckets.outstandingPaise, ledgerSum,
            reason: 'the buckets must reconcile to the ledger, not drift '
                'from it: $facts');
      }
    });

    test('no paise is created or destroyed by allocation', () {
      final facts = [
        charge('a', daysAgo(70), 99999),
        charge('b', daysAgo(40), 1),
        payment('p', daysAgo(1), 50000),
      ];
      final aging = allocateFifo(facts, asOf: _today);

      final openSum =
          aging.openLots.fold<int>(0, (a, l) => a + l.outstandingPaise);
      expect(openSum - aging.buckets.unappliedCreditPaise, 50000);
      expect(aging.buckets.chargedTotalPaise, openSum);
    });

    test('an empty ledger ages to nothing', () {
      final aging = allocateFifo([], asOf: _today);
      expect(aging.outstandingPaise, 0);
      expect(aging.openLots, isEmpty);
      expect(aging.buckets.chargedTotalPaise, 0);
      expect(aging.overduePaise(30), 0);
    });
  });
}

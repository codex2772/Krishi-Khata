import '../../../core/money/money.dart';

/// One ledger row reduced to what ageing needs: when it happened and its signed
/// amount. Deliberately a plain value type with no database types, so the
/// allocation below is a pure function that can be reasoned about and tested on
/// its own.
class LedgerFact {
  const LedgerFact({
    required this.id,
    required this.date,
    required this.amountPaise,
  });

  final String id;

  /// `YYYY-MM-DD`, the business date of the entry.
  final String date;

  /// Signed paise: positive is a charge (debit / opening / positive
  /// adjustment), negative is money received (payment / negative adjustment).
  final int amountPaise;

  bool get isCharge => amountPaise > 0;
}

/// A charge that is still (partly) unpaid after allocation.
class OpenLot {
  const OpenLot({
    required this.entryId,
    required this.date,
    required this.originalPaise,
    required this.outstandingPaise,
    required this.ageDays,
  });

  final String entryId;
  final String date;
  final int originalPaise;

  /// What is left of this charge once payments have been applied.
  final int outstandingPaise;

  /// Days between [date] and the as-of date. Never negative.
  final int ageDays;

  Money get outstanding => Money(outstandingPaise);
}

/// The four buckets a shopkeeper (and a bank) expects, plus any credit that
/// could not be matched to a charge.
///
/// Boundaries are inclusive at the top: exactly 30 days is "0–30", exactly 60 is
/// "31–60", exactly 90 is "61–90". Only strictly more than 90 falls into "90+".
class AgingBuckets {
  const AgingBuckets({
    this.days0to30 = 0,
    this.days31to60 = 0,
    this.days61to90 = 0,
    this.days90plus = 0,
    this.unappliedCreditPaise = 0,
  });

  final int days0to30;
  final int days31to60;
  final int days61to90;
  final int days90plus;

  /// Money received beyond what was owed — an advance. Always >= 0, and never
  /// counted as overdue.
  final int unappliedCreditPaise;

  /// Which bucket an age in days belongs to.
  static int bucketIndexFor(int ageDays) {
    if (ageDays <= 30) return 0;
    if (ageDays <= 60) return 1;
    if (ageDays <= 90) return 2;
    return 3;
  }

  int get chargedTotalPaise => days0to30 + days31to60 + days61to90 + days90plus;

  /// The identity that keeps this honest: buckets minus unapplied credit is the
  /// customer's outstanding balance from the ledger.
  int get outstandingPaise => chargedTotalPaise - unappliedCreditPaise;

  static const empty = AgingBuckets();
}

/// One customer's aged position, derived — nothing here is stored.
class CustomerAging {
  const CustomerAging({
    required this.openLots,
    required this.buckets,
    required this.outstandingPaise,
  });

  /// Unpaid charges, oldest first.
  final List<OpenLot> openLots;
  final AgingBuckets buckets;

  /// Σ signed ledger amounts. Negative means the customer is in credit.
  final int outstandingPaise;

  /// Age of the oldest unpaid charge; 0 when nothing is outstanding.
  int get oldestOpenAgeDays => openLots.isEmpty ? 0 : openLots.first.ageDays;

  /// Amount older than [afterDays]. The threshold is configuration, not a
  /// constant (CLAUDE.md §8) — see `ConfigKeys.overdueAfterDays`.
  int overduePaise(int afterDays) {
    var sum = 0;
    for (final lot in openLots) {
      if (lot.ageDays > afterDays) sum += lot.outstandingPaise;
    }
    // An advance offsets what is overdue: a customer holding credit is not
    // being chased for money.
    final net = sum - buckets.unappliedCreditPaise;
    return net > 0 ? net : 0;
  }

  static const empty = CustomerAging(
    openLots: [],
    buckets: AgingBuckets.empty,
    outstandingPaise: 0,
  );
}

/// Allocate payments to charges **oldest charge first (FIFO)** and age what is
/// left.
///
/// Payments in this app are recorded against the ACCOUNT, not against a chosen
/// invoice — a farmer hands over ₹2,000, they do not say which bill it settles.
/// To age a balance at all, something has to decide which charge that ₹2,000
/// paid off, and this function is that decision, applied consistently: the
/// oldest open charge is settled first, and a payment spills over into the next
/// charge when it more than covers one.
///
/// The allocation is **derived, never stored** (docs/DECISIONS.md §18). Re-run
/// it and you get the same answer from the same ledger, which is what makes the
/// numbers explainable to a shopkeeper: "your ₹2,000 went against the oldest
/// bill first".
///
/// [entries] may be in any order; they are sorted by date then id so the result
/// does not depend on how they arrived. [asOf] is `YYYY-MM-DD`.
CustomerAging allocateFifo(List<LedgerFact> entries, {required String asOf}) {
  if (entries.isEmpty) return CustomerAging.empty;

  final sorted = [...entries]..sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      return byDate != 0 ? byDate : a.id.compareTo(b.id);
    });

  // Charges become lots to be paid down; payments become a pool to apply.
  final lots = <_MutableLot>[];
  var creditPool = 0;
  var outstanding = 0;

  for (final e in sorted) {
    outstanding += e.amountPaise;
    if (e.isCharge) {
      lots.add(_MutableLot(e.id, e.date, e.amountPaise));
    } else if (e.amountPaise < 0) {
      creditPool += -e.amountPaise;
    }
    // A zero-amount entry cannot exist (CHECK constraint), so nothing else.
  }

  // FIFO: walk the lots oldest-first, paying each down until the pool runs out.
  for (final lot in lots) {
    if (creditPool <= 0) break;
    final applied = creditPool < lot.remaining ? creditPool : lot.remaining;
    lot.remaining -= applied;
    creditPool -= applied;
  }

  final asOfDate = DateTime.parse(asOf);
  final open = <OpenLot>[];
  var b0 = 0, b1 = 0, b2 = 0, b3 = 0;

  for (final lot in lots) {
    if (lot.remaining <= 0) continue;
    final age = asOfDate.difference(DateTime.parse(lot.date)).inDays;
    final ageDays = age < 0 ? 0 : age; // a future-dated charge is not aged
    open.add(OpenLot(
      entryId: lot.id,
      date: lot.date,
      originalPaise: lot.original,
      outstandingPaise: lot.remaining,
      ageDays: ageDays,
    ));
    switch (AgingBuckets.bucketIndexFor(ageDays)) {
      case 0:
        b0 += lot.remaining;
      case 1:
        b1 += lot.remaining;
      case 2:
        b2 += lot.remaining;
      default:
        b3 += lot.remaining;
    }
  }

  return CustomerAging(
    openLots: open,
    buckets: AgingBuckets(
      days0to30: b0,
      days31to60: b1,
      days61to90: b2,
      days90plus: b3,
      // Whatever the pool could not be matched to is an advance.
      unappliedCreditPaise: creditPool,
    ),
    outstandingPaise: outstanding,
  );
}

class _MutableLot {
  _MutableLot(this.id, this.date, this.original) : remaining = original;
  final String id;
  final String date;
  final int original;
  int remaining;
}

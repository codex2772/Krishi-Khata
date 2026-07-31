import 'package:drift/drift.dart';

import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../domain/aging.dart';

/// One line of the collections list: a customer, their aged position, and
/// whatever follow-up the shopkeeper last recorded.
class CollectionRow {
  const CollectionRow({
    required this.customer,
    required this.aging,
    required this.overduePaise,
    this.followup,
  });

  final Customer customer;
  final CustomerAging aging;

  /// Outstanding older than the configured threshold, net of any advance.
  final int overduePaise;
  final CustomerFollowup? followup;

  int get outstandingPaise => aging.outstandingPaise;
  int get oldestOpenAgeDays => aging.oldestOpenAgeDays;

  bool get hasPromise => (followup?.promiseDate ?? '').isNotEmpty;

  /// True when a promise-to-pay date has come and gone with money still owed —
  /// the strongest reason to call someone today.
  bool promiseBroken(String today) {
    final p = followup?.promiseDate;
    if (p == null || p.isEmpty) return false;
    return p.compareTo(today) < 0 && overduePaise > 0;
  }
}

/// Aggregate aging across every customer, for the report and the dashboard.
class AgingSummary {
  const AgingSummary({required this.rows, required this.buckets});

  final List<CollectionRow> rows;
  final AgingBuckets buckets;

  int get totalOutstandingPaise =>
      rows.fold(0, (a, r) => a + r.outstandingPaise);

  int get totalOverduePaise => rows.fold(0, (a, r) => a + r.overduePaise);

  /// Customers with something in the 90+ bucket — the dashboard's alarm number.
  int get customersPast90 =>
      rows.where((r) => r.aging.buckets.days90plus > 0).length;

  static const empty = AgingSummary(rows: [], buckets: AgingBuckets.empty);
}

/// Aging, collections and follow-up state.
///
/// Everything aged here is DERIVED from `ledger_entries` on read — the FIFO
/// allocation is recomputed, never stored (docs/DECISIONS.md §18). The only
/// mutable thing this repository writes is `customer_followups`, which is a
/// note about a conversation, not a financial fact.
class CollectionsRepository {
  CollectionsRepository(this._db, {required this.storeId});

  final AppDatabase _db;
  final String storeId;

  /// Aged position for one customer.
  Future<CustomerAging> agingFor(String customerId, {String? asOf}) async {
    final rows = await _db.customSelect(
      'SELECT id, entry_date, amount_paise FROM ledger_entries '
      'WHERE customer_id = ? ORDER BY entry_date, created_at',
      variables: [Variable<String>(customerId)],
      readsFrom: {_db.ledgerEntries},
    ).get();

    return allocateFifo(
      [
        for (final r in rows)
          LedgerFact(
            id: r.read<String>('id'),
            date: r.read<String>('entry_date'),
            amountPaise: r.read<int>('amount_paise'),
          ),
      ],
      asOf: asOf ?? todayDate(),
    );
  }

  /// Every customer, aged, with their follow-up. [overdueAfterDays] is read
  /// from config by the caller — it is a business rule, not a constant.
  Future<AgingSummary> summary({
    required int overdueAfterDays,
    String? asOf,
    bool onlyWithBalance = true,
  }) async {
    final today = asOf ?? todayDate();

    final customers = await (_db.select(_db.customers)
          ..where((c) => c.storeId.equals(storeId) & c.deletedAt.isNull()))
        .get();

    final entries = await _db.customSelect(
      'SELECT id, customer_id, entry_date, amount_paise FROM ledger_entries '
      'WHERE store_id = ? ORDER BY entry_date, created_at',
      variables: [Variable<String>(storeId)],
      readsFrom: {_db.ledgerEntries},
    ).get();

    final byCustomer = <String, List<LedgerFact>>{};
    for (final r in entries) {
      byCustomer.putIfAbsent(r.read<String>('customer_id'), () => []).add(
            LedgerFact(
              id: r.read<String>('id'),
              date: r.read<String>('entry_date'),
              amountPaise: r.read<int>('amount_paise'),
            ),
          );
    }

    final followups = {
      for (final f in await (_db.select(_db.customerFollowups)
            ..where((f) => f.storeId.equals(storeId) & f.deletedAt.isNull()))
          .get())
        f.customerId: f,
    };

    final rows = <CollectionRow>[];
    var b0 = 0, b1 = 0, b2 = 0, b3 = 0, credit = 0;

    for (final c in customers) {
      final aging = allocateFifo(byCustomer[c.id] ?? const [], asOf: today);
      if (onlyWithBalance && aging.outstandingPaise == 0) continue;

      rows.add(CollectionRow(
        customer: c,
        aging: aging,
        overduePaise: aging.overduePaise(overdueAfterDays),
        followup: followups[c.id],
      ));

      b0 += aging.buckets.days0to30;
      b1 += aging.buckets.days31to60;
      b2 += aging.buckets.days61to90;
      b3 += aging.buckets.days90plus;
      credit += aging.buckets.unappliedCreditPaise;
    }

    return AgingSummary(
      rows: rows,
      buckets: AgingBuckets(
        days0to30: b0,
        days31to60: b1,
        days61to90: b2,
        days90plus: b3,
        unappliedCreditPaise: credit,
      ),
    );
  }

  /// "Call these today": only customers actually overdue, worst first.
  ///
  /// Ordering is deliberate — a broken promise outranks everything, then the
  /// biggest overdue amount, then the oldest debt. Money first, but a farmer who
  /// said they would pay last Tuesday goes to the top regardless.
  Future<List<CollectionRow>> collectionsList({
    required int overdueAfterDays,
    String? asOf,
    String query = '',
  }) async {
    final today = asOf ?? todayDate();
    final all = await summary(overdueAfterDays: overdueAfterDays, asOf: today);

    final term = query.trim().toLowerCase();
    final rows = all.rows.where((r) {
      if (r.overduePaise <= 0) return false;
      if (term.isEmpty) return true;
      final c = r.customer;
      return c.name.toLowerCase().contains(term) ||
          (c.phone ?? '').toLowerCase().contains(term) ||
          (c.village ?? '').toLowerCase().contains(term);
    }).toList();

    rows.sort((a, b) {
      final byPromise = (b.promiseBroken(today) ? 1 : 0)
          .compareTo(a.promiseBroken(today) ? 1 : 0);
      if (byPromise != 0) return byPromise;
      final byAmount = b.overduePaise.compareTo(a.overduePaise);
      if (byAmount != 0) return byAmount;
      return b.oldestOpenAgeDays.compareTo(a.oldestOpenAgeDays);
    });
    return rows;
  }

  // --- Follow-up state (the only mutable thing here) ------------------------

  Future<CustomerFollowup?> followupFor(String customerId) => (_db
          .select(_db.customerFollowups)
        ..where((f) => f.customerId.equals(customerId) & f.deletedAt.isNull()))
      .getSingleOrNull();

  /// Upsert the promise-to-pay + note for a customer. Touches no ledger.
  Future<void> saveFollowup({
    required String customerId,
    String? promiseDate,
    String? note,
  }) async {
    final existing = await followupFor(customerId);
    final now = nowIso();

    if (existing == null) {
      await _db.into(_db.customerFollowups).insert(
            CustomerFollowupsCompanion.insert(
              id: Ids.newId(),
              storeId: storeId,
              customerId: customerId,
              createdAt: now,
              updatedAt: now,
              promiseDate: Value(_blankToNull(promiseDate)),
              note: Value(_blankToNull(note)),
            ),
          );
    } else {
      await (_db.update(_db.customerFollowups)
            ..where((f) => f.id.equals(existing.id)))
          .write(CustomerFollowupsCompanion(
        promiseDate: Value(_blankToNull(promiseDate)),
        note: Value(_blankToNull(note)),
        updatedAt: Value(now),
      ));
    }
  }

  /// Clear a follow-up once the money is in (soft-delete — CLAUDE.md §6).
  Future<void> clearFollowup(String customerId) async {
    final existing = await followupFor(customerId);
    if (existing == null) return;
    await (_db.update(_db.customerFollowups)
          ..where((f) => f.id.equals(existing.id)))
        .write(CustomerFollowupsCompanion(deletedAt: Value(nowIso())));
  }

  static String? _blankToNull(String? v) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? null : t;
  }
}

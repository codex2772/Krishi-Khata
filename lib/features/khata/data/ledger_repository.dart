import 'package:drift/drift.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../../billing/domain/billing.dart';

/// A statement line: one immutable [LedgerEntry] plus the running balance after
/// it. The running balance is COMPUTED by accumulating `amount_paise` in
/// chronological order — never stored (CLAUDE.md §4).
class StatementRow {
  final LedgerEntry entry;
  final int runningBalancePaise;
  const StatementRow({required this.entry, required this.runningBalancePaise});
}

/// One farmer's opening udhaar for bulk onboarding: a brand-new customer plus
/// their existing balance, recorded together as a `customers` row and an
/// `opening` ledger entry.
class OpeningBalanceDraft {
  final String name;
  final String? phone;
  final String? village;
  final int amountPaise; // > 0 (what the farmer already owes)
  const OpeningBalanceDraft({
    required this.name,
    this.phone,
    this.village,
    required this.amountPaise,
  });
}

/// Append-only access to `ledger_entries` (CLAUDE.md §4). Every write here is an
/// INSERT of a new event; corrections are reversing/adjustment entries, never
/// edits or deletes of existing rows. Balances are always derived by SUM.
class LedgerRepository {
  LedgerRepository(
    this._db, {
    required this.storeId,
    this.actor = const SingleUserActor(),
  });

  final AppDatabase _db;
  final String storeId;

  /// Who is writing. Each entry KIND is gated separately, mirroring the
  /// server's `ledger_entry_perm(type)`: an opening balance and a reversal are
  /// different acts of trust, and a role can hold one without the other.
  final Actor actor;

  /// Live statement for a customer: every ledger entry oldest-first with its
  /// running balance, so it reads like a paper bahi-khata down the page and ends
  /// at the current outstanding.
  Stream<List<StatementRow>> watchStatement(String customerId) {
    final q = _db.select(_db.ledgerEntries)
      ..where((t) => t.customerId.equals(customerId))
      ..orderBy([
        (t) => OrderingTerm(expression: t.entryDate),
        (t) => OrderingTerm(expression: t.createdAt),
      ]);
    return q.watch().map((entries) {
      var running = 0;
      return [
        for (final e in entries)
          StatementRow(
            entry: e,
            runningBalancePaise: running += e.amountPaise,
          ),
      ];
    });
  }

  /// Bulk opening balances (mid-season onboarding). Each draft creates a new
  /// customer and one `opening` ledger entry (positive, per the CHECK
  /// constraint), all in one transaction so onboarding can't half-apply.
  /// Returns the created customer ids in input order.
  Future<List<String>> recordOpeningBalances(
      List<OpeningBalanceDraft> drafts) async {
    requirePermission(actor, Perm.khataOpening);
    requirePermission(actor, Perm.customerManage);
    for (final d in drafts) {
      if (d.amountPaise <= 0) {
        throw ArgumentError('Opening balance must be > 0 for "${d.name}".');
      }
    }
    return _db.transaction<List<String>>(() async {
      final now = nowIso();
      final date = todayDate();
      final ids = <String>[];
      for (final d in drafts) {
        final customerId = Ids.newId();
        await _db.into(_db.customers).insert(CustomersCompanion.insert(
              id: customerId,
              storeId: storeId,
              name: d.name.trim(),
              createdAt: now,
              updatedAt: now,
              phone: Value(d.phone),
              village: Value(d.village),
            ));
        await _append(
          customerId: customerId,
          type: LedgerEntryType.opening,
          amountPaise: d.amountPaise, // positive
          sourceType: LedgerSource.opening,
          date: date,
          note: 'opening balance',
        );
        ids.add(customerId);
      }
      return ids;
    });
  }

  /// Record an opening balance against an EXISTING customer.
  Future<void> recordOpeningFor({
    required String customerId,
    required int amountPaise,
    String? date,
    String? note,
  }) {
    requirePermission(actor, Perm.khataOpening);
    if (amountPaise <= 0) {
      throw ArgumentError('Opening balance must be > 0.');
    }
    return _append(
      customerId: customerId,
      type: LedgerEntryType.opening,
      amountPaise: amountPaise,
      sourceType: LedgerSource.opening,
      date: date ?? todayDate(),
      note: note,
    );
  }

  /// A manual correction as a new `adjustment` entry (signed, non-zero). Positive
  /// increases what the customer owes, negative decreases it.
  Future<void> recordAdjustment({
    required String customerId,
    required int amountPaise,
    String? note,
    String? date,
  }) {
    requirePermission(actor, Perm.ledgerReverse);
    if (amountPaise == 0) {
      throw ArgumentError('An adjustment cannot be zero.');
    }
    return _append(
      customerId: customerId,
      type: LedgerEntryType.adjustment,
      amountPaise: amountPaise,
      sourceType: LedgerSource.manual,
      date: date ?? todayDate(),
      note: note,
    );
  }

  /// Reverse a mistaken entry by APPENDING an opposite-signed `adjustment` — the
  /// original row is never touched (CLAUDE.md §4). Points `source_id` at the
  /// reversed entry so the correction is traceable.
  Future<void> recordReversal(LedgerEntry original, {String? note}) {
    requirePermission(actor, Perm.ledgerReverse);
    return _append(
      customerId: original.customerId,
      type: LedgerEntryType.adjustment,
      amountPaise: -original.amountPaise, // cancels the original
      sourceType: LedgerSource.manual,
      sourceId: original.id,
      date: todayDate(),
      note: note ?? 'reversal',
    );
  }

  Future<void> _append({
    required String customerId,
    required String type,
    required int amountPaise,
    required String sourceType,
    String? sourceId,
    required String date,
    String? note,
  }) {
    return _db.into(_db.ledgerEntries).insert(LedgerEntriesCompanion.insert(
          id: Ids.newId(),
          storeId: storeId,
          customerId: customerId,
          entryDate: date,
          type: type,
          amountPaise: amountPaise,
          sourceType: sourceType,
          createdAt: nowIso(),
          sourceId: Value(sourceId),
          note: Value(note),
          staffId: Value(actor.staffId),
        ));
  }
}

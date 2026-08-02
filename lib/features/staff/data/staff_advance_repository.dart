import 'package:drift/drift.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../domain/staff_advance.dart';

/// One advance-statement line: an immutable entry plus the running balance after
/// it. The running balance is COMPUTED by accumulating in chronological order —
/// never stored (CLAUDE.md §4).
class StaffAdvanceRow {
  const StaffAdvanceRow({
    required this.entry,
    required this.runningBalancePaise,
  });

  final StaffAdvanceEntry entry;
  final int runningBalancePaise;
}

/// One employee with their DERIVED advance balance, for the list screen.
class StaffAdvanceBalance {
  const StaffAdvanceBalance({required this.staff, required this.balancePaise});

  final StaffData staff;
  final int balancePaise;
}

/// Append-only access to `staff_advance_entries` — the fourth ledger.
///
/// Identical discipline to the other three, pointed at employees: every write is
/// an INSERT, corrections are reversing entries, balances are derived by SUM,
/// amounts are integer paise. The repository never touches any other ledger's
/// table, which is what makes "an advance cannot leak into khata" true by
/// construction rather than by care (docs/DECISIONS.md §17, §25).
///
/// **Advances only** — attendance, leave, salary structures, payslips and
/// statutory deductions are out of scope and must not be added here.
class StaffAdvanceRepository {
  StaffAdvanceRepository(
    this._db, {
    required this.storeId,
    this.actor = const SingleUserActor(),
  });

  final AppDatabase _db;
  final String storeId;

  /// Who is handing the money over. Gated on `staff_advance.manage`, which only
  /// the owner holds by default — a biller must not be able to write themselves
  /// an advance.
  final Actor actor;

  /// Live statement for one employee, oldest first, so it reads down the page
  /// and ends at what they currently owe.
  Stream<List<StaffAdvanceRow>> watchStatement(String staffId) {
    final q = _db.select(_db.staffAdvanceEntries)
      ..where((t) => t.staffId.equals(staffId))
      ..orderBy([
        (t) => OrderingTerm(expression: t.entryDate),
        (t) => OrderingTerm(expression: t.createdAt),
      ]);
    return q.watch().map((entries) {
      var running = 0;
      return [
        for (final e in entries)
          StaffAdvanceRow(
            entry: e,
            runningBalancePaise: running += e.amountPaise,
          ),
      ];
    });
  }

  /// Every active employee with their derived balance, biggest advance first.
  ///
  /// A left join, so somebody who has never taken an advance still appears at
  /// zero — the shopkeeper needs the whole list to hand an advance FROM, not
  /// only the people already carrying one.
  Stream<List<StaffAdvanceBalance>> watchBalances() {
    final balance = _db.staffAdvanceEntries.amountPaise.sum();
    final q = _db.select(_db.staff).join([
      leftOuterJoin(
        _db.staffAdvanceEntries,
        _db.staffAdvanceEntries.staffId.equalsExp(_db.staff.id),
      ),
    ])
      ..where(_db.staff.storeId.equals(storeId) & _db.staff.deletedAt.isNull())
      ..addColumns([balance])
      ..groupBy([_db.staff.id])
      ..orderBy([
        OrderingTerm(expression: balance, mode: OrderingMode.desc),
        OrderingTerm(expression: _db.staff.name),
      ]);

    return q.watch().map((rows) => rows
        .map((r) => StaffAdvanceBalance(
              staff: r.readTable(_db.staff),
              balancePaise: r.read(balance) ?? 0,
            ))
        .toList());
  }

  /// Give an advance: money out of the till, into the employee's hand.
  /// Positive — it increases what they owe.
  Future<void> recordAdvance({
    required String staffId,
    required int amountPaise,
    String? note,
    String? date,
  }) {
    requirePermission(actor, Perm.staffAdvanceManage);
    if (amountPaise <= 0) {
      throw ArgumentError('An advance must be greater than zero.');
    }
    return _append(
      staffId: staffId,
      type: StaffAdvanceType.advance,
      amountPaise: amountPaise,
      sourceType: StaffAdvanceSource.manual,
      date: date ?? todayDate(),
      note: note,
    );
  }

  /// Money coming back — repaid in cash, or deducted from wages. Stored negative
  /// so the balance stays a single clean sum, exactly as a khata payment is.
  Future<void> recordRepayment({
    required String staffId,
    required int amountPaise,
    String? note,
    String? date,
  }) {
    requirePermission(actor, Perm.staffAdvanceManage);
    if (amountPaise <= 0) {
      throw ArgumentError('A repayment must be greater than zero.');
    }
    return _append(
      staffId: staffId,
      type: StaffAdvanceType.repayment,
      amountPaise: -amountPaise,
      sourceType: StaffAdvanceSource.manual,
      date: date ?? todayDate(),
      note: note,
    );
  }

  /// An advance already outstanding when the shop started using the app.
  Future<void> recordOpeningFor({
    required String staffId,
    required int amountPaise,
    String? note,
    String? date,
  }) {
    requirePermission(actor, Perm.staffAdvanceManage);
    if (amountPaise <= 0) {
      throw ArgumentError('An opening advance must be > 0.');
    }
    return _append(
      staffId: staffId,
      type: StaffAdvanceType.opening,
      amountPaise: amountPaise,
      sourceType: StaffAdvanceSource.opening,
      date: date ?? todayDate(),
      note: note,
    );
  }

  /// Manual correction as a new `adjustment` (signed, non-zero).
  Future<void> recordAdjustment({
    required String staffId,
    required int amountPaise,
    String? note,
    String? date,
  }) {
    requirePermission(actor, Perm.ledgerReverse);
    if (amountPaise == 0) {
      throw ArgumentError('An adjustment cannot be zero.');
    }
    return _append(
      staffId: staffId,
      type: StaffAdvanceType.adjustment,
      amountPaise: amountPaise,
      sourceType: StaffAdvanceSource.manual,
      date: date ?? todayDate(),
      note: note,
    );
  }

  /// Reverse a mistaken entry by APPENDING an opposite-signed `adjustment`. The
  /// original row is never touched; `source_id` points at what was reversed so
  /// the correction is traceable (CLAUDE.md §4).
  Future<void> recordReversal(StaffAdvanceEntry original, {String? note}) {
    requirePermission(actor, Perm.ledgerReverse);
    return _append(
      staffId: original.staffId,
      type: StaffAdvanceType.adjustment,
      amountPaise: -original.amountPaise,
      sourceType: StaffAdvanceSource.manual,
      sourceId: original.id,
      date: todayDate(),
      note: note ?? 'reversal',
    );
  }

  /// The single INSERT path for this ledger.
  Future<void> _append({
    required String staffId,
    required String type,
    required int amountPaise,
    required String sourceType,
    String? sourceId,
    required String date,
    String? note,
  }) {
    return _db
        .into(_db.staffAdvanceEntries)
        .insert(StaffAdvanceEntriesCompanion.insert(
          id: Ids.newId(),
          storeId: storeId,
          staffId: staffId,
          entryDate: date,
          type: type,
          amountPaise: amountPaise,
          sourceType: sourceType,
          createdAt: nowIso(),
          sourceId: Value(sourceId),
          note: Value(note),
          // Two names on every row: who received it (staffId) and who handed it
          // over (this). A ledger that records only one answers half the
          // question a shopkeeper asks it.
          recordedByStaffId: Value(actor.staffId),
        ));
  }
}

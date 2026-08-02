import 'package:drift/drift.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../domain/supplier_ledger.dart';

/// One payables statement line: an immutable entry plus the running balance
/// after it. Running balance is COMPUTED by accumulating in chronological
/// order — never stored (CLAUDE.md §4).
class SupplierStatementRow {
  final SupplierLedgerEntry entry;
  final int runningBalancePaise;

  const SupplierStatementRow({
    required this.entry,
    required this.runningBalancePaise,
  });
}

/// Append-only access to `supplier_ledger_entries`.
///
/// Same contract as `LedgerRepository`, pointed the other way: every write is an
/// INSERT, corrections are reversing entries, balances are derived by SUM. The
/// two repositories never touch each other's table — see docs/DECISIONS.md §17.
class SupplierLedgerRepository {
  SupplierLedgerRepository(
    this._db, {
    required this.storeId,
    this.actor = const SingleUserActor(),
  });

  final AppDatabase _db;
  final String storeId;

  /// Who is writing. Mirrors the server's `supplier_ledger_perm(type)`.
  final Actor actor;

  /// Live statement for a supplier, oldest first, so it reads like a paper
  /// bahi-khata down the page and ends at what the shop currently owes.
  Stream<List<SupplierStatementRow>> watchStatement(String supplierId) {
    final q = _db.select(_db.supplierLedgerEntries)
      ..where((t) => t.supplierId.equals(supplierId))
      ..orderBy([
        (t) => OrderingTerm(expression: t.entryDate),
        (t) => OrderingTerm(expression: t.createdAt),
      ]);
    return q.watch().map((entries) {
      var running = 0;
      return [
        for (final e in entries)
          SupplierStatementRow(
            entry: e,
            runningBalancePaise: running += e.amountPaise,
          ),
      ];
    });
  }

  /// A payable carried in at onboarding (positive, per the CHECK constraint).
  Future<void> recordOpeningFor({
    required String supplierId,
    required int amountPaise,
    String? date,
    String? note,
  }) {
    requirePermission(actor, Perm.supplierPay);
    if (amountPaise <= 0) {
      throw ArgumentError('An opening payable must be > 0.');
    }
    return append(
      supplierId: supplierId,
      type: SupplierLedgerType.opening,
      amountPaise: amountPaise,
      sourceType: SupplierLedgerSource.opening,
      date: date ?? todayDate(),
      note: note,
    );
  }

  /// Manual correction as a new `adjustment` (signed, non-zero). Positive
  /// increases what the shop owes, negative decreases it.
  Future<void> recordAdjustment({
    required String supplierId,
    required int amountPaise,
    String? note,
    String? date,
  }) {
    requirePermission(actor, Perm.ledgerReverse);
    if (amountPaise == 0) {
      throw ArgumentError('An adjustment cannot be zero.');
    }
    return append(
      supplierId: supplierId,
      type: SupplierLedgerType.adjustment,
      amountPaise: amountPaise,
      sourceType: SupplierLedgerSource.manual,
      date: date ?? todayDate(),
      note: note,
    );
  }

  /// Reverse a mistaken entry by APPENDING an opposite-signed `adjustment`. The
  /// original row is never touched; `source_id` points at what was reversed so
  /// the correction is traceable.
  Future<void> recordReversal(SupplierLedgerEntry original, {String? note}) {
    requirePermission(actor, Perm.ledgerReverse);
    return append(
      supplierId: original.supplierId,
      type: SupplierLedgerType.adjustment,
      amountPaise: -original.amountPaise,
      sourceType: SupplierLedgerSource.manual,
      sourceId: original.id,
      date: todayDate(),
      note: note ?? 'reversal',
    );
  }

  /// The single INSERT path for this ledger. Public so the stock-in flow can
  /// append a purchase debit inside its own transaction.
  Future<void> append({
    required String supplierId,
    required String type,
    required int amountPaise,
    required String sourceType,
    String? sourceId,
    required String date,
    String? note,
  }) {
    return _db
        .into(_db.supplierLedgerEntries)
        .insert(SupplierLedgerEntriesCompanion.insert(
          id: Ids.newId(),
          storeId: storeId,
          supplierId: supplierId,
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

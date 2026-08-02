import 'dart:io';

import 'package:drift/drift.dart';

import '../../../core/config/config_keys.dart';
import '../../../core/config/config_service.dart';
import '../../../core/platform/export_folder.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../../reports/data/csv.dart';

/// Why a backup attempt ended the way it did.
enum BackupOutcome { ok, noFolder, failed }

class BackupResult {
  const BackupResult(this.outcome,
      {this.dbPath, this.files = const [], this.detail});

  final BackupOutcome outcome;

  /// Path of the SQLite snapshot, when one was written.
  final String? dbPath;

  /// Every file written by this run.
  final List<String> files;
  final String? detail;

  bool get ok => outcome == BackupOutcome.ok;
}

/// Local-first backup. **No cloud, no sign-in, no account required.**
///
/// This closes the hole documented in docs/DECISIONS.md §9: a shop that taps
/// "Continue offline" syncs nothing, so without this its entire ledger lives on
/// one laptop's disk. Sync is a nice-to-have; this is the actual safety net.
///
/// Two artefacts per run, deliberately:
///   * a **SQLite snapshot** via `VACUUM INTO` — a transactionally consistent
///     single-file copy taken while the app is running. A plain file copy of a
///     live SQLite database can catch a half-written WAL and restore to a
///     corrupt state; `VACUUM INTO` cannot.
///   * **CSV of ALL FOUR append-only ledgers** — because a backup you can only
///     read with the app that wrote it is a weak backup. `ledger_entries`,
///     `supplier_ledger_entries`, `staff_advance_entries` and `stock_movements`
///     are the irreplaceable data (CLAUDE.md §4); everything else is derivable
///     or re-enterable.
///
/// Every ledger CSV carries `staff_id` too. Attribution is part of what makes a
/// row worth keeping — a restored ledger that has forgotten who took the money
/// has lost something the shopkeeper cannot reconstruct.
class BackupService {
  BackupService(
    this._db, {
    required this.config,
    required this.storeId,
    required this.folder,
  });

  final AppDatabase _db;
  final ConfigService config;
  final String storeId;
  final ExportFolder folder;

  /// Where backups go. Null when nothing is configured and no platform default
  /// is available (the state a widget test runs in).
  Future<Directory?> resolveFolder() => folder.resolve();

  /// ISO-8601 timestamp of the last successful backup, or null if never.
  Future<String?> lastBackupAt() async {
    final v = (await config.getString(ConfigKeys.lastBackupAt) ?? '').trim();
    return v.isEmpty ? null : v;
  }

  /// Whether a backup should run automatically when the app closes.
  Future<bool> get runsOnExit async =>
      (await config.getString(ConfigKeys.backupOnExit) ?? '1') == '1';

  /// Run a backup now. Safe to call repeatedly; each run is a new timestamped
  /// set of files, so a bad day never overwrites a good backup.
  Future<BackupResult> backupNow() async {
    final Directory dir;
    try {
      final resolved = await folder.ensure();
      if (resolved == null) {
        return const BackupResult(
          BackupOutcome.noFolder,
          detail: 'No backup folder is set.',
        );
      }
      dir = resolved;
    } catch (e) {
      return BackupResult(BackupOutcome.failed, detail: '$e');
    }

    // Unique even for two backups in the same second — VACUUM INTO will not
    // overwrite, and "back up then restore" does exactly that.
    final stamp = ExportFolder.uniqueStamp(dir, 'krishi-khata');
    final written = <String>[];

    try {
      final dbPath = ExportFolder.join(dir, 'krishi-khata-$stamp.db');
      // VACUUM INTO refuses to overwrite, which is the behaviour we want.
      await _db.customStatement('VACUUM INTO ?', [dbPath]);
      written.add(dbPath);

      final ledgerPath = ExportFolder.join(dir, 'ledger-entries-$stamp.csv');
      File(ledgerPath).writeAsStringSync(await exportLedgerEntriesCsv());
      written.add(ledgerPath);

      final supplierPath =
          ExportFolder.join(dir, 'supplier-ledger-entries-$stamp.csv');
      File(supplierPath)
          .writeAsStringSync(await exportSupplierLedgerEntriesCsv());
      written.add(supplierPath);

      final advancePath =
          ExportFolder.join(dir, 'staff-advance-entries-$stamp.csv');
      File(advancePath).writeAsStringSync(await exportStaffAdvanceEntriesCsv());
      written.add(advancePath);

      final stockPath = ExportFolder.join(dir, 'stock-movements-$stamp.csv');
      File(stockPath).writeAsStringSync(await exportStockMovementsCsv());
      written.add(stockPath);

      await config.setString(ConfigKeys.lastBackupAt, nowIso());
      return BackupResult(BackupOutcome.ok, dbPath: dbPath, files: written);
    } catch (e) {
      return BackupResult(BackupOutcome.failed, detail: '$e', files: written);
    }
  }

  /// `ledger_entries` verbatim — the khata backbone, in column order.
  Future<String> exportLedgerEntriesCsv() async {
    final rows = await _db.customSelect(
      'SELECT id, customer_id, entry_date, type, amount_paise, source_type, '
      'source_id, note, staff_id, created_at FROM ledger_entries '
      'WHERE store_id = ? ORDER BY entry_date, created_at',
      variables: [Variable<String>(storeId)],
      readsFrom: {_db.ledgerEntries},
    ).get();

    return Csv.encode([
      const [
        'id',
        'customer_id',
        'entry_date',
        'type',
        'amount_paise',
        'source_type',
        'source_id',
        'note',
        'staff_id',
        'created_at',
      ],
      for (final r in rows)
        [
          r.read<String>('id'),
          r.read<String>('customer_id'),
          r.read<String>('entry_date'),
          r.read<String>('type'),
          '${r.read<int>('amount_paise')}',
          r.read<String>('source_type'),
          r.read<String?>('source_id') ?? '',
          r.read<String?>('note') ?? '',
          r.read<String?>('staff_id') ?? '',
          r.read<String>('created_at'),
        ],
    ]);
  }

  /// `supplier_ledger_entries` verbatim — the payables backbone (the third
  /// append-only ledger, added by migration 0002).
  Future<String> exportSupplierLedgerEntriesCsv() async {
    final rows = await _db.customSelect(
      'SELECT id, supplier_id, entry_date, type, amount_paise, source_type, '
      'source_id, note, staff_id, created_at FROM supplier_ledger_entries '
      'WHERE store_id = ? ORDER BY entry_date, created_at',
      variables: [Variable<String>(storeId)],
      readsFrom: {_db.supplierLedgerEntries},
    ).get();

    return Csv.encode([
      const [
        'id',
        'supplier_id',
        'entry_date',
        'type',
        'amount_paise',
        'source_type',
        'source_id',
        'note',
        'staff_id',
        'created_at',
      ],
      for (final r in rows)
        [
          r.read<String>('id'),
          r.read<String>('supplier_id'),
          r.read<String>('entry_date'),
          r.read<String>('type'),
          '${r.read<int>('amount_paise')}',
          r.read<String>('source_type'),
          r.read<String?>('source_id') ?? '',
          r.read<String?>('note') ?? '',
          r.read<String?>('staff_id') ?? '',
          r.read<String>('created_at'),
        ],
    ]);
  }

  /// `staff_advance_entries` verbatim — the FOURTH append-only ledger
  /// (migration 0006). Advances only: no attendance, leave or payslip data
  /// exists to export, by design.
  Future<String> exportStaffAdvanceEntriesCsv() async {
    final rows = await _db.customSelect(
      'SELECT id, staff_id, entry_date, type, amount_paise, source_type, '
      'source_id, note, recorded_by_staff_id, created_at '
      'FROM staff_advance_entries '
      'WHERE store_id = ? ORDER BY entry_date, created_at',
      variables: [Variable<String>(storeId)],
      readsFrom: {_db.staffAdvanceEntries},
    ).get();

    return Csv.encode([
      const [
        'id',
        'staff_id',
        'entry_date',
        'type',
        'amount_paise',
        'source_type',
        'source_id',
        'note',
        'recorded_by_staff_id',
        'created_at',
      ],
      for (final r in rows)
        [
          r.read<String>('id'),
          r.read<String>('staff_id'),
          r.read<String>('entry_date'),
          r.read<String>('type'),
          '${r.read<int>('amount_paise')}',
          r.read<String>('source_type'),
          r.read<String?>('source_id') ?? '',
          r.read<String?>('note') ?? '',
          r.read<String?>('recorded_by_staff_id') ?? '',
          r.read<String>('created_at'),
        ],
    ]);
  }

  /// `stock_movements` verbatim — the inventory + FCO backbone.
  Future<String> exportStockMovementsCsv() async {
    final rows = await _db.customSelect(
      'SELECT id, product_id, batch_id, movement_date, type, qty_delta_milli, '
      'source_type, source_id, note, reason, staff_id, created_at '
      'FROM stock_movements '
      'WHERE store_id = ? ORDER BY movement_date, created_at',
      variables: [Variable<String>(storeId)],
      readsFrom: {_db.stockMovements},
    ).get();

    return Csv.encode([
      const [
        'id',
        'product_id',
        'batch_id',
        'movement_date',
        'type',
        'qty_delta_milli',
        'source_type',
        'source_id',
        'note',
        'reason',
        'staff_id',
        'created_at',
      ],
      for (final r in rows)
        [
          r.read<String>('id'),
          r.read<String>('product_id'),
          r.read<String?>('batch_id') ?? '',
          r.read<String>('movement_date'),
          r.read<String>('type'),
          '${r.read<int>('qty_delta_milli')}',
          r.read<String>('source_type'),
          r.read<String?>('source_id') ?? '',
          r.read<String?>('note') ?? '',
          r.read<String?>('reason') ?? '',
          r.read<String?>('staff_id') ?? '',
          r.read<String>('created_at'),
        ],
    ]);
  }
}

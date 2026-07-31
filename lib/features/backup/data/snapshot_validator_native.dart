// NATIVE branch of the conditional export in `snapshot_validator.dart`.
//
// Opens the candidate file as a SQLite database in its own right — separate from
// the live connection — so a corrupt or unrelated file is caught while the real
// database is still untouched. This is the whole reason restore is safe: nothing
// is overwritten until this returns [SnapshotVerdict.valid].

import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../domain/restore.dart';

bool canRestoreOnThisPlatform() => true;

/// Tables a Krishi Khata snapshot must contain to be worth restoring. The two
/// append-only ledgers are the irreplaceable ones (CLAUDE.md §4); the rest are
/// here so an unrelated SQLite file cannot pass as a shop's data.
const _requiredTables = {
  'stores',
  'customers',
  'products',
  'product_batches',
  'ledger_entries',
  'stock_movements',
  'sales',
  'payments',
  'settings',
};

/// Open [path] read-only, prove it is a sound SQLite database, and prove it
/// looks like this app's schema. Counts a few rows so the UI can describe the
/// snapshot in plain language before the user commits.
Future<SnapshotValidation> validateSnapshot(String path) async {
  final file = File(path);
  if (!file.existsSync()) {
    return const SnapshotValidation(
      SnapshotVerdict.unreadable,
      detail: 'File not found.',
    );
  }
  // A valid SQLite file starts with a 100-byte header; anything shorter cannot
  // be one, and sqlite3 sometimes reports a 0-byte file as an empty database
  // rather than an error.
  if (file.lengthSync() < 512) {
    return const SnapshotValidation(
      SnapshotVerdict.unreadable,
      detail: 'File is too small to be a database.',
    );
  }

  Database? db;
  try {
    db = sqlite3.open(path, mode: OpenMode.readOnly);

    // Catches truncation and page corruption that opening alone does not.
    final integrity = db.select('PRAGMA integrity_check');
    final verdict = integrity.isEmpty
        ? 'unknown'
        : '${integrity.first.values.first}'.toLowerCase();
    if (verdict != 'ok') {
      return SnapshotValidation(
        SnapshotVerdict.unreadable,
        detail: 'Integrity check failed: $verdict',
      );
    }

    final names = db
        .select("SELECT name FROM sqlite_master WHERE type IN ('table','view')")
        .map((r) => '${r['name']}')
        .toSet();
    final missing = _requiredTables.difference(names);
    if (missing.isNotEmpty) {
      return SnapshotValidation(
        SnapshotVerdict.wrongSchema,
        detail: 'Not a Krishi Khata backup (missing: ${missing.join(', ')}).',
      );
    }

    int count(String table) =>
        db!.select('SELECT COUNT(*) AS n FROM $table').first['n'] as int;

    return SnapshotValidation(
      SnapshotVerdict.valid,
      customerCount: count('customers'),
      ledgerEntryCount: count('ledger_entries'),
      stockMovementCount: count('stock_movements'),
      productCount: count('products'),
    );
  } on SqliteException catch (e) {
    return SnapshotValidation(SnapshotVerdict.unreadable, detail: e.message);
  } catch (e) {
    return SnapshotValidation(SnapshotVerdict.unreadable, detail: '$e');
  } finally {
    db?.close();
  }
}

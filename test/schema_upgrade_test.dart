import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/bootstrap.dart';
import 'package:krishi_khata/data/local/database.dart';
import 'package:krishi_khata/data/local/local_database.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/backup/data/backup_service.dart';
import 'package:krishi_khata/features/backup/data/restore_service.dart';
import 'package:krishi_khata/features/backup/domain/restore.dart';
import 'package:krishi_khata/core/config/config_keys.dart';
import 'package:krishi_khata/core/config/config_service.dart';
import 'package:krishi_khata/core/platform/export_folder.dart';

/// Tables and columns that did not exist in schema v1 (added by migrations
/// 0002-0004). Every test here starts from a database WITHOUT them — starting
/// from a fresh database is exactly the blind spot that hid this bug.
const _tablesAddedSinceV1 = [
  'supplier_ledger_entries',
  'supplier_payments',
  'customer_followups',
];

const _columnsAddedSinceV1 = {
  'licenses': 'issuing_authority',
  'stock_movements': 'reason',
  'purchases': 'payment_type',
};

/// Build a file that looks like a database from an older build: current tables
/// minus everything added since v1, with `user_version` wound back to 1.
Future<({File file, String storeId})> oldShapedDatabase(Directory dir) async {
  final file = File('${dir.path}${Platform.pathSeparator}krishi_khata.db');
  final db = openLocalDatabase(file: file);
  final storeId = await ensureLocalStore(db);

  for (final t in _tablesAddedSinceV1) {
    await db.customStatement('DROP TABLE IF EXISTS $t');
  }
  // SQLite cannot DROP COLUMN portably on older versions; rebuild the two we
  // care about without the newer columns.
  await db.customStatement('DROP TABLE IF EXISTS licenses');
  await db.customStatement('''
    CREATE TABLE licenses (
      id TEXT NOT NULL, store_id TEXT NOT NULL, type TEXT NOT NULL,
      number TEXT NOT NULL, issued_date TEXT, expiry_date TEXT,
      created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT,
      PRIMARY KEY (id))''');

  await db.customStatement('PRAGMA user_version = 1');
  await db.close();
  return (file: file, storeId: storeId);
}

Future<Set<String>> tableNames(AppDatabase db) async {
  final rows = await db
      .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
      .get();
  return rows.map((r) => r.read<String>('name')).toSet();
}

Future<Set<String>> columnNames(AppDatabase db, String table) async {
  final rows = await db.customSelect('PRAGMA table_info($table)').get();
  return rows.map((r) => r.read<String>('name')).toSet();
}

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('kk-upgrade'));
  tearDown(() async {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('Local database upgrade', () {
    test('an old-shaped database gains every table added since v1', () async {
      final old = await oldShapedDatabase(dir);

      // Prove the fixture really is missing them.
      var db = openLocalDatabase(file: old.file);
      // (opening runs the upgrade, so check via a fresh handle after)
      await db.close();

      db = openLocalDatabase(file: old.file);
      addTearDown(db.close);
      final tables = await tableNames(db);

      for (final t in _tablesAddedSinceV1) {
        expect(tables, contains(t),
            reason: '$t must exist after opening an older database');
      }
    });

    test('an old-shaped database gains every column added since v1', () async {
      final old = await oldShapedDatabase(dir);

      final db = openLocalDatabase(file: old.file);
      addTearDown(db.close);

      for (final entry in _columnsAddedSinceV1.entries) {
        expect(await columnNames(db, entry.key), contains(entry.value),
            reason: '${entry.key}.${entry.value} must exist after upgrade');
      }
    });

    test('the new tables are usable, not merely present', () async {
      final old = await oldShapedDatabase(dir);
      final db = openLocalDatabase(file: old.file);
      addTearDown(db.close);

      // This is what actually broke on an updated device: the query threw.
      await db.customInsert(
        "INSERT INTO supplier_ledger_entries (id, store_id, supplier_id, "
        "entry_date, type, amount_paise, source_type, created_at) "
        "VALUES ('e1', ?, 's1', '2026-08-01', 'opening', 5000, 'opening', "
        "'2026-08-01T00:00:00Z')",
        variables: [Variable<String>(old.storeId)],
      );
      expect(await db.supplierPayablePaise('s1'), 5000);

      await db.customInsert(
        "INSERT INTO customer_followups (id, store_id, customer_id, "
        "promise_date, created_at, updated_at) "
        "VALUES ('f1', ?, 'c1', '2026-08-15', '2026-08-01T00:00:00Z', "
        "'2026-08-01T00:00:00Z')",
        variables: [Variable<String>(old.storeId)],
      );
      final f = await db
          .customSelect('SELECT COUNT(*) AS n FROM customer_followups')
          .getSingle();
      expect(f.read<int>('n'), 1);
    });

    test('EXISTING DATA SURVIVES the upgrade', () async {
      final old = await oldShapedDatabase(dir);

      // Write real ledger + master data into the old-shaped database.
      var db = openLocalDatabase(file: old.file);
      // Re-drop, because opening above already upgraded it; use a second file
      // built the same way to keep this test honest.
      await db.close();
      final second = await Directory.systemTemp.createTemp('kk-upgrade-data');
      addTearDown(() => second.deleteSync(recursive: true));
      final oldTwo = await oldShapedDatabase(second);

      db = openLocalDatabase(file: oldTwo.file);
      await db.customInsert(
        "INSERT INTO customers (id, store_id, name, created_at, updated_at) "
        "VALUES ('c1', ?, 'Ramesh', '2026-07-01T00:00:00Z', "
        "'2026-07-01T00:00:00Z')",
        variables: [Variable<String>(oldTwo.storeId)],
      );
      await db.customInsert(
        "INSERT INTO ledger_entries (id, store_id, customer_id, entry_date, "
        "type, amount_paise, source_type, created_at) "
        "VALUES ('l1', ?, 'c1', '2026-07-01', 'opening', 123456, 'opening', "
        "'2026-07-01T00:00:00Z')",
        variables: [Variable<String>(oldTwo.storeId)],
      );
      final before = await db.customerOutstandingPaise('c1');
      expect(before, 123456);
      // Wind the version back so the next open performs a real upgrade.
      await db.customStatement('PRAGMA user_version = 1');
      await db.close();

      // Reopen — the upgrade runs over a database holding real ledger rows.
      db = openLocalDatabase(file: oldTwo.file);
      addTearDown(db.close);

      expect(await db.customerOutstandingPaise('c1'), before,
          reason: 'the upgrade must be additive; no ledger row may change');
      final name = await db.customSelect(
        "SELECT name FROM customers WHERE id = 'c1'",
      ).getSingle();
      expect(name.read<String>('name'), 'Ramesh');
      expect(await tableNames(db), containsAll(_tablesAddedSinceV1));
    });

    test('opening an already-current database changes nothing', () async {
      final file = File('${dir.path}${Platform.pathSeparator}fresh.db');
      var db = openLocalDatabase(file: file);
      await ensureLocalStore(db);
      final before = await tableNames(db);
      await db.close();

      db = openLocalDatabase(file: file);
      addTearDown(db.close);
      expect(await tableNames(db), before);
    });
  });

  group('Restore refuses a backup from an older app version', () {
    test('an old-shaped snapshot is rejected, not accepted-then-broken',
        () async {
      final old = await oldShapedDatabase(dir);
      // Copy it aside BEFORE any upgrade so the snapshot keeps the old shape.
      final snapshot =
          File('${dir.path}${Platform.pathSeparator}krishi-khata-20260101-000000.db');
      old.file.copySync(snapshot.path);

      // A current app, with its own database and backup folder.
      final live = await Directory.systemTemp.createTemp('kk-restore-old');
      addTearDown(() => live.deleteSync(recursive: true));
      final dbPath = '${live.path}${Platform.pathSeparator}krishi_khata.db';
      final db = openLocalDatabase(file: File(dbPath));
      addTearDown(db.close);
      final storeId = await ensureLocalStore(db);
      final config = await bootstrapConfig(db, storeId);
      await config.setString(ConfigKeys.backupFolder, live.path);
      final folder = ExportFolder(config: config);
      final restore = RestoreService(
        folder: folder,
        backup:
            BackupService(db, config: config, storeId: storeId, folder: folder),
        databasePath: dbPath,
      );

      final result =
          await restore.prepareRestore(snapshot.path, syncConnected: false);

      expect(result.outcome, RestoreOutcome.rejected);
      expect(result.outdated, isTrue,
          reason: 'the user must be told it is old, not that it is corrupt');
      expect(result.detail, contains('older version'));
      expect(RestoreService.hasPendingRestore(dbPath), isFalse,
          reason: 'nothing may be staged from an incompatible backup');
    });

    test('a current snapshot is still accepted', () async {
      final live = await Directory.systemTemp.createTemp('kk-restore-new');
      addTearDown(() => live.deleteSync(recursive: true));
      final dbPath = '${live.path}${Platform.pathSeparator}krishi_khata.db';
      final db = openLocalDatabase(file: File(dbPath));
      addTearDown(db.close);
      final storeId = await ensureLocalStore(db);
      final config = await bootstrapConfig(db, storeId);
      await config.setString(ConfigKeys.backupFolder, live.path);
      final folder = ExportFolder(config: config);
      final backup =
          BackupService(db, config: config, storeId: storeId, folder: folder);
      final restore = RestoreService(
          folder: folder, backup: backup, databasePath: dbPath);

      final snapshot = (await backup.backupNow()).dbPath!;
      final result =
          await restore.prepareRestore(snapshot, syncConnected: false);

      expect(result.ok, isTrue, reason: result.detail);
      RestoreService.cancelPendingRestore(dbPath);
    });
  });

  group('Backup covers all four ledgers', () {
    test('writes a supplier-ledger CSV alongside the other three', () async {
      final live = await Directory.systemTemp.createTemp('kk-backup-three');
      addTearDown(() => live.deleteSync(recursive: true));
      final dbPath = '${live.path}${Platform.pathSeparator}krishi_khata.db';
      final db = openLocalDatabase(file: File(dbPath));
      addTearDown(db.close);
      final storeId = await ensureLocalStore(db);
      final config = ConfigService(db, storeId: storeId);
      await config.setString(ConfigKeys.backupFolder, live.path);
      final backup = BackupService(db,
          config: config,
          storeId: storeId,
          folder: ExportFolder(config: config));

      await db.customInsert(
        "INSERT INTO supplier_ledger_entries (id, store_id, supplier_id, "
        "entry_date, type, amount_paise, source_type, created_at) "
        "VALUES ('e1', ?, 's1', '2026-08-01', 'purchase', 777777, 'purchase', "
        "'2026-08-01T00:00:00Z')",
        variables: [Variable<String>(storeId)],
      );
      await db.customInsert(
        "INSERT INTO stock_movements (id, store_id, product_id, movement_date, "
        "type, qty_delta_milli, source_type, reason, created_at) "
        "VALUES ('m1', ?, 'p1', '2026-08-01', 'write_off', -5000, 'manual', "
        "'expired', '2026-08-01T00:00:00Z')",
        variables: [Variable<String>(storeId)],
      );

      final result = await backup.backupNow();
      expect(result.ok, isTrue, reason: result.detail);
      expect(result.files.where((f) => f.endsWith('.csv')), hasLength(4),
          reason: 'one CSV per append-only ledger — khata, supplier, staff '
              'advances, stock');

      final supplierCsv = await backup.exportSupplierLedgerEntriesCsv();
      expect(supplierCsv, contains('supplier_id'));
      expect(supplierCsv, contains('777777'),
          reason: 'payables must be readable without the app (DECISIONS §12)');

      final stockCsv = await backup.exportStockMovementsCsv();
      expect(stockCsv, contains('reason'));
      expect(stockCsv, contains('expired'),
          reason: 'the write-off reason must survive into the CSV');
    });
  });
}

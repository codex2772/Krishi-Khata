import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/bootstrap.dart';
import 'package:krishi_khata/core/config/config_keys.dart';
import 'package:krishi_khata/core/config/config_service.dart';
import 'package:krishi_khata/core/platform/export_folder.dart';
import 'package:krishi_khata/data/local/database.dart';
import 'package:krishi_khata/data/local/local_database.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/backup/data/backup_service.dart';
import 'package:krishi_khata/features/backup/data/restore_service.dart';
import 'package:krishi_khata/features/backup/domain/restore.dart';
import 'package:krishi_khata/features/billing/data/batch_repository.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/khata/data/payment_service.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

/// A file-backed shop, because restore is fundamentally about swapping files —
/// an in-memory database cannot exercise it.
class _Shop {
  _Shop(this.dir, this.dbPath, this.db, this.storeId, this.config, this.backup,
      this.restore);

  final Directory dir;
  final String dbPath;
  AppDatabase db;
  final String storeId;
  ConfigService config;
  BackupService backup;
  RestoreService restore;

  ProductRepository get products => ProductRepository(db, storeId: storeId);
  StockService get stock => StockService(db, storeId: storeId);
  CustomerRepository get customers => CustomerRepository(db, storeId: storeId);
  BatchRepository get batches => BatchRepository(db, storeId: storeId);
  PaymentService get payments => PaymentService(db, storeId: storeId);
  BillingService get billing =>
      BillingService(db, storeId: storeId, config: config);

  Future<void> close() => db.close();

  /// Reopen the same file — what the app does after a restart.
  Future<void> reopen() async {
    db = openLocalDatabase(file: File(dbPath));
    config = ConfigService(db, storeId: storeId);
    final folder = ExportFolder(config: config);
    backup =
        BackupService(db, config: config, storeId: storeId, folder: folder);
    restore =
        RestoreService(folder: folder, backup: backup, databasePath: dbPath);
  }
}

Future<_Shop> _newShop() async {
  final dir = await Directory.systemTemp.createTemp('kk-restore');
  final dbPath = '${dir.path}${Platform.pathSeparator}krishi_khata.db';
  final db = openLocalDatabase(file: File(dbPath));
  final storeId = await ensureLocalStore(db);
  final config = await bootstrapConfig(db, storeId);
  await config.setString(
      ConfigKeys.backupFolder, '${dir.path}${Platform.pathSeparator}backups');
  final folder = ExportFolder(config: config);
  final backup =
      BackupService(db, config: config, storeId: storeId, folder: folder);
  return _Shop(
    dir,
    dbPath,
    db,
    storeId,
    config,
    backup,
    RestoreService(folder: folder, backup: backup, databasePath: dbPath),
  );
}

/// The numbers a shopkeeper would notice if a restore got them wrong.
class _Fingerprint {
  const _Fingerprint(
      this.outstanding, this.stock, this.ledgerCount, this.movementCount);

  final int outstanding;
  final int stock;
  final int ledgerCount;
  final int movementCount;

  @override
  bool operator ==(Object other) =>
      other is _Fingerprint &&
      other.outstanding == outstanding &&
      other.stock == stock &&
      other.ledgerCount == ledgerCount &&
      other.movementCount == movementCount;

  @override
  int get hashCode =>
      Object.hash(outstanding, stock, ledgerCount, movementCount);

  @override
  String toString() => 'outstanding=$outstanding stock=$stock '
      'ledger=$ledgerCount movements=$movementCount';
}

Future<int> _count(AppDatabase db, String table) async {
  final row =
      await db.customSelect('SELECT COUNT(*) AS n FROM $table').getSingle();
  return row.read<int>('n');
}

Future<_Fingerprint> _fingerprint(
    AppDatabase db, String customerId, String productId) async {
  return _Fingerprint(
    await db.customerOutstandingPaise(customerId),
    await db.productStockMilli(productId),
    await _count(db, 'ledger_entries'),
    await _count(db, 'stock_movements'),
  );
}

void main() {
  late _Shop shop;

  setUp(() async => shop = await _newShop());
  tearDown(() async {
    await shop.close();
    if (shop.dir.existsSync()) shop.dir.deleteSync(recursive: true);
  });

  /// One customer owing money, one product with stock — both ledgers populated.
  Future<({String customerId, String productId, String batchId})> seed() async {
    final pid = await shop.products.create(const ProductDraft(
      name: 'Urea 45kg',
      category: 'fertilizer',
      gstRateBp: 0,
      unit: 'kg',
      salePricePaise: 60000,
    ));
    await shop.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B-1',
        qtyMilli: 100000,
        purchasePricePaise: 50000,
      ),
    ]);
    final batches = await shop.batches.forProduct(pid);
    final bid = batches.first.batch.id;
    final cid = await shop.customers
        .create(const CustomerDraft(name: 'Ramesh', village: 'Wai'));
    await shop.billing.recordSale(SaleRequest(
      customerId: cid,
      paymentType: PaymentType.credit,
      amountPaidPaise: 0,
      lines: [
        SaleLineInput(
          productId: pid,
          batchId: bid,
          qtyMilli: 2000,
          unitPricePaise: 60000,
          gstRateBp: 0,
        )
      ],
    ));
    return (customerId: cid, productId: pid, batchId: bid);
  }

  group('Round trip', () {
    test('restores khata, stock and both ledgers exactly', () async {
      final s = await seed();
      final before = await _fingerprint(shop.db, s.customerId, s.productId);

      final snapshot = (await shop.backup.backupNow()).dbPath!;

      // Destroy: more debt, more stock sold, a payment — all of which must be
      // gone after restoring the earlier snapshot.
      await shop.billing.recordSale(SaleRequest(
        customerId: s.customerId,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [
          SaleLineInput(
            productId: s.productId,
            batchId: s.batchId,
            qtyMilli: 5000,
            unitPricePaise: 60000,
            gstRateBp: 0,
          )
        ],
      ));
      await shop.payments.recordPayment(
          customerId: s.customerId, amountPaise: 10000, method: 'cash');
      final damaged = await _fingerprint(shop.db, s.customerId, s.productId);
      expect(damaged, isNot(before), reason: 'the mutation must be real');

      final staged =
          await shop.restore.prepareRestore(snapshot, syncConnected: false);
      expect(staged.ok, isTrue, reason: staged.detail);

      // The live database is untouched until the app restarts.
      expect(await _fingerprint(shop.db, s.customerId, s.productId), damaged,
          reason: 'staging must not modify the live database');

      // Restart.
      await shop.close();
      final applied = await RestoreService.applyPendingRestore(shop.dbPath);
      expect(applied.applied, isTrue, reason: applied.detail);
      await shop.reopen();

      expect(await _fingerprint(shop.db, s.customerId, s.productId), before,
          reason: 'restored state must match the moment of backup exactly');
    });

    test('brings back rows deleted after the backup', () async {
      final s = await seed();
      final snapshot = (await shop.backup.backupNow()).dbPath!;

      // Soft-delete the customer (allowed on master tables, CLAUDE.md §6).
      await shop.db.customUpdate(
        'UPDATE customers SET deleted_at = ? WHERE id = ?',
        variables: [
          Variable<String>(DateTime.now().toUtc().toIso8601String()),
          Variable<String>(s.customerId),
        ],
      );

      await shop.restore.prepareRestore(snapshot, syncConnected: false);
      await shop.close();
      await RestoreService.applyPendingRestore(shop.dbPath);
      await shop.reopen();

      final row = await shop.db.customSelect(
        'SELECT deleted_at FROM customers WHERE id = ?',
        variables: [Variable<String>(s.customerId)],
      ).getSingle();
      expect(row.read<String?>('deleted_at'), isNull);
    });

    test('a restored database still refuses ledger mutation', () async {
      await seed();
      final snapshot = (await shop.backup.backupNow()).dbPath!;
      await shop.restore.prepareRestore(snapshot, syncConnected: false);
      await shop.close();
      await RestoreService.applyPendingRestore(shop.dbPath);
      await shop.reopen();

      // Immutability is a property of the app, not of the file — but a restored
      // file must not somehow arrive without it.
      await expectLater(
        shop.db.customUpdate('UPDATE ledger_entries SET amount_paise = 1'),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('Safety', () {
    test('the pre-restore safety copy is actually written', () async {
      final s = await seed();
      final snapshot = (await shop.backup.backupNow()).dbPath!;
      await shop.payments.recordPayment(
          customerId: s.customerId, amountPaise: 5000, method: 'cash');
      final beforeRestore =
          await _fingerprint(shop.db, s.customerId, s.productId);

      final staged =
          await shop.restore.prepareRestore(snapshot, syncConnected: false);
      // Staging takes a full backup of the current data.
      expect(staged.safetyBackupPath, isNotNull);
      expect(File(staged.safetyBackupPath!).existsSync(), isTrue);

      await shop.close();
      final applied = await RestoreService.applyPendingRestore(shop.dbPath);

      // And the swap itself writes a copy of the database as it was.
      expect(applied.preRestoreBackupPath, isNotNull);
      final preRestore = File(applied.preRestoreBackupPath!);
      expect(preRestore.existsSync(), isTrue);

      // That copy is genuinely the pre-restore state — open it and check.
      final rescued = openLocalDatabase(file: preRestore);
      addTearDown(rescued.close);
      expect(
          await _fingerprint(rescued, s.customerId, s.productId), beforeRestore,
          reason: 'a mistaken restore must itself be recoverable');
    });

    test('a truncated snapshot is rejected and nothing is touched', () async {
      final s = await seed();
      final before = await _fingerprint(shop.db, s.customerId, s.productId);
      final snapshot = (await shop.backup.backupNow()).dbPath!;

      // Chop the file in half — a plausible half-written-backup scenario.
      final bytes = File(snapshot).readAsBytesSync();
      File(snapshot).writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));

      final result =
          await shop.restore.prepareRestore(snapshot, syncConnected: false);

      expect(result.outcome, RestoreOutcome.rejected);
      expect(RestoreService.hasPendingRestore(shop.dbPath), isFalse);
      expect(await _fingerprint(shop.db, s.customerId, s.productId), before,
          reason: 'a rejected snapshot must not touch the live database');
    });

    test('a file that is not a database at all is rejected', () async {
      await seed();
      final junk = '${shop.dir.path}${Platform.pathSeparator}notadb.db';
      File(junk).writeAsStringSync('this is not a sqlite file' * 40);

      final result =
          await shop.restore.prepareRestore(junk, syncConnected: false);

      expect(result.outcome, RestoreOutcome.rejected);
      expect(RestoreService.hasPendingRestore(shop.dbPath), isFalse);
    });

    test('a valid SQLite file with the wrong schema is rejected', () async {
      await seed();
      // Built with raw sqlite3, NOT openLocalDatabase — the latter would
      // create this app's whole schema and the file would not be foreign.
      final foreign = '${shop.dir.path}${Platform.pathSeparator}foreign.db';
      final other = raw.sqlite3.open(foreign);
      other.execute('CREATE TABLE unrelated (id TEXT)');
      other.execute("INSERT INTO unrelated VALUES ('x')");
      other.close();

      final result =
          await shop.restore.prepareRestore(foreign, syncConnected: false);

      expect(result.outcome, RestoreOutcome.rejected);
      expect(result.detail, contains('Not a Krishi Khata backup'));
    });

    test('a staged restore that goes bad before restart is discarded safely',
        () async {
      final s = await seed();
      final before = await _fingerprint(shop.db, s.customerId, s.productId);
      final snapshot = (await shop.backup.backupNow()).dbPath!;
      await shop.restore.prepareRestore(snapshot, syncConnected: false);

      // Simulate a disk problem corrupting the staged copy after staging.
      final staged = File(RestoreService.stagedPathFor(shop.dbPath));
      staged.writeAsBytesSync(staged.readAsBytesSync().sublist(0, 300));

      await shop.close();
      final applied = await RestoreService.applyPendingRestore(shop.dbPath);

      expect(applied.applied, isFalse);
      expect(RestoreService.hasPendingRestore(shop.dbPath), isFalse,
          reason: 'the bad staging must be cleared, not retried forever');

      await shop.reopen();
      expect(await _fingerprint(shop.db, s.customerId, s.productId), before,
          reason: 'a failed restore is a no-op, never a partial one');
    });

    test('restore is refused while sync is connected', () async {
      final s = await seed();
      final before = await _fingerprint(shop.db, s.customerId, s.productId);
      final snapshot = (await shop.backup.backupNow()).dbPath!;

      final result =
          await shop.restore.prepareRestore(snapshot, syncConnected: true);

      expect(result.outcome, RestoreOutcome.blockedBySync);
      expect(RestoreService.hasPendingRestore(shop.dbPath), isFalse);
      expect(await _fingerprint(shop.db, s.customerId, s.productId), before);
    });

    test('applying with nothing staged is a no-op', () async {
      await seed();
      final applied = await RestoreService.applyPendingRestore(shop.dbPath);
      expect(applied.applied, isFalse);
      expect(applied.preRestoreBackupPath, isNull);
    });
  });

  group('Choosing a snapshot', () {
    test('lists snapshots newest first, with size and timestamp', () async {
      await seed();
      await shop.backup.backupNow();
      await shop.backup.backupNow();

      final list = await shop.restore.listSnapshots();

      expect(list.length, greaterThanOrEqualTo(2));
      // Newest first, deterministically even when two land in the same second.
      for (var i = 1; i < list.length; i++) {
        final newer = list[i - 1], older = list[i];
        expect(
          newer.takenAt.isAfter(older.takenAt) ||
              (newer.takenAt == older.takenAt &&
                  newer.sequence >= older.sequence),
          isTrue,
          reason: '${newer.fileName} should not sort after ${older.fileName}',
        );
      }
      expect(list.first.sizeBytes, greaterThan(0));
      expect(list.first.sizeLabel, isNotEmpty);
      expect(list.every((s) => s.fileName.endsWith('.db')), isTrue);
    });

    test('pre-restore safety copies are listed too, so an undo is possible',
        () async {
      final s = await seed();
      final snapshot = (await shop.backup.backupNow()).dbPath!;
      await shop.payments.recordPayment(
          customerId: s.customerId, amountPaise: 5000, method: 'cash');
      await shop.restore.prepareRestore(snapshot, syncConnected: false);
      await shop.close();
      await RestoreService.applyPendingRestore(shop.dbPath);
      await shop.reopen();

      final list = await shop.restore.listSnapshots();
      expect(list.any((s) => s.fileName.startsWith('pre-restore-')), isTrue);
    });

    test('inspect describes a snapshot before the user commits', () async {
      await seed();
      final snapshot = (await shop.backup.backupNow()).dbPath!;

      final info = await shop.restore.inspect(snapshot);

      expect(info.ok, isTrue);
      expect(info.customerCount, 1);
      expect(info.productCount, 1);
      expect(info.ledgerEntryCount, greaterThan(0));
      expect(info.stockMovementCount, greaterThan(0));
    });
  });
}

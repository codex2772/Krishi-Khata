import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/config/config_keys.dart';
import 'package:krishi_khata/data/local/local_database.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/backup/data/backup_service.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/reports/data/csv.dart';

import 'support/harness.dart';

void main() {
  late Harness h;
  late Directory tmp;

  setUp(() async {
    h = await newHarness();
    tmp = await Directory.systemTemp.createTemp('kk-backup-test');
    await h.config.setString(ConfigKeys.backupFolder, tmp.path);
  });

  tearDown(() async {
    await h.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// A shop with real data in both append-only ledgers.
  Future<({String customerId, String productId, int outstanding})>
      seed() async {
    final pid = await h.products.create(const ProductDraft(
      name: 'Urea 45kg',
      category: 'fertilizer',
      gstRateBp: 0,
      unit: 'kg',
      salePricePaise: 60000,
    ));
    await h.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B-1',
        qtyMilli: 100000,
        purchasePricePaise: 50000,
      ),
    ]);
    final batches = await h.batches.forProduct(pid);
    final cid = await h.customers.create(
        const CustomerDraft(name: 'Ramesh, S/O Suresh', village: 'Wai'));
    await h.billing.recordSale(SaleRequest(
      customerId: cid,
      paymentType: PaymentType.credit,
      amountPaidPaise: 0,
      lines: [
        SaleLineInput(
          productId: pid,
          batchId: batches.first.batch.id,
          qtyMilli: 2000,
          unitPricePaise: 60000,
          gstRateBp: 0,
        )
      ],
    ));
    return (
      customerId: cid,
      productId: pid,
      outstanding: await h.db.customerOutstandingPaise(cid),
    );
  }

  group('Backup round-trip', () {
    test('the snapshot reopens and still holds both ledgers', () async {
      final s = await seed();

      final result = await h.backup.backupNow();
      expect(result.ok, isTrue, reason: result.detail);
      expect(result.dbPath, isNotNull);
      expect(File(result.dbPath!).existsSync(), isTrue);

      // The real test of a backup: open it as a database and read the data.
      final restored = openLocalDatabase(file: File(result.dbPath!));
      addTearDown(restored.close);

      final ledger = await restored.customSelect(
        'SELECT COUNT(*) AS n, COALESCE(SUM(amount_paise), 0) AS bal '
        'FROM ledger_entries WHERE customer_id = ?',
        variables: [Variable<String>(s.customerId)],
      ).getSingle();
      expect(ledger.read<int>('n'), 1);
      expect(ledger.read<int>('bal'), s.outstanding,
          reason: 'the restored khata balance must match exactly');

      final stock = await restored.customSelect(
        'SELECT COALESCE(SUM(qty_delta_milli), 0) AS qty '
        'FROM stock_movements WHERE product_id = ?',
        variables: [Variable<String>(s.productId)],
      ).getSingle();
      expect(stock.read<int>('qty'), 98000, reason: '100 kg in, 2 kg out');

      final customer = await restored.customSelect(
        'SELECT name FROM customers WHERE id = ?',
        variables: [Variable<String>(s.customerId)],
      ).getSingle();
      expect(customer.read<String>('name'), 'Ramesh, S/O Suresh');
    });

    test('writes a SQLite snapshot plus a CSV per append-only ledger',
        () async {
      await seed();
      final result = await h.backup.backupNow();

      // One snapshot + one CSV for each of the FOUR append-only ledgers
      // (khata, supplier, staff advances, stock).
      expect(result.files, hasLength(5));
      expect(result.files.where((f) => f.endsWith('.db')), hasLength(1));
      expect(result.files.where((f) => f.endsWith('.csv')), hasLength(4));
      for (final f in result.files) {
        expect(File(f).existsSync(), isTrue, reason: f);
      }
    });

    test('the ledger CSV is readable without the app', () async {
      final s = await seed();
      await h.backup.backupNow();

      // Match the khata ledger specifically: 'supplier-ledger-entries-*.csv'
      // also contains 'ledger-entries'.
      final csv = File(tmp
              .listSync()
              .firstWhere((f) => f.uri.pathSegments.last
                  .startsWith('ledger-entries-'))
              .path)
          .readAsStringSync();

      expect(csv, contains('amount_paise'), reason: 'header row');
      expect(csv, contains('${s.outstanding}'));
      expect(csv, contains(s.customerId));
    });

    test('a second backup does not overwrite the first', () async {
      await seed();
      final first = await h.backup.backupNow();
      // Deliberately no delay: the filename stamp only has second resolution,
      // so this is the case that used to fail with "output file already exists".
      final second = await h.backup.backupNow();

      expect(second.ok, isTrue, reason: second.detail);
      expect(second.dbPath, isNot(first.dbPath));
      expect(File(first.dbPath!).existsSync(), isTrue,
          reason: 'a bad day must never clobber a good backup');
    });

    test('records the time so the dashboard can show it', () async {
      expect(await h.backup.lastBackupAt(), isNull);

      await h.backup.backupNow();

      final at = await h.backup.lastBackupAt();
      expect(at, isNotNull);
      expect(DateTime.tryParse(at!), isNotNull);
    });

    test('creates the folder if it does not exist yet', () async {
      final nested = '${tmp.path}${Platform.pathSeparator}nested-a-b';
      await h.config.setString(ConfigKeys.backupFolder, nested);

      final result = await h.backup.backupNow();

      expect(result.ok, isTrue, reason: result.detail);
      expect(Directory(nested).existsSync(), isTrue);
    });

    test('reports noFolder instead of failing silently', () async {
      await h.config.setString(ConfigKeys.backupFolder, '');

      final result = await h.backup.backupNow();

      expect(result.outcome, BackupOutcome.noFolder);
      expect(result.ok, isFalse);
      expect(await h.backup.lastBackupAt(), isNull,
          reason: 'a failed run must not look like a successful one');
    });

    test('works with no cloud, no sign-in and nothing configured but a folder',
        () async {
      // The whole point (docs/DECISIONS.md §9): no Supabase, no PowerSync, no
      // session — the harness has none of them — and the backup still happens.
      await seed();
      expect((await h.backup.backupNow()).ok, isTrue);
    });

    test('runs on exit by default', () async {
      expect(await h.backup.runsOnExit, isTrue);
      await h.config.setString(ConfigKeys.backupOnExit, '0');
      expect(await h.backup.runsOnExit, isFalse);
    });
  });

  group('CSV encoding', () {
    test('quotes commas, quotes and newlines the RFC-4180 way', () {
      expect(Csv.escape('plain'), 'plain');
      expect(Csv.escape('Ramesh, S/O Suresh'), '"Ramesh, S/O Suresh"');
      expect(Csv.escape('say "hi"'), '"say ""hi"""');
      expect(Csv.escape('line1\nline2'), '"line1\nline2"');
    });

    test('a name containing a comma survives a round-trip through a column',
        () async {
      await seed(); // customer name contains a comma
      await h.backup.backupNow();

      // Devanagari and commas are exactly what breaks naive CSV writers.
      final csv = Csv.encode([
        ['name', 'amount'],
        ['Ramesh, S/O Suresh', '1200'],
        ['यूरिया ४५ किग्रा', '450'],
      ]);
      final lines = csv.split('\r\n');
      expect(lines[1], contains('"Ramesh, S/O Suresh"'));
      expect(lines[1].split('","').length, 1,
          reason: 'the quoted comma must not split the field');
      expect(csv.codeUnitAt(0), 0xFEFF, reason: 'BOM for Excel on Windows');
      expect(csv, contains('यूरिया ४५ किग्रा'));
    });
  });
}

// Pins the SYNCED half of docs/DECISIONS.md §22.
//
// The local-Drift path needs an explicit onUpgrade (see test/schema_upgrade_test.dart).
// The synced path does NOT: PowerSync reconciles its own local schema from the
// Dart `Schema` every time it initializes. This test proves that rather than
// assuming it, because the whole §22 decision rests on the difference.
//
// Runs under `dart test` with no backend — opening a PowerSync database is a
// purely local operation.

import 'dart:io';

import 'package:powersync/powersync.dart';
import 'package:test/test.dart';

void main() {
  test('PowerSync adds a newly-declared table to an EXISTING local database',
      () async {
    final dir = Directory.systemTemp.createTempSync('ps-schema-evolution');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/evolution.db';

    // A database created by an older build, whose schema had no `beta`.
    var db = PowerSyncDatabase(
      schema: const Schema([
        Table('alpha', [Column.text('store_id')]),
      ]),
      path: path,
    );
    await db.initialize();
    expect(await _has(db, 'beta'), isFalse);
    await db.execute("INSERT INTO alpha (id, store_id) VALUES ('a1', 's1')");
    await db.close();

    // The app updates and declares one more table — exactly what migrations
    // 0002-0004 did with supplier_ledger_entries, supplier_payments and
    // customer_followups.
    db = PowerSyncDatabase(
      schema: const Schema([
        Table('alpha', [Column.text('store_id')]),
        Table('beta', [Column.text('store_id'), Column.text('note')]),
      ]),
      path: path,
    );
    await db.initialize();
    addTearDown(db.close);

    expect(await _has(db, 'beta'), isTrue,
        reason: 'PowerSync must reconcile its own schema on initialize()');

    // Present is not enough — it has to be usable.
    await db.execute(
        "INSERT INTO beta (id, store_id, note) VALUES ('b1', 's1', 'hi')");
    expect((await db.get('SELECT note FROM beta'))['note'], 'hi');

    // And the pre-existing data is untouched.
    expect((await db.get('SELECT COUNT(*) AS n FROM alpha'))['n'], 1);
  });
}

Future<bool> _has(PowerSyncDatabase db, String name) async {
  final rows = await db
      .getAll("SELECT name FROM sqlite_master WHERE type IN ('table','view')");
  return rows.any((r) => r['name'] == name);
}

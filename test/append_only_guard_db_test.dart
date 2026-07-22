import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/data/local/append_only_guard.dart';
import 'package:krishi_khata/data/local/database.dart';

/// Proves the AppendOnlyGuard actually intercepts statements through a real
/// Drift executor (in-memory SQLite) — not just that the regex classifies text.
/// This is the guarantee that a stray mutation can never reach the PowerSync
/// upload queue (CLAUDE.md §4).
void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory().interceptWith(AppendOnlyGuard()));
  });

  tearDown(() async {
    await db.close();
  });

  test('append-only ledgers reject UPDATE/DELETE at the executor', () async {
    // PowerSync normally owns schema creation; here we create just what we need.
    await db.customStatement(
      'CREATE TABLE ledger_entries ('
      'id TEXT PRIMARY KEY, store_id TEXT, customer_id TEXT, entry_date TEXT, '
      'type TEXT, amount_paise INTEGER, source_type TEXT, source_id TEXT, '
      'note TEXT, created_at TEXT)',
    );
    await db.customStatement(
      'CREATE TABLE customers ('
      'id TEXT PRIMARY KEY, store_id TEXT, name TEXT, deleted_at TEXT)',
    );

    // Appending to a ledger is allowed.
    await db.customInsert(
      "INSERT INTO ledger_entries "
      "(id, store_id, customer_id, entry_date, type, amount_paise, source_type, created_at) "
      "VALUES ('l1','s1','c1','2026-01-01','debit',10000,'sale','2026-01-01')",
    );

    // UPDATE / DELETE on a ledger are refused (StateError from the guard).
    await expectLater(
      db.customUpdate("UPDATE ledger_entries SET note = 'x' WHERE id = 'l1'"),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      db.customUpdate("DELETE FROM ledger_entries WHERE id = 'l1'"),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      db.customStatement("UPDATE ledger_entries SET note = 'y'"),
      throwsA(isA<StateError>()),
    );

    // The refused mutation did NOT apply — the row is untouched.
    final rows = await db
        .customSelect("SELECT note FROM ledger_entries WHERE id = 'l1'")
        .get();
    expect(rows.single.read<String?>('note'), null);

    // A soft-delete UPDATE on a master table is still allowed.
    await db.customInsert(
      "INSERT INTO customers (id, store_id, name) VALUES ('c1','s1','Ram')",
    );
    final affected = await db.customUpdate(
      "UPDATE customers SET deleted_at = '2026-01-01' WHERE id = 'c1'",
    );
    expect(affected, 1);
  });
}

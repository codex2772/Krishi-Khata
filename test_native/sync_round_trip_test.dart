// PURE-DART PowerSync round-trip. Runs under `dart test` — no Flutter binding,
// no platform runner, no Xcode, no Android SDK.
//
// WHAT THIS PROVES (see docs/STATUS.md §2 for the full accounting):
//   * The compiled PowerSync SDK opens a real database: the Rust core extension
//     is loaded into SQLite and `powersync_rs_version()` answers.
//   * Drift wraps that PowerSync-owned connection through
//     `SqliteAsyncDriftConnection`, with the append-only guard installed — the
//     "who owns the connection" handshake from the CLAUDE.md architecture map.
//   * A write made through Drift lands in the local DB, is picked up by
//     PowerSync's CRUD queue, is drained by the app's own `uploadCrudBatch`,
//     and appears in Postgres.
//   * A row inserted directly in Postgres is replicated and delivered down the
//     authenticated `/sync/stream`, scoped to this user's store bucket, and is
//     readable through Drift.
//
// WHAT THIS DOES NOT PROVE:
//   * `sqlite3_flutter_libs` / `powersync_flutter_libs` plugin linking. Under
//     `dart test` the native libraries come from the `sqlite3` and `powersync`
//     packages' own build hooks (Dart native assets). A real Flutter app links
//     them through the platform plugin instead — a different mechanism that
//     still has to be proven by an actual Windows build.
//   * Anything platform or UI: no widgets, no Flutter engine, no window, no
//     path_provider, no app startup path (`main.dart`), no `SupabaseConnector`
//     (that half needs `supabase_flutter`; this test drives the same
//     `uploadCrudBatch` through an HTTP gateway instead).
//
// RUN:
//   tools/local-backend/setup.sh          # brings the stack up, prints creds
//   dart test test_native/sync_round_trip_test.dart \
//     -DSUPABASE_URL=http://localhost:8000 \
//     -DSUPABASE_ANON_KEY=<anon jwt> \
//     -DPOWERSYNC_URL=http://localhost:8080 \
//     -DTEST_EMAIL=pilot@example.com -DTEST_PASSWORD=password123 \
//     -DTEST_STORE_ID=11111111-1111-1111-1111-111111111111
//
// Env vars of the same names work too. With no creds the test SKIPS.

// The prints are the point: this test's job is to produce evidence a human
// reads (docs/STATUS.md §2 quotes its output).
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift_sqlite_async/drift_sqlite_async.dart';
import 'package:http/http.dart' as http;
import 'package:powersync/powersync.dart';
import 'package:test/test.dart';

import 'package:krishi_khata/core/ids/id_generator.dart';
import 'package:krishi_khata/data/local/append_only_guard.dart';
import 'package:krishi_khata/data/local/database.dart';
import 'package:krishi_khata/data/sync/crud_uploader.dart';
import 'package:krishi_khata/data/sync/powersync_schema.dart';

/// Config from `-D` defines, falling back to the environment.
String _cfg(String key) {
  const fromDefine = {
    'SUPABASE_URL': String.fromEnvironment('SUPABASE_URL'),
    'SUPABASE_ANON_KEY': String.fromEnvironment('SUPABASE_ANON_KEY'),
    'POWERSYNC_URL': String.fromEnvironment('POWERSYNC_URL'),
    'TEST_EMAIL': String.fromEnvironment('TEST_EMAIL'),
    'TEST_PASSWORD': String.fromEnvironment('TEST_PASSWORD'),
    'TEST_STORE_ID': String.fromEnvironment('TEST_STORE_ID'),
  };
  final v = fromDefine[key] ?? '';
  return v.isNotEmpty ? v : (Platform.environment[key] ?? '');
}

bool get _canRun => [
      'SUPABASE_URL',
      'SUPABASE_ANON_KEY',
      'POWERSYNC_URL',
      'TEST_EMAIL',
      'TEST_PASSWORD',
      'TEST_STORE_ID',
    ].every((k) => _cfg(k).isNotEmpty);

/// GoTrue password login — the pure-Dart stand-in for `supabase_flutter` auth.
/// Returns the access token PowerSync authenticates the sync stream with.
Future<String> _signIn() async {
  final res = await http.post(
    Uri.parse('${_cfg('SUPABASE_URL')}/auth/v1/token?grant_type=password'),
    headers: {
      'apikey': _cfg('SUPABASE_ANON_KEY'),
      'Content-Type': 'application/json',
    },
    body: jsonEncode({
      'email': _cfg('TEST_EMAIL'),
      'password': _cfg('TEST_PASSWORD'),
    }),
  );
  if (res.statusCode != 200) {
    throw StateError('Sign-in failed ${res.statusCode}: ${res.body}');
  }
  return (jsonDecode(res.body) as Map<String, dynamic>)['access_token']
      as String;
}

/// PostgREST over plain HTTP. The production gateway is Supabase's client; both
/// feed the same [uploadCrudBatch].
class _HttpRestGateway implements RestGateway {
  _HttpRestGateway(
      {required this.baseUrl, required this.token, required this.anonKey});

  final String baseUrl;
  final String token;
  final String anonKey;

  Map<String, String> get _headers => {
        'apikey': anonKey,
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      };

  @override
  Future<void> upsert(String table, Map<String, dynamic> row) async {
    final res = await http.post(
      Uri.parse('$baseUrl/rest/v1/$table'),
      headers: {..._headers, 'Prefer': 'resolution=merge-duplicates'},
      body: jsonEncode(row),
    );
    _check(res);
  }

  @override
  Future<void> update(
      String table, String id, Map<String, dynamic> values) async {
    final res = await http.patch(
      Uri.parse('$baseUrl/rest/v1/$table?id=eq.$id'),
      headers: _headers,
      body: jsonEncode(values),
    );
    _check(res);
  }

  @override
  Future<void> delete(String table, String id) async {
    final res = await http.delete(
      Uri.parse('$baseUrl/rest/v1/$table?id=eq.$id'),
      headers: _headers,
    );
    _check(res);
  }

  /// Mirror the production gateway: map permanent SQLSTATEs to
  /// [FatalUploadException], let everything else surface as transient.
  void _check(http.Response res) {
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    String code = '';
    try {
      code = (jsonDecode(res.body) as Map<String, dynamic>)['code'] as String;
    } catch (_) {/* not a PostgREST error body */}
    if (FatalUploadException.isFatalCode(code)) {
      throw FatalUploadException(code, res.body);
    }
    throw StateError('REST ${res.statusCode}: ${res.body}');
  }

  Future<List<dynamic>> select(String table, String query) async {
    final res = await http.get(
      Uri.parse('$baseUrl/rest/v1/$table?$query'),
      headers: _headers,
    );
    _check(res);
    return jsonDecode(res.body) as List<dynamic>;
  }
}

Future<T> _pollUntil<T>(
  Future<T?> Function() probe, {
  Duration timeout = const Duration(seconds: 30),
  Duration interval = const Duration(milliseconds: 300),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final result = await probe();
    if (result != null) return result;
    await Future<void>.delayed(interval);
  }
  throw StateError('Condition not met within $timeout');
}

void main() {
  group('Drift ⇄ PowerSync ⇄ Postgres', () {
    late Directory tmp;
    late PowerSyncDatabase powerSync;
    late AppDatabase db;
    late _HttpRestGateway gateway;
    late String storeId;

    setUpAll(() async {
      if (!_canRun) return;
      storeId = _cfg('TEST_STORE_ID');
      tmp = Directory.systemTemp.createTempSync('kk-sync-roundtrip');

      final token = await _signIn();
      gateway = _HttpRestGateway(
        baseUrl: _cfg('SUPABASE_URL'),
        token: token,
        anonKey: _cfg('SUPABASE_ANON_KEY'),
      );

      // The app's real PowerSync schema, opened for real.
      powerSync = PowerSyncDatabase(
        schema: schema,
        path: '${tmp.path}/krishi_khata.db',
      );
      await powerSync.initialize();

      // The handshake under test: PowerSync owns the connection, Drift borrows
      // it, and the append-only guard sits on every statement — exactly what
      // PowerSyncService does in production.
      db = AppDatabase(
        SqliteAsyncDriftConnection(powerSync).interceptWith(AppendOnlyGuard()),
      );

      await powerSync.connect(
        connector: _TestConnector(
          endpoint: _cfg('POWERSYNC_URL'),
          token: token,
          gateway: gateway,
        ),
      );
      await powerSync.waitForFirstSync().timeout(const Duration(seconds: 60));
    });

    tearDownAll(() async {
      if (!_canRun) return;
      await powerSync.disconnectAndClear();
      await db.close();
      await powerSync.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('the PowerSync core extension is loaded into SQLite', () async {
      if (!_canRun) {
        markTestSkipped('set SUPABASE_URL/…/TEST_STORE_ID to run');
        return;
      }
      final row = await db
          .customSelect('SELECT powersync_rs_version() AS v')
          .getSingle();
      print('  powersync core extension: ${row.read<String>('v')}');
      expect(row.read<String>('v'), isNotEmpty);
    });

    test('UP: a Drift write reaches Postgres through the CRUD queue', () async {
      if (!_canRun) {
        markTestSkipped('set SUPABASE_URL/…/TEST_STORE_ID to run');
        return;
      }
      final id = Ids.newId();
      final name = 'roundtrip-up-$id';
      final now = DateTime.now().toUtc().toIso8601String();

      // Written through Drift, into PowerSync's local views.
      await db.into(db.customers).insert(CustomersCompanion.insert(
            id: id,
            storeId: storeId,
            name: name,
            createdAt: now,
            updatedAt: now,
          ));

      // Drain the queue with the app's own upload logic.
      await _pollUntil(() async {
        final had = await uploadCrudBatch(powerSync, gateway);
        return had ? true : null;
      });

      final row = await _pollUntil(() async {
        final rows = await gateway.select('customers', 'id=eq.$id&select=name');
        return rows.isEmpty ? null : rows.first as Map<String, dynamic>;
      });
      print('  up → postgres: ${row['name']}');
      expect(row['name'], name);
    });

    test('DOWN: a Postgres write is replicated back into Drift', () async {
      if (!_canRun) {
        markTestSkipped('set SUPABASE_URL/…/TEST_STORE_ID to run');
        return;
      }
      final id = Ids.newId();
      final name = 'roundtrip-down-$id';
      final now = DateTime.now().toUtc().toIso8601String();

      await gateway.upsert('customers', {
        'id': id,
        'store_id': storeId,
        'name': name,
        'created_at': now,
        'updated_at': now,
      });

      final localName = await _pollUntil(() async {
        final row = await (db.select(db.customers)
              ..where((c) => c.id.equals(id)))
            .getSingleOrNull();
        return row?.name;
      });
      print('  postgres → down: $localName');
      expect(localName, name);
    });

    test('UP: a supplier-ledger row reaches Postgres (new table, new RLS)',
        () async {
      if (!_canRun) {
        markTestSkipped('set SUPABASE_URL/…/TEST_STORE_ID to run');
        return;
      }
      // Exercises migration 0002's table, its INSERT policy, and its sync rule.
      final id = Ids.newId();
      final supplierId = Ids.newId(); // uuid column server-side
      final note = 'roundtrip-payable-$id';
      final now = DateTime.now().toUtc().toIso8601String();

      await db
          .into(db.supplierLedgerEntries)
          .insert(SupplierLedgerEntriesCompanion.insert(
            id: id,
            storeId: storeId,
            supplierId: supplierId,
            entryDate: now.substring(0, 10),
            type: 'purchase',
            amountPaise: 123456,
            sourceType: 'purchase',
            createdAt: now,
            note: Value(note),
          ));

      await _pollUntil(() async {
        final had = await uploadCrudBatch(powerSync, gateway);
        return had ? true : null;
      });

      final row = await _pollUntil(() async {
        final rows = await gateway.select(
            'supplier_ledger_entries', 'id=eq.$id&select=note,amount_paise');
        return rows.isEmpty ? null : rows.first as Map<String, dynamic>;
      });
      print('  supplier ledger up -> postgres: ${row['note']}');
      expect(row['note'], note);
      expect(row['amount_paise'], 123456);
    });

    test('DOWN: a customer_followups row is replicated back into Drift',
        () async {
      if (!_canRun) {
        markTestSkipped('set SUPABASE_URL/…/TEST_STORE_ID to run');
        return;
      }
      // Exercises migration 0003's table and its sync rule in the down
      // direction - mutable master-style data, unlike the ledgers.
      final id = Ids.newId();
      final customerId = Ids.newId(); // uuid column server-side
      final now = DateTime.now().toUtc().toIso8601String();

      await gateway.upsert('customer_followups', {
        'id': id,
        'store_id': storeId,
        'customer_id': customerId,
        'promise_date': '2026-08-15',
        'note': 'said after harvest',
        'created_at': now,
        'updated_at': now,
      });

      final promise = await _pollUntil(() async {
        final row = await (db.select(db.customerFollowups)
              ..where((f) => f.id.equals(id)))
            .getSingleOrNull();
        return row?.promiseDate;
      });
      print('  followup postgres -> down: $promise');
      expect(promise, '2026-08-15');
    });

    test(
        'the server will not mutate an immutable ledger row, and the upload '
        'queue keeps draining afterwards', () async {
      if (!_canRun) {
        markTestSkipped('set SUPABASE_URL/…/TEST_STORE_ID to run');
        return;
      }
      // The client guard stops an UPDATE long before it can be queued, so this
      // goes straight at the server to prove the second line of defence: the
      // append-only RLS (no UPDATE policy) on supplier_ledger_entries.
      final id = Ids.newId();
      final supplierId = Ids.newId(); // uuid column server-side
      final now = DateTime.now().toUtc().toIso8601String();
      await gateway.upsert('supplier_ledger_entries', {
        'id': id,
        'store_id': storeId,
        'supplier_id': supplierId,
        'entry_date': now.substring(0, 10),
        'type': 'opening',
        'amount_paise': 500,
        'source_type': 'opening',
        'created_at': now,
      });

      Object? raised;
      try {
        await gateway.update('supplier_ledger_entries', id, {
          'amount_paise': 999999,
        });
      } catch (e) {
        raised = e;
      }
      print('  server response to ledger UPDATE: '
          '${raised == null ? "accepted-but-no-op" : raised.runtimeType}');

      // Whatever the status code, the outcome that matters is that the row did
      // not change: immutability is enforced by the database, not by manners.
      final after = await gateway.select(
          'supplier_ledger_entries', 'id=eq.$id&select=amount_paise');
      expect((after.first as Map<String, dynamic>)['amount_paise'], 500,
          reason: 'an append-only ledger row must be unchanged server-side');

      // And the queue is not jammed: a normal write still gets through.
      final followId = Ids.newId();
      await db.into(db.customers).insert(CustomersCompanion.insert(
            id: followId,
            storeId: storeId,
            name: 'after-rejected-update-$followId',
            createdAt: now,
            updatedAt: now,
          ));
      await _pollUntil(() async {
        final had = await uploadCrudBatch(powerSync, gateway);
        return had ? true : null;
      });
      final landed = await _pollUntil(() async {
        final rows =
            await gateway.select('customers', 'id=eq.$followId&select=id');
        return rows.isEmpty ? null : true;
      });
      expect(landed, isTrue,
          reason: 'a rejected ledger mutation must not stall later uploads');
    });

    test('the append-only guard still fires on the PowerSync connection',
        () async {
      if (!_canRun) {
        markTestSkipped('set SUPABASE_URL/…/TEST_STORE_ID to run');
        return;
      }
      // Immutability is not a Drift-only convention — it must hold on the real
      // PowerSync-backed executor too (CLAUDE.md §4).
      await expectLater(
        db.customUpdate(
          'UPDATE ledger_entries SET amount_paise = 1 WHERE id = ?',
          variables: [const Variable<String>('nope')],
        ),
        throwsA(isA<StateError>()),
      );
    });
  });
}

/// Feeds PowerSync a fixed token and the shared [uploadCrudBatch].
class _TestConnector extends PowerSyncBackendConnector {
  _TestConnector({
    required this.endpoint,
    required this.token,
    required this.gateway,
  });

  final String endpoint;
  final String token;
  final RestGateway gateway;

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async =>
      PowerSyncCredentials(endpoint: endpoint, token: token);

  @override
  Future<void> uploadData(PowerSyncDatabase database) =>
      uploadCrudBatch(database, gateway);
}

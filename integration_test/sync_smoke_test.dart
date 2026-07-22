// Sync smoke test (CLAUDE.md architecture map): proves the PowerSync ⇄ Drift ⇄
// Supabase pipe works end-to-end, BOTH directions:
//   1. up   — a row inserted locally via Drift appears in Postgres.
//   2. down — a row inserted directly in Postgres appears locally via Drift.
//
// REQUIRES a live backend and a provisioned test user that is a member of
// TEST_STORE_ID (row in store_users). Provide via --dart-define:
//   SUPABASE_URL, SUPABASE_ANON_KEY, POWERSYNC_URL,
//   TEST_EMAIL, TEST_PASSWORD, TEST_STORE_ID
//
// Run:
//   flutter test integration_test/sync_smoke_test.dart \
//     --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=... \
//     --dart-define=POWERSYNC_URL=... --dart-define=TEST_EMAIL=... \
//     --dart-define=TEST_PASSWORD=... --dart-define=TEST_STORE_ID=...
//
// When creds are absent the test SKIPS (it does not fail) so CI without a
// backend stays green.

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:krishi_khata/core/auth/auth_service.dart';
import 'package:krishi_khata/core/config/env.dart';
import 'package:krishi_khata/core/ids/id_generator.dart';
import 'package:krishi_khata/data/sync/powersync_service.dart';

const _testEmail = String.fromEnvironment('TEST_EMAIL');
const _testPassword = String.fromEnvironment('TEST_PASSWORD');
const _testStoreId = String.fromEnvironment('TEST_STORE_ID');

bool get _canRun =>
    Env.isConfigured &&
    _testEmail.isNotEmpty &&
    _testPassword.isNotEmpty &&
    _testStoreId.isNotEmpty;

Future<T> _pollUntil<T>(
  Future<T?> Function() probe, {
  Duration timeout = const Duration(seconds: 30),
  Duration interval = const Duration(milliseconds: 500),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final result = await probe();
    if (result != null) return result;
    await Future<void>.delayed(interval);
  }
  throw TimeoutException('Condition not met within $timeout');
}

class TimeoutException implements Exception {
  TimeoutException(this.message);
  final String message;
  @override
  String toString() => 'TimeoutException: $message';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('local insert syncs up to Postgres and remote insert syncs down',
      () async {
    if (!_canRun) {
      markTestSkipped(
        'Sync smoke test skipped: set SUPABASE_URL/SUPABASE_ANON_KEY/'
        'POWERSYNC_URL/TEST_EMAIL/TEST_PASSWORD/TEST_STORE_ID to run it.',
      );
      return;
    }

    // --- Boot backend + local DB, authenticate, start syncing ---
    await Supabase.initialize(
      url: Env.supabaseUrl,
      // ignore: deprecated_member_use
      anonKey: Env.supabaseAnonKey,
    );
    final auth = AuthService();
    await auth.signInWithPassword(email: _testEmail, password: _testPassword);

    final sync = PowerSyncService(powerSyncUrl: Env.powerSyncUrl);
    await sync.initialize();
    await sync.connect();
    await sync.powerSync.waitForFirstSync();

    final client = Supabase.instance.client;
    final now = DateTime.now().toUtc().toIso8601String();

    // ---------------------------------------------------------------
    // 1) UP: insert a customer locally via Drift, expect it in Postgres.
    // ---------------------------------------------------------------
    final upId = Ids.newId();
    final upName = 'smoke-up-$upId';
    await sync.db.customInsert(
      'INSERT INTO customers (id, store_id, name, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?)',
      variables: [
        Variable<String>(upId),
        const Variable<String>(_testStoreId),
        Variable<String>(upName),
        Variable<String>(now),
        Variable<String>(now),
      ],
    );

    final upRow = await _pollUntil(() async {
      final rows = await client
          .from('customers')
          .select('id,name')
          .eq('id', upId)
          .limit(1);
      return (rows as List).isNotEmpty ? rows.first : null;
    });
    expect(upRow['name'], upName, reason: 'local→Postgres upload failed');

    // ---------------------------------------------------------------
    // 2) DOWN: insert a customer directly in Postgres, expect it locally.
    // ---------------------------------------------------------------
    final downId = Ids.newId();
    final downName = 'smoke-down-$downId';
    await client.from('customers').insert({
      'id': downId,
      'store_id': _testStoreId,
      'name': downName,
      'created_at': now,
      'updated_at': now,
    });

    final downName2 = await _pollUntil(() async {
      final row = await sync.db.customSelect(
        'SELECT name FROM customers WHERE id = ?',
        variables: [Variable<String>(downId)],
      ).getSingleOrNull();
      return row?.read<String>('name');
    });
    expect(downName2, downName, reason: 'Postgres→local download failed');

    // --- Cleanup local test rows (server rows can be cleaned separately) ---
    await sync.db.customUpdate(
      'DELETE FROM customers WHERE id IN (?, ?)',
      variables: [Variable<String>(upId), Variable<String>(downId)],
    );

    await sync.disconnectAndClear();
    await sync.close();
  }, timeout: const Timeout(Duration(minutes: 2)));
}

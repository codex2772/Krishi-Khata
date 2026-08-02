// SERVER-SIDE role enforcement, against a live Postgres + PowerSync.
//
// WHY THIS FILE EXISTS AT ALL. A UI-only permission check is decoration: a
// device that holds a valid Supabase session can talk to PostgREST and to the
// PowerSync stream directly, and neither of those has ever seen a Flutter
// widget. Everything asserted in `test/staff_access_test.dart` is about what the
// APP refuses. Everything here is about what the DATABASE refuses, which is the
// only half that survives a modified client.
//
// WHAT THIS PROVES
//   * A biller's own JWT cannot INSERT a `credit` ledger entry or a `payments`
//     row — the two writes their role is defined by not having.
//   * The same biller CAN insert a `debit` entry, so the refusal is keyed on the
//     row's `type`, not on blanket table access. (`ledger_entry_perm(type)`.)
//   * A biller cannot write off stock or change settings, and cannot grant
//     themselves the missing permission by editing `role_permissions`.
//   * Revoking a permission in the matrix changes what the server refuses
//     within one statement — the matrix really is the authority (CLAUDE.md §8).
//   * A member with NEITHER khata.view NOR reports.view receives no khata rows
//     over the authenticated sync stream: the `khata_by_store` bucket is empty
//     for them. This is the "biller with a sync session reads khata off the
//     stream" hole, closed and measured.
//   * Attribution is write-once server-side: `staff_id` on a `sales` row cannot
//     be changed once set.
//
// WHAT THIS DOES NOT PROVE
//   * Anything about the Flutter client, the PIN, or the local session. Those
//     are `test/staff_access_test.dart` and `test/staff_screen_test.dart`.
//   * That a hosted Supabase behaves identically to this self-hosted stack.
//     Same Postgres, same PostgREST, same policies — but see docs/STATUS.md §7.
//
// RUN:
//   tools/local-backend/setup.sh          # prints the exact -D block
//   dart test test_native/rls_role_enforcement_test.dart -D...
//
// With no creds the whole group SKIPS.

// The prints are evidence a human reads (docs/STATUS.md quotes them).
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:powersync/powersync.dart';
import 'package:test/test.dart';

import 'package:krishi_khata/core/auth/permissions.dart';
import 'package:krishi_khata/core/ids/id_generator.dart';
import 'package:krishi_khata/data/sync/powersync_schema.dart';

String _cfg(String key) {
  const fromDefine = {
    'SUPABASE_URL': String.fromEnvironment('SUPABASE_URL'),
    'SUPABASE_ANON_KEY': String.fromEnvironment('SUPABASE_ANON_KEY'),
    'POWERSYNC_URL': String.fromEnvironment('POWERSYNC_URL'),
    'TEST_EMAIL': String.fromEnvironment('TEST_EMAIL'),
    'TEST_PASSWORD': String.fromEnvironment('TEST_PASSWORD'),
    'TEST_STORE_ID': String.fromEnvironment('TEST_STORE_ID'),
    'TEST_BILLER_EMAIL': String.fromEnvironment('TEST_BILLER_EMAIL'),
    'TEST_VIEWER_EMAIL': String.fromEnvironment('TEST_VIEWER_EMAIL'),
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
      'TEST_BILLER_EMAIL',
      'TEST_VIEWER_EMAIL',
    ].every((k) => _cfg(k).isNotEmpty);

/// One authenticated identity, talking to PostgREST as itself.
///
/// Deliberately raw HTTP with that user's own JWT: this is exactly the access a
/// modified client would have, which is the threat the policies exist for.
class _AsUser {
  _AsUser({required this.email, required this.token});

  final String email;
  final String token;

  static Future<_AsUser> signIn(String email) async {
    final res = await http.post(
      Uri.parse('${_cfg('SUPABASE_URL')}/auth/v1/token?grant_type=password'),
      headers: {
        'apikey': _cfg('SUPABASE_ANON_KEY'),
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'email': email, 'password': _cfg('TEST_PASSWORD')}),
    );
    if (res.statusCode != 200) {
      throw StateError('Sign-in failed for $email '
          '${res.statusCode}: ${res.body}');
    }
    final token =
        (jsonDecode(res.body) as Map<String, dynamic>)['access_token'] as String;
    return _AsUser(email: email, token: token);
  }

  Map<String, String> get _headers => {
        'apikey': _cfg('SUPABASE_ANON_KEY'),
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      };

  Future<http.Response> insert(String table, Map<String, dynamic> row) =>
      http.post(Uri.parse('${_cfg('SUPABASE_URL')}/rest/v1/$table'),
          headers: _headers, body: jsonEncode(row));

  Future<http.Response> patch(
          String table, String query, Map<String, dynamic> values) =>
      http.patch(Uri.parse('${_cfg('SUPABASE_URL')}/rest/v1/$table?$query'),
          headers: _headers, body: jsonEncode(values));

  Future<http.Response> get(String table, String query) => http.get(
      Uri.parse('${_cfg('SUPABASE_URL')}/rest/v1/$table?$query'),
      headers: _headers);
}

/// True when PostgREST refused the write for a row-level-security reason.
///
/// PostgREST reports an RLS refusal as 403 with SQLSTATE 42501. A 401 would mean
/// the token was rejected outright, which is a different (and here, wrong)
/// failure — so the distinction is asserted rather than glossed as "not 2xx".
bool _deniedByRls(http.Response res) {
  if (res.statusCode != 403 && res.statusCode != 401) return false;
  try {
    final code = (jsonDecode(res.body) as Map<String, dynamic>)['code'];
    return code == '42501';
  } catch (_) {
    return res.statusCode == 403;
  }
}

bool _ok(http.Response res) => res.statusCode >= 200 && res.statusCode < 300;

String _today() => DateTime.now().toUtc().toIso8601String().substring(0, 10);
String _now() => DateTime.now().toUtc().toIso8601String();

void main() {
  group('Postgres RLS refuses what the UI merely hides', () {
    late String storeId;
    late _AsUser owner;
    late _AsUser biller;
    late _AsUser viewer;
    late String customerId;

    setUpAll(() async {
      if (!_canRun) return;
      storeId = _cfg('TEST_STORE_ID');
      owner = await _AsUser.signIn(_cfg('TEST_EMAIL'));
      biller = await _AsUser.signIn(_cfg('TEST_BILLER_EMAIL'));
      viewer = await _AsUser.signIn(_cfg('TEST_VIEWER_EMAIL'));

      // One customer everybody's ledger writes hang off.
      customerId = Ids.newId();
      final res = await owner.insert('customers', {
        'id': customerId,
        'store_id': storeId,
        'name': 'RLS test farmer',
        'created_at': _now(),
        'updated_at': _now(),
      });
      if (!_ok(res)) {
        throw StateError('seed customer failed ${res.statusCode}: ${res.body}');
      }
    });

    void skipIfUnconfigured() {
      if (!_canRun) {
        markTestSkipped('run tools/local-backend/setup.sh and pass its -D block');
      }
    }

    Map<String, dynamic> ledgerRow(String type, int amount) => {
          'id': Ids.newId(),
          'store_id': storeId,
          'customer_id': customerId,
          'entry_date': _today(),
          'type': type,
          'amount_paise': amount,
          'source_type': type == 'credit' ? 'payment' : 'sale',
          'created_at': _now(),
        };

    test('a BILLER may insert a DEBIT ledger entry', () async {
      if (!_canRun) return skipIfUnconfigured();
      final res = await biller.insert('ledger_entries', ledgerRow('debit', 5000));
      print('  biller → debit entry: ${res.statusCode}');
      expect(_ok(res), isTrue,
          reason: 'selling on credit is the biller\'s whole job; '
              'body=${res.body}');
    });

    test('a BILLER may NOT insert a CREDIT ledger entry — the server refuses',
        () async {
      if (!_canRun) return skipIfUnconfigured();
      final res =
          await biller.insert('ledger_entries', ledgerRow('credit', -5000));
      print('  biller → credit entry: ${res.statusCode} ${res.body}');
      expect(_deniedByRls(res), isTrue,
          reason: 'THE load-bearing assertion: the refusal is in the database, '
              'not in a hidden button. Same table as the debit above; only the '
              '`type` differs, and ledger_entry_perm(type) is what decides.');
    });

    test('a BILLER may NOT insert an ADJUSTMENT (reversal)', () async {
      if (!_canRun) return skipIfUnconfigured();
      final res =
          await biller.insert('ledger_entries', ledgerRow('adjustment', -100));
      print('  biller → adjustment entry: ${res.statusCode}');
      expect(_deniedByRls(res), isTrue);
    });

    test('a BILLER may NOT insert a payments row', () async {
      if (!_canRun) return skipIfUnconfigured();
      final res = await biller.insert('payments', {
        'id': Ids.newId(),
        'store_id': storeId,
        'customer_id': customerId,
        'payment_date': _today(),
        'amount_paise': 5000,
        'method': 'cash',
        'created_at': _now(),
        'updated_at': _now(),
      });
      print('  biller → payments row: ${res.statusCode}');
      expect(_deniedByRls(res), isTrue);
    });

    test('a BILLER may NOT write stock off, but MAY receive stock', () async {
      if (!_canRun) return skipIfUnconfigured();
      final productId = Ids.newId();
      final seeded = await owner.insert('products', {
        'id': productId,
        'store_id': storeId,
        'name': 'RLS test urea',
        'category': 'fertilizer',
        'gst_rate_bp': 0,
        'unit': 'kg',
        'created_at': _now(),
        'updated_at': _now(),
      });
      expect(_ok(seeded), isTrue, reason: seeded.body);

      Map<String, dynamic> movement(String type, int delta) => {
            'id': Ids.newId(),
            'store_id': storeId,
            'product_id': productId,
            'movement_date': _today(),
            'type': type,
            'qty_delta_milli': delta,
            'source_type': 'purchase',
            'created_at': _now(),
          };

      final stockIn =
          await biller.insert('stock_movements', movement('purchase_in', 1000));
      final writeOff =
          await biller.insert('stock_movements', movement('write_off', -1000));
      print('  biller → purchase_in: ${stockIn.statusCode}, '
          'write_off: ${writeOff.statusCode}');

      expect(_ok(stockIn), isTrue, reason: stockIn.body);
      expect(_deniedByRls(writeOff), isTrue,
          reason: 'stock_movement_perm(type) splits the same table by kind');
    });

    test('a BILLER may NOT change settings', () async {
      if (!_canRun) return skipIfUnconfigured();
      final res = await biller.insert('settings', {
        'id': Ids.newId(),
        'store_id': storeId,
        'key': 'rls_probe_${Ids.newId().substring(0, 8)}',
        'value': 'x',
        'created_at': _now(),
        'updated_at': _now(),
      });
      print('  biller → settings write: ${res.statusCode}');
      expect(_deniedByRls(res), isTrue);
    });

    test('a BILLER cannot grant themselves the missing permission', () async {
      if (!_canRun) return skipIfUnconfigured();
      // The obvious escalation: if the matrix is data, edit the data. It is
      // gated on staff.manage, which a biller does not hold.
      final res = await biller.insert('role_permissions', {
        'id': Ids.newId(),
        'store_id': storeId,
        'role': 'biller',
        'permission': Perm.paymentRecord,
        'created_at': _now(),
        'updated_at': _now(),
      });
      print('  biller → self-grant: ${res.statusCode}');
      expect(_deniedByRls(res), isTrue,
          reason: 'configuration being editable must not mean editable by '
              'whoever it constrains');
    });

    test('a VIEWER is refused every write but can still read the ledger',
        () async {
      if (!_canRun) return skipIfUnconfigured();
      final write =
          await viewer.insert('ledger_entries', ledgerRow('debit', 100));
      print('  viewer → debit entry: ${write.statusCode}');
      expect(_deniedByRls(write), isTrue);

      // And the deliberate divergence: the viewer holds reports.view and NOT
      // khata.view, so the app shows them no Khata section — but the server
      // still hands over ledger_entries, because the reports ARE those rows
      // (docs/DECISIONS.md §24). Asserted so the divergence stays intentional.
      final read = await viewer.get('ledger_entries', 'select=id&limit=1');
      print('  viewer → ledger read: ${read.statusCode} '
          '(deliberately allowed, see DECISIONS §24)');
      expect(_ok(read), isTrue);
    });

    test('the MATRIX is the authority: revoking sale.record makes the server '
        'refuse what it accepted a moment ago', () async {
      if (!_canRun) return skipIfUnconfigured();
      // Before: allowed (proved by the first test, repeated here so this one
      // stands alone).
      final before =
          await biller.insert('ledger_entries', ledgerRow('debit', 111));
      expect(_ok(before), isTrue, reason: before.body);

      // The owner revokes it. The trigger re-expands store_user_permissions.
      final revoke = await http.delete(
        Uri.parse('${_cfg('SUPABASE_URL')}/rest/v1/role_permissions'
            '?store_id=eq.$storeId&role=eq.biller'
            '&permission=eq.${Perm.saleRecord}'),
        headers: {
          'apikey': _cfg('SUPABASE_ANON_KEY'),
          'Authorization': 'Bearer ${owner.token}',
        },
      );
      expect(_ok(revoke), isTrue, reason: revoke.body);

      try {
        final after =
            await biller.insert('ledger_entries', ledgerRow('debit', 222));
        print('  after revoke, biller → debit entry: ${after.statusCode}');
        expect(_deniedByRls(after), isTrue,
            reason: 'the role matrix is not advisory — CLAUDE.md §8 with teeth');
      } finally {
        // Put it back, so re-running the suite starts from the seeded matrix.
        final restore = await owner.insert('role_permissions', {
          'id': Ids.newId(),
          'store_id': storeId,
          'role': 'biller',
          'permission': Perm.saleRecord,
          'created_at': _now(),
          'updated_at': _now(),
        });
        expect(_ok(restore), isTrue, reason: restore.body);
      }
    });

    test('attribution is write-once server-side', () async {
      if (!_canRun) return skipIfUnconfigured();
      final staffId = Ids.newId();
      final otherStaffId = Ids.newId();
      for (final (id, name) in [(staffId, 'Ramesh'), (otherStaffId, 'Sunita')]) {
        final res = await owner.insert('staff', {
          'id': id,
          'store_id': storeId,
          'name': name,
          'role': 'biller',
          'is_active': true,
          'created_at': _now(),
          'updated_at': _now(),
        });
        expect(_ok(res), isTrue, reason: res.body);
      }

      final saleId = Ids.newId();
      final created = await owner.insert('sales', {
        'id': saleId,
        'store_id': storeId,
        'invoice_no': 'RLS-${saleId.substring(0, 8)}',
        'sale_date': _today(),
        'payment_type': 'cash',
        'subtotal_paise': 1000,
        'gst_paise': 0,
        'round_off_paise': 0,
        'payable_paise': 1000,
        'amount_paid_paise': 1000,
        'staff_id': staffId,
        'created_at': _now(),
        'updated_at': _now(),
      });
      expect(_ok(created), isTrue, reason: created.body);

      // Rewriting who rang up a bill is the single most valuable edit for
      // anyone dishonest, and the documents (unlike the ledgers) ARE updatable.
      // A trigger is what closes that gap.
      final rewrite = await owner
          .patch('sales', 'id=eq.$saleId', {'staff_id': otherStaffId});
      print('  owner → re-attribute a sale: ${rewrite.statusCode} '
          '${rewrite.body}');
      expect(_ok(rewrite), isFalse,
          reason: 'not even an owner may rewrite attribution');

      final after = await owner.get('sales', 'id=eq.$saleId&select=staff_id');
      final row = (jsonDecode(after.body) as List).single as Map;
      expect(row['staff_id'], staffId);
    });

    test('staff advances: a BILLER can neither read nor write them', () async {
      if (!_canRun) return skipIfUnconfigured();
      // Wage data. The UI hides it, but the reason a biller cannot see who is
      // carrying an advance is that the SELECT policy needs
      // `staff_advance.manage`, which they do not hold.
      final employeeId = Ids.newId();
      final seeded = await owner.insert('staff', {
        'id': employeeId,
        'store_id': storeId,
        'name': 'Advance test employee',
        'role': 'biller',
        'is_active': true,
        'created_at': _now(),
        'updated_at': _now(),
      });
      expect(_ok(seeded), isTrue, reason: seeded.body);

      Map<String, dynamic> advance(String type, int amount) => {
            'id': Ids.newId(),
            'store_id': storeId,
            'staff_id': employeeId,
            'entry_date': _today(),
            'type': type,
            'amount_paise': amount,
            'source_type': 'manual',
            'created_at': _now(),
          };

      final ownerWrite =
          await owner.insert('staff_advance_entries', advance('advance', 200000));
      expect(_ok(ownerWrite), isTrue, reason: ownerWrite.body);

      final billerWrite = await biller.insert(
          'staff_advance_entries', advance('advance', 500000));
      print('  biller → give themselves an advance: ${billerWrite.statusCode}');
      expect(_deniedByRls(billerWrite), isTrue);

      final billerRead =
          await biller.get('staff_advance_entries', 'select=id&limit=1');
      print('  biller → read advances: ${billerRead.statusCode} '
          '${billerRead.body}');
      // A SELECT policy that matches nothing yields 200 with an empty array,
      // not a 403 — the rows are simply invisible. Either shape is a refusal;
      // what must never happen is a row coming back.
      expect(_ok(billerRead) ? jsonDecode(billerRead.body) as List : const [],
          isEmpty,
          reason: 'wage data must not reach a counter role');

      final ownerRead =
          await owner.get('staff_advance_entries', 'select=id&limit=1');
      expect((jsonDecode(ownerRead.body) as List), isNotEmpty,
          reason: 'the control: the owner does see it');
    });

    test('staff advances are append-only server-side', () async {
      if (!_canRun) return skipIfUnconfigured();
      final employeeId = Ids.newId();
      await owner.insert('staff', {
        'id': employeeId,
        'store_id': storeId,
        'name': 'Immutability test employee',
        'role': 'biller',
        'is_active': true,
        'created_at': _now(),
        'updated_at': _now(),
      });

      final entryId = Ids.newId();
      final created = await owner.insert('staff_advance_entries', {
        'id': entryId,
        'store_id': storeId,
        'staff_id': employeeId,
        'entry_date': _today(),
        'type': 'advance',
        'amount_paise': 100000,
        'source_type': 'manual',
        'created_at': _now(),
      });
      expect(_ok(created), isTrue, reason: created.body);

      // No UPDATE policy exists, so RLS makes the statement match zero rows —
      // PostgREST reports success and nothing changes (DECISIONS §23).
      await owner.patch(
          'staff_advance_entries', 'id=eq.$entryId', {'amount_paise': 999999});
      final after = await owner.get(
          'staff_advance_entries', 'id=eq.$entryId&select=amount_paise');
      expect((jsonDecode(after.body) as List).single['amount_paise'], 100000,
          reason: 'the fourth ledger is as immutable as the other three');
    });

    test('the CHECK constraint rejects a wrong-signed advance', () async {
      if (!_canRun) return skipIfUnconfigured();
      // A repayment that increases the debt would be a silent data error, so
      // the sign is a database constraint, not a code convention.
      final employeeId = Ids.newId();
      await owner.insert('staff', {
        'id': employeeId,
        'store_id': storeId,
        'name': 'Sign test employee',
        'role': 'biller',
        'is_active': true,
        'created_at': _now(),
        'updated_at': _now(),
      });

      final wrongSign = await owner.insert('staff_advance_entries', {
        'id': Ids.newId(),
        'store_id': storeId,
        'staff_id': employeeId,
        'entry_date': _today(),
        'type': 'repayment',
        'amount_paise': 5000, // must be negative
        'source_type': 'manual',
        'created_at': _now(),
      });
      print('  wrong-signed repayment: ${wrongSign.statusCode}');
      expect(_ok(wrongSign), isFalse);

      final zero = await owner.insert('staff_advance_entries', {
        'id': Ids.newId(),
        'store_id': storeId,
        'staff_id': employeeId,
        'entry_date': _today(),
        'type': 'advance',
        'amount_paise': 0,
        'source_type': 'manual',
        'created_at': _now(),
      });
      expect(_ok(zero), isFalse, reason: 'a zero entry says nothing');
    });

    test('an unrelated edit to the same sale still works', () async {
      if (!_canRun) return skipIfUnconfigured();
      // The write-once trigger must not have frozen the whole row.
      final saleId = Ids.newId();
      await owner.insert('sales', {
        'id': saleId,
        'store_id': storeId,
        'invoice_no': 'RLS-${saleId.substring(0, 8)}',
        'sale_date': _today(),
        'payment_type': 'cash',
        'subtotal_paise': 1000,
        'gst_paise': 0,
        'round_off_paise': 0,
        'payable_paise': 1000,
        'amount_paid_paise': 1000,
        'created_at': _now(),
        'updated_at': _now(),
      });
      final res =
          await owner.patch('sales', 'id=eq.$saleId', {'pos_txn_id': 'POS-1'});
      expect(_ok(res), isTrue, reason: res.body);
    });
  });

  group('the sync STREAM is permission-scoped, not just the REST endpoint', () {
    // The second door. PowerSync replicates as a privileged user and does not
    // go through RLS at all, so the only thing scoping the stream is the bucket
    // definition in powersync/sync_rules.yaml.
    late String storeId;
    late _AsUser owner;

    setUpAll(() async {
      if (!_canRun) return;
      storeId = _cfg('TEST_STORE_ID');
      owner = await _AsUser.signIn(_cfg('TEST_EMAIL'));
    });

    /// Open a real PowerSync database as [user], sync it, and count the rows of
    /// [table] that arrived.
    Future<int> rowsDeliveredTo(_AsUser user, String table) async {
      final tmp = Directory.systemTemp.createTempSync('kk-rls-stream');
      final db = PowerSyncDatabase(
        schema: schema,
        path: '${tmp.path}/${user.email.split('@').first}.db',
      );
      try {
        await db.initialize();
        await db.connect(connector: _FixedTokenConnector(user.token));
        await db.waitForFirstSync().timeout(const Duration(seconds: 60));
        final row = await db.get('SELECT COUNT(*) AS n FROM $table');
        return row['n'] as int;
      } finally {
        await db.disconnectAndClear();
        await db.close();
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    }

    test('a role with neither khata.view nor reports.view receives NO khata '
        'rows over the stream', () async {
      if (!_canRun) {
        markTestSkipped('run tools/local-backend/setup.sh first');
        return;
      }

      // Make sure there IS khata to leak, so an empty result means "excluded",
      // not "nothing there".
      final customerId = Ids.newId();
      await owner.insert('customers', {
        'id': customerId,
        'store_id': storeId,
        'name': 'stream test farmer',
        'created_at': _now(),
        'updated_at': _now(),
      });
      await owner.insert('ledger_entries', {
        'id': Ids.newId(),
        'store_id': storeId,
        'customer_id': customerId,
        'entry_date': _today(),
        'type': 'debit',
        'amount_paise': 4200,
        'source_type': 'sale',
        'created_at': _now(),
      });

      final ownerRows = await rowsDeliveredTo(owner, 'ledger_entries');
      print('  owner receives $ownerRows ledger rows');
      expect(ownerRows, greaterThan(0),
          reason: 'the control: khata does reach a role that holds it');

      // Strip the viewer down to a role that holds neither khata permission.
      // (A real shop would do this from the role-matrix screen.)
      final revoke = await http.delete(
        Uri.parse('${_cfg('SUPABASE_URL')}/rest/v1/role_permissions'
            '?store_id=eq.$storeId&role=eq.viewer'
            '&permission=eq.${Perm.reportsView}'),
        headers: {
          'apikey': _cfg('SUPABASE_ANON_KEY'),
          'Authorization': 'Bearer ${owner.token}',
        },
      );
      expect(_ok(revoke), isTrue, reason: revoke.body);

      try {
        // Fresh token: the bucket set is resolved per connection.
        final stripped = await _AsUser.signIn(_cfg('TEST_VIEWER_EMAIL'));
        final rows = await rowsDeliveredTo(stripped, 'ledger_entries');
        print('  role with no khata permission receives $rows ledger rows');
        expect(rows, 0,
            reason: 'this is the hole the brief named: a session that can see '
                'nothing in the UI must also be sent nothing on the wire');

        // …while still getting the rows their membership does entitle them to.
        final customers = await rowsDeliveredTo(stripped, 'customers');
        print('  …and still receives $customers customers');
        expect(customers, greaterThan(0),
            reason: 'the bucket split is surgical, not a blanket cut-off');

        // Wage data has its own bucket on the same principle, and this role
        // holds `staff_advance.manage` no more than it holds khata.view.
        final advances =
            await rowsDeliveredTo(stripped, 'staff_advance_entries');
        print('  …and receives $advances staff-advance rows');
        expect(advances, 0);
      } finally {
        final restore = await owner.insert('role_permissions', {
          'id': Ids.newId(),
          'store_id': storeId,
          'role': 'viewer',
          'permission': Perm.reportsView,
          'created_at': _now(),
          'updated_at': _now(),
        });
        expect(_ok(restore), isTrue, reason: restore.body);
      }
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}

/// Feeds PowerSync one user's token. Upload is never exercised here — this group
/// only asks what the server chooses to SEND.
class _FixedTokenConnector extends PowerSyncBackendConnector {
  _FixedTokenConnector(this.token);

  final String token;

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async =>
      PowerSyncCredentials(endpoint: _cfg('POWERSYNC_URL'), token: token);

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {}
}

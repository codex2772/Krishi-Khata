import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'crud_uploader.dart';

/// Bridges PowerSync to the Supabase backend:
///  - [fetchCredentials] hands PowerSync the current Supabase JWT.
///  - [uploadData] drains the local CRUD queue and applies it to Postgres.
///
/// The PowerSync instance must be configured to trust Supabase's JWKS so the
/// Supabase access token authenticates the sync stream.
///
/// The drain loop itself lives in `crud_uploader.dart` (Flutter-free) so that
/// `test_native/sync_round_trip_test.dart` can exercise the real upload logic
/// under `dart test` — only the transport below is Supabase-specific.
class SupabaseConnector extends PowerSyncBackendConnector {
  /// The PowerSync instance URL (from the PowerSync dashboard), NOT the Supabase
  /// URL.
  final String powerSyncUrl;

  SupabaseConnector({required this.powerSyncUrl});

  SupabaseClient get _client => Supabase.instance.client;

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async {
    final session = _client.auth.currentSession;
    if (session == null) return null; // not logged in → no sync
    return PowerSyncCredentials(
      endpoint: powerSyncUrl,
      token: session.accessToken,
    );
  }

  @override
  Future<void> uploadData(PowerSyncDatabase database) =>
      uploadCrudBatch(database, _SupabaseGateway(_client));
}

/// [RestGateway] over supabase_flutter. Translates Postgrest failures into
/// [FatalUploadException] so the retry decision stays in one place.
class _SupabaseGateway implements RestGateway {
  _SupabaseGateway(this._client);

  final SupabaseClient _client;

  @override
  Future<void> upsert(String table, Map<String, dynamic> row) =>
      _guard(() => _client.from(table).upsert(row));

  @override
  Future<void> update(String table, String id, Map<String, dynamic> values) =>
      _guard(() => _client.from(table).update(values).eq('id', id));

  @override
  Future<void> delete(String table, String id) =>
      _guard(() => _client.from(table).delete().eq('id', id));

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } on PostgrestException catch (e) {
      final code = e.code ?? '';
      if (FatalUploadException.isFatalCode(code)) {
        throw FatalUploadException(code, e.message);
      }
      rethrow; // transient (network, 5xx) → PowerSync retries
    }
  }
}

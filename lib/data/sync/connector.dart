import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Bridges PowerSync to the Supabase backend:
///  - [fetchCredentials] hands PowerSync the current Supabase JWT.
///  - [uploadData] drains the local CRUD queue and applies it to Postgres.
///
/// The PowerSync instance must be configured to trust Supabase's JWKS so the
/// Supabase access token authenticates the sync stream.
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
  Future<void> uploadData(PowerSyncDatabase database) async {
    final batch = await database.getCrudBatch();
    if (batch == null) return; // nothing queued

    try {
      for (final op in batch.crud) {
        final table = _client.from(op.table);
        switch (op.op) {
          case UpdateType.put:
            // Insert-or-update: opData holds the changed columns; add the id.
            final row = {...?op.opData, 'id': op.id};
            await table.upsert(row);
            break;
          case UpdateType.patch:
            await table.update(op.opData ?? const {}).eq('id', op.id);
            break;
          case UpdateType.delete:
            await table.delete().eq('id', op.id);
            break;
        }
      }
      // Only ack once every op in the batch is applied server-side.
      await batch.complete();
    } on PostgrestException catch (e) {
      if (_isFatal(e)) {
        // Permanent rejection (bad data / RLS / immutable-ledger UPDATE attempt):
        // acking prevents the queue from getting permanently stuck. Log upstream.
        await batch.complete();
      } else {
        // Transient (network, 5xx): rethrow so PowerSync retries later.
        rethrow;
      }
    }
  }

  /// Postgres error classes we treat as permanent (do not retry).
  bool _isFatal(PostgrestException e) {
    final code = e.code ?? '';
    // 23xxx = integrity constraint violation; 42501 = insufficient privilege
    // (e.g. an UPDATE/DELETE blocked on an append-only ledger).
    return code.startsWith('23') || code == '42501';
  }
}

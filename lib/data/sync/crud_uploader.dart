import 'package:powersync/powersync.dart';

/// The minimal REST surface draining the CRUD queue needs.
///
/// Exists so the upload loop below is **Flutter-free and therefore testable**.
/// Production implements it over `supabase_flutter` (`connector.dart`); the
/// pure-Dart round-trip test implements it over plain HTTP against PostgREST.
/// Both drive the same [uploadCrudBatch] — the test exercises the real upload
/// logic, not a copy of it.
abstract class RestGateway {
  Future<void> upsert(String table, Map<String, dynamic> row);
  Future<void> update(String table, String id, Map<String, dynamic> values);
  Future<void> delete(String table, String id);
}

/// A server rejection that will never succeed on retry — bad data, an RLS
/// denial, or an UPDATE/DELETE attempt against an append-only ledger.
///
/// A gateway raises this instead of leaking its own driver's exception type, so
/// the retry decision stays in one place.
class FatalUploadException implements Exception {
  FatalUploadException(this.code, [this.message]);

  /// SQLSTATE, e.g. `23505` (unique violation) or `42501` (RLS denial).
  final String code;
  final String? message;

  /// Postgres error classes we treat as permanent: 23xxx = integrity
  /// constraint violation, 42501 = insufficient privilege (which is exactly
  /// what an UPDATE on `ledger_entries` / `stock_movements` produces, since
  /// those tables have no UPDATE policy — CLAUDE.md §4).
  static bool isFatalCode(String code) =>
      code.startsWith('23') || code == '42501';

  @override
  String toString() => 'FatalUploadException($code): ${message ?? ''}';
}

/// Drain one batch of locally-queued writes into [gateway].
///
/// Returns false when the queue was empty. On success the batch is acked; on a
/// permanent rejection it is also acked, because leaving it queued would jam
/// every later write behind a row that can never be applied. Transient errors
/// propagate so PowerSync retries the same batch later.
Future<bool> uploadCrudBatch(
  PowerSyncDatabase database,
  RestGateway gateway,
) async {
  final batch = await database.getCrudBatch();
  if (batch == null) return false;

  try {
    for (final op in batch.crud) {
      switch (op.op) {
        case UpdateType.put:
          // Insert-or-update: opData holds the changed columns; add the id.
          await gateway.upsert(op.table, {...?op.opData, 'id': op.id});
        case UpdateType.patch:
          await gateway.update(op.table, op.id, op.opData ?? const {});
        case UpdateType.delete:
          await gateway.delete(op.table, op.id);
      }
    }
    // Only ack once every op in the batch is applied server-side.
    await batch.complete();
  } on FatalUploadException {
    await batch.complete();
  }
  return true;
}

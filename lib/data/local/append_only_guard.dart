import 'package:drift/drift.dart';

/// Refuses any UPDATE/DELETE against the append-only ledgers at the data layer
/// (CLAUDE.md §4).
///
/// Why a hard guard and not just discipline: a stray mutation on
/// `ledger_entries` / `stock_movements` would be queued by PowerSync and then
/// **rejected by the immutable-ledger RLS** on upload (those tables have no
/// UPDATE/DELETE policy), permanently jamming the sync upload queue. We stop the
/// mutation before it is ever written locally. Fix mistakes by APPENDING a
/// reversing/adjustment entry instead.
///
/// Installed via `connection.interceptWith(AppendOnlyGuard())` in
/// PowerSyncService. PowerSync's own sync-download writes bypass Drift's
/// executor, so this only ever sees app-initiated statements.
class AppendOnlyGuard extends QueryInterceptor {
  static const protectedTables = {
    'ledger_entries',
    'supplier_ledger_entries',
    'staff_advance_entries',
    'stock_movements',
  };

  /// True if [sql] is an UPDATE or DELETE touching an append-only ledger.
  /// Pure function — unit-tested directly (no DB needed).
  static bool isBlockedStatement(String sql) {
    final s = sql.trimLeft().toLowerCase();
    final isMutation = s.startsWith('update') || s.startsWith('delete');
    if (!isMutation) return false;
    return protectedTables.any((t) => RegExp('\\b$t\\b').hasMatch(s));
  }

  Never _reject(String statement) {
    throw StateError(
      'Append-only violation: UPDATE/DELETE on an immutable ledger is '
      'forbidden. Append a reversing/adjustment entry instead.\n  SQL: $statement',
    );
  }

  @override
  Future<int> runUpdate(
      QueryExecutor executor, String statement, List<Object?> args) {
    if (isBlockedStatement(statement)) _reject(statement);
    return executor.runUpdate(statement, args);
  }

  @override
  Future<int> runDelete(
      QueryExecutor executor, String statement, List<Object?> args) {
    if (isBlockedStatement(statement)) _reject(statement);
    return executor.runDelete(statement, args);
  }

  @override
  Future<void> runCustom(
      QueryExecutor executor, String statement, List<Object?> args) {
    if (isBlockedStatement(statement)) _reject(statement);
    return executor.runCustom(statement, args);
  }

  @override
  Future<void> runBatched(
      QueryExecutor executor, BatchedStatements statements) {
    for (final stmt in statements.statements) {
      if (isBlockedStatement(stmt)) _reject(stmt);
    }
    return executor.runBatched(statements);
  }
}

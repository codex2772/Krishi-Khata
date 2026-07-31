import 'package:drift/drift.dart'; // for the interceptWith extension on DatabaseConnection
import 'package:drift_sqlite_async/drift_sqlite_async.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart';

import '../../core/auth/session_controller.dart';
import '../local/append_only_guard.dart';
import '../local/database.dart';
import 'connector.dart';
import 'powersync_schema.dart';

/// Owns the PowerSync SQLite connection and exposes the Drift [AppDatabase] that
/// wraps it. This is the one place the two "who owns the connection?" concerns
/// are reconciled: **PowerSync opens the DB; Drift borrows it** via
/// `SqliteAsyncDriftConnection` (CLAUDE.md architecture map).
class PowerSyncService implements SyncSession {
  PowerSyncService({required this.powerSyncUrl});

  final String powerSyncUrl;

  late final PowerSyncDatabase powerSync;
  late final AppDatabase db;

  bool _initialized = false;

  /// Open the local database and attach Drift. Call once at startup, before
  /// any DB access. Does NOT start syncing — call [connect] after auth.
  Future<void> initialize() async {
    if (_initialized) return;
    final dir = await getApplicationSupportDirectory();
    final dbPath = p.join(dir.path, 'krishi_khata.db');

    powerSync = PowerSyncDatabase(schema: schema, path: dbPath);
    await powerSync.initialize();

    // Drift wraps the PowerSync-owned connection; it never opens its own file.
    // interceptWith installs the append-only guard on every statement.
    db = AppDatabase(
      SqliteAsyncDriftConnection(powerSync).interceptWith(AppendOnlyGuard()),
    );
    _initialized = true;
  }

  /// Begin syncing with the backend. Requires an authenticated Supabase session
  /// (the connector returns null credentials otherwise, and sync stays idle) —
  /// so this is called from [SessionController.signIn], never at startup.
  @override
  Future<void> connect() async {
    await powerSync.connect(
      connector: SupabaseConnector(powerSyncUrl: powerSyncUrl),
    );
  }

  @override
  Future<void> disconnect() => powerSync.disconnect();

  /// Wipe local data on sign-out so the next user starts clean.
  Future<void> disconnectAndClear() => powerSync.disconnectAndClear();

  Future<void> close() async {
    await db.close();
    await powerSync.close();
  }
}

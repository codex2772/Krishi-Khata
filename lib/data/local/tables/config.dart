import 'package:drift/drift.dart';

/// Runtime configuration (CLAUDE.md §8). All GST rates, HSN defaults, invoice
/// prefixes, reminder templates, language, etc. live here as key/value rows and
/// are read at runtime — NOTHING is hardcoded in widgets/logic. Synced.
class Settings extends Table {
  @override
  String get tableName => 'settings';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();

  TextColumn get key => text()();

  /// Value stored as text; typed accessors parse it (int/bool/json) in
  /// ConfigService. Keeping it text avoids float storage of rates.
  TextColumn get value => text()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();

  @override
  Set<Column> get primaryKey => {id};
}

/// Device-local monotonic counters (e.g. invoice sequence), used by the
/// offline-safe invoice-number scheme (§10).
///
/// LOCAL-ONLY: this table is marked `localOnly: true` in the PowerSync schema,
/// so it never syncs — each device keeps its own sequence and the deviceCode
/// prefix guarantees global uniqueness.
class LocalCounters extends Table {
  @override
  String get tableName => 'local_counters';

  /// Counter name, e.g. 'invoice_seq'. One row per counter.
  TextColumn get id => text()();
  IntColumn get value => integer()();
  TextColumn get updatedAt => text().named('updated_at')();

  @override
  Set<Column> get primaryKey => {id};
}

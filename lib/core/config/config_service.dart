import 'package:drift/drift.dart';

import '../../data/local/database.dart';
import '../ids/id_generator.dart';

/// Reads/writes runtime configuration from the synced `settings` table
/// (CLAUDE.md §8). All rates/rules flow through here — never hardcoded.
class ConfigService {
  ConfigService(this._db, {required this.storeId});

  final AppDatabase _db;
  final String storeId;

  Future<String?> getString(String key) async {
    final row = await _db.customSelect(
      'SELECT value FROM settings WHERE store_id = ? AND key = ? LIMIT 1',
      variables: [Variable<String>(storeId), Variable<String>(key)],
    ).getSingleOrNull();
    return row?.read<String>('value');
  }

  Future<int?> getInt(String key) async {
    final v = await getString(key);
    return v == null ? null : int.tryParse(v);
  }

  Future<bool?> getBool(String key) async {
    final v = await getString(key);
    if (v == null) return null;
    return v == '1' || v.toLowerCase() == 'true';
  }

  /// Upsert a config value by (store_id, key).
  Future<void> setString(String key, String value) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final updated = await _db.customUpdate(
      'UPDATE settings SET value = ?, updated_at = ? WHERE store_id = ? AND key = ?',
      variables: [
        Variable<String>(value),
        Variable<String>(now),
        Variable<String>(storeId),
        Variable<String>(key),
      ],
      updates: {_db.settings},
    );
    if (updated == 0) {
      await _db.customInsert(
        'INSERT INTO settings (id, store_id, key, value, created_at, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        variables: [
          Variable<String>(Ids.newId()),
          Variable<String>(storeId),
          Variable<String>(key),
          Variable<String>(value),
          Variable<String>(now),
          Variable<String>(now),
        ],
        updates: {_db.settings},
      );
    }
  }

  /// Seed any missing placeholder config rows (first-run onboarding helper).
  Future<void> seedMissing(Map<String, String> placeholders) async {
    for (final entry in placeholders.entries) {
      if (await getString(entry.key) == null) {
        await setString(entry.key, entry.value);
      }
    }
  }
}

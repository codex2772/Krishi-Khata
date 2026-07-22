import 'core/config/config_keys.dart';
import 'core/config/config_service.dart';
import 'core/ids/id_generator.dart';
import 'core/util/time.dart';
import 'data/local/database.dart';

/// Ensures a single store exists locally and returns its id. Single-store today,
/// but store_id is threaded everywhere for multi-store later (CLAUDE.md §7).
Future<String> ensureLocalStore(AppDatabase db) async {
  final existing = await (db.select(db.stores)..limit(1)).getSingleOrNull();
  if (existing != null) return existing.id;

  final id = Ids.newId();
  final now = nowIso();
  await db.into(db.stores).insert(StoresCompanion.insert(
        id: id,
        name: 'My Krishi Kendra',
        // Pilot shop's confirmed scheme. The authoritative flag billing reads is
        // the `settings` config key (CLAUDE.md §8); this column is kept in step.
        gstScheme: 'composition',
        createdAt: now,
        updatedAt: now,
      ));
  return id;
}

/// Seeds placeholder config for a store on first run (rates are placeholders to
/// confirm, never hardcoded — CLAUDE.md §8).
Future<ConfigService> bootstrapConfig(AppDatabase db, String storeId) async {
  final config = ConfigService(db, storeId: storeId);
  await config.seedMissing(kSeedConfigPlaceholders);
  return config;
}

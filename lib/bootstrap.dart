import 'core/config/config_keys.dart';
import 'core/config/config_service.dart';
import 'core/ids/id_generator.dart';
import 'core/util/time.dart';
import 'data/local/database.dart';
import 'features/staff/data/role_repository.dart';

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

/// Seeds the PLACEHOLDER role → permission matrix for a store, the same way
/// [bootstrapConfig] seeds placeholder rates (CLAUDE.md §8).
///
/// Note this does NOT create any staff. A store with a seeded matrix and no
/// staff rows still runs in single-user mode — the matrix is only consulted once
/// somebody is signed in. That ordering is what keeps "existing behaviour with
/// no staff configured" intact.
///
/// The server seeds the identical matrix from a trigger on `stores`
/// (supabase/migrations/0005); both are idempotent, and a duplicate row is
/// impossible — the matrix is unique on (store_id, role, permission).
Future<RoleRepository> bootstrapRoles(AppDatabase db, String storeId) async {
  final roles = RoleRepository(db, storeId: storeId);
  await roles.seedMissing();
  return roles;
}

import 'package:drift/drift.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';

/// Reads and edits the role → permission matrix in `role_permissions`
/// (CLAUDE.md §8: no business rule is hardcoded — including "what may a biller
/// do").
///
/// The same rows are what Postgres `has_perm()` consults, so a grant made here
/// changes what the SERVER refuses once it syncs, not only what the UI shows.
/// That is the whole reason the matrix is a synced table rather than a constant.
class RoleRepository {
  RoleRepository(this._db, {required this.storeId});

  final AppDatabase _db;
  final String storeId;

  /// Every permission held by [role].
  Future<Set<String>> permissionsFor(String role) async {
    final rows = await (_db.select(_db.rolePermissions)
          ..where((t) => t.storeId.equals(storeId) & t.role.equals(role)))
        .get();
    return {for (final r in rows) r.permission};
  }

  /// The whole matrix, role → permissions. Used by the role-matrix editor and
  /// by tests that assert the seeded defaults.
  Future<Map<String, Set<String>>> matrix() async {
    final rows = await (_db.select(_db.rolePermissions)
          ..where((t) => t.storeId.equals(storeId)))
        .get();
    final out = <String, Set<String>>{};
    for (final r in rows) {
      (out[r.role] ??= <String>{}).add(r.permission);
    }
    return out;
  }

  /// Live matrix, so a permission revoked on one screen re-gates the rest of the
  /// app without a restart.
  Stream<Map<String, Set<String>>> watchMatrix() {
    return (_db.select(_db.rolePermissions)
          ..where((t) => t.storeId.equals(storeId)))
        .watch()
        .map((rows) {
      final out = <String, Set<String>>{};
      for (final r in rows) {
        (out[r.role] ??= <String>{}).add(r.permission);
      }
      return out;
    });
  }

  /// Grant [permission] to [role] (idempotent).
  Future<void> grant(String role, String permission) async {
    final existing = await (_db.select(_db.rolePermissions)
          ..where((t) =>
              t.storeId.equals(storeId) &
              t.role.equals(role) &
              t.permission.equals(permission)))
        .getSingleOrNull();
    if (existing != null) return;

    final now = nowIso();
    await _db.into(_db.rolePermissions).insert(RolePermissionsCompanion.insert(
          id: Ids.newId(),
          storeId: storeId,
          role: role,
          permission: permission,
          createdAt: now,
          updatedAt: now,
        ));
  }

  /// Revoke [permission] from [role]. A plain DELETE: `role_permissions` is
  /// configuration, not a ledger — there is nothing historical to preserve about
  /// a grant that no longer applies.
  Future<void> revoke(String role, String permission) async {
    await (_db.delete(_db.rolePermissions)
          ..where((t) =>
              t.storeId.equals(storeId) &
              t.role.equals(role) &
              t.permission.equals(permission)))
        .go();
  }

  Future<void> setGranted(String role, String permission, bool granted) =>
      granted ? grant(role, permission) : revoke(role, permission);

  /// Seed the PLACEHOLDER matrix on first run, exactly as
  /// `ConfigService.seedMissing` seeds placeholder rates. Only fills what is
  /// absent, so a shop's edits are never overwritten — including a deliberate
  /// revoke, because a role that already has *some* rows is left alone entirely.
  Future<void> seedMissing({
    Map<String, List<String>> defaults = kSeedRolePermissions,
  }) async {
    final current = await matrix();
    for (final entry in defaults.entries) {
      if ((current[entry.key] ?? const <String>{}).isNotEmpty) continue;
      for (final permission in entry.value) {
        await grant(entry.key, permission);
      }
    }
  }
}

import 'package:drift/drift.dart';

// Staff, roles and the role matrix (CLAUDE.md §6/§7). Master tables: they carry
// deleted_at and are edited in place, unlike the ledgers.
//
// Keep columns in lockstep with lib/data/sync/powersync_schema.dart and
// supabase/migrations/0005_staff_and_roles.sql.

/// A person who uses the shop laptop. Roster + local sign-in credential +
/// the identity every ledger row is attributed to.
///
/// NOTE: a staff row is NOT an account. Accounts are Supabase auth users, listed
/// in `store_users`, and that is where the SERVER reads a role from. [authUserId]
/// links the two when a staff member has their own cloud login; it is null for
/// the common case of several people sharing one signed-in laptop. The
/// consequence — the server sees the laptop's role, not the PIN-switched one —
/// is the central honesty point of docs/DECISIONS.md §24.
class Staff extends Table {
  @override
  String get tableName => 'staff';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();

  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();

  /// 'owner' | 'biller' | 'viewer' — or anything else the shop puts in
  /// `role_permissions`. Free text on purpose: the matrix is data (§8).
  TextColumn get role => text()();

  /// Inactive staff stay in the table (their old rows are still attributed to
  /// them) but cannot sign in. Deactivating is not deleting.
  BoolColumn get isActive =>
      boolean().named('is_active').withDefault(const Constant(true))();

  /// PBKDF2-HMAC-SHA256 of the local PIN/password, plus its salt. Null when the
  /// shop has not set a PIN for this person — they then appear in the switch
  /// list and are selected without a challenge, which is a real (and documented)
  /// choice for a one-room shop where the laptop never leaves the counter.
  TextColumn get pinHash => text().named('pin_hash').nullable()();
  TextColumn get pinSalt => text().named('pin_salt').nullable()();

  /// Supabase `auth.users.id`, when this person has their own cloud login.
  TextColumn get authUserId => text().named('auth_user_id').nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The role → permission matrix, as DATA (CLAUDE.md §8).
///
/// One row per (role, permission) that the role holds. Store-scoped, so two
/// shops on the same server can disagree about what a "biller" may do, and
/// synced, so the device and the server read the same matrix. The seed in
/// `core/auth/permissions.dart` is a placeholder to confirm, exactly like the
/// GST rate — never truth.
///
/// This is also what the Postgres policies consult: `public.has_perm()` resolves
/// the caller's `store_users.role` against these rows, so editing the matrix
/// changes what the SERVER refuses, not just what the UI hides.
class RolePermissions extends Table {
  @override
  String get tableName => 'role_permissions';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();

  TextColumn get role => text()();

  /// A [Perm] constant, e.g. 'payment.record'.
  TextColumn get permission => text()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();

  @override
  Set<Column> get primaryKey => {id};
}

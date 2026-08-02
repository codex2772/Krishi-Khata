// Domain vocabulary for staff, roles and permissions. Values are stored as text
// in the DB; UI labels come from ARB, never from these raw strings
// (CLAUDE.md §9).
//
// IMPORTANT (CLAUDE.md §8): the role → permission MATRIX is **not** hardcoded.
// It lives in the store-scoped, synced `role_permissions` table and is read at
// runtime by `RoleRepository`. The maps below are PLACEHOLDER SEEDS a shop
// confirms during onboarding — the same status as the GST rate in
// `kSeedConfigPlaceholders`. What *is* fixed in code is the permission
// vocabulary: adding a new capability is a code change (it has to be, something
// must check it), but who holds it never is.

/// The capabilities a role can hold. One constant per thing the app refuses to
/// do without permission — deliberately verb-shaped, not screen-shaped, because
/// the Postgres policies gate table writes and know nothing about screens.
abstract final class Perm {
  /// Ring up a bill (writes `sales`, `sale_items`, a `sale_out` movement, and a
  /// khata DEBIT for the credit portion).
  static const saleRecord = 'sale.record';

  /// Receive stock: purchases, batches, opening stock (`purchase_in`).
  static const stockIn = 'stock.in';

  /// Manual stock correction (`adjustment` movement).
  static const stockAdjust = 'stock.adjust';

  /// Write off expired/damaged stock (`write_off` movement).
  static const stockWriteOff = 'stock.write_off';

  /// Open the Khata section: the customer list and the per-customer statement.
  ///
  /// Note this is the *section* permission. At the database level it is not the
  /// only way to reach `ledger_entries`, because [reportsView] also has to read
  /// those rows — every khata report is derived from them. That divergence is
  /// deliberate and documented in docs/DECISIONS.md §24.
  static const khataView = 'khata.view';

  /// Carry in an opening udhaar balance (`opening` ledger entry).
  static const khataOpening = 'khata.opening';

  /// Receive money against a customer's khata (`payments` + a CREDIT entry).
  static const paymentRecord = 'payment.record';

  /// Correct a ledger by appending a reversing/adjustment entry. Note this is
  /// the permission to *append a correction*, never to edit history — nothing
  /// grants that (CLAUDE.md §4).
  static const ledgerReverse = 'ledger.reverse';

  /// Create/edit customers.
  static const customerManage = 'customer.manage';

  /// Create/edit products, and edit suppliers.
  static const productManage = 'product.manage';

  /// Pay a distributor (`supplier_payments` + a supplier-ledger payment).
  static const supplierPay = 'supplier.pay';

  /// Read reports (day book, outstanding, aging, near-expiry, FCO register).
  static const reportsView = 'reports.view';

  /// Change settings, licences, printer/backup configuration.
  static const settingsManage = 'settings.manage';

  /// Restore the database from a snapshot — the most destructive action there
  /// is, so it is its own permission rather than riding on [settingsManage].
  static const backupRestore = 'backup.restore';

  /// Add/edit staff, change roles, and edit the role matrix itself.
  static const staffManage = 'staff.manage';

  /// Give and settle staff salary advances (Part 2's fourth ledger).
  static const staffAdvanceManage = 'staff_advance.manage';

  /// Every permission the code knows how to check. Order is the order the role
  /// matrix screen lists them in.
  static const all = <String>[
    saleRecord,
    stockIn,
    stockAdjust,
    stockWriteOff,
    khataView,
    khataOpening,
    paymentRecord,
    ledgerReverse,
    customerManage,
    productManage,
    supplierPay,
    reportsView,
    settingsManage,
    backupRestore,
    staffManage,
    staffAdvanceManage,
  ];
}

/// `staff.role` / `store_users.role` values. Three roles ship by default; the
/// column is free text so a shop can add its own (the matrix is data), but these
/// are the ones seeded and the ones the UI names.
abstract final class StaffRole {
  static const owner = 'owner';
  static const biller = 'biller';
  static const viewer = 'viewer';

  static const all = <String>[owner, biller, viewer];
}

/// PLACEHOLDER seed for the `role_permissions` table — the shop's to change.
///
/// * **owner** — everything, including settings, khata corrections, restore and
///   write-offs.
/// * **biller** — sells and receives stock, and can read the khata, but cannot
///   take money against it or correct it. That split is the point of the role:
///   the person at the counter should not be able to mark an udhaar as paid.
/// * **viewer** — reports only.
///
/// The viewer's single permission is the clearest case of the UI and the
/// database deliberately differing. A viewer has no `khata.view`, so the Khata
/// section is not in their rail at all — "reports only", as asked. But the
/// server still lets them SELECT `ledger_entries`, because the outstanding and
/// aging reports ARE those rows read a particular way (docs/DECISIONS.md §10);
/// there is no aggregate the server could hand them instead. Full reasoning and
/// the exact policy in docs/DECISIONS.md §24.
const Map<String, List<String>> kSeedRolePermissions = {
  StaffRole.owner: Perm.all,
  StaffRole.biller: [
    Perm.saleRecord,
    Perm.stockIn,
    Perm.khataView,
    Perm.customerManage,
    Perm.productManage,
    Perm.reportsView,
  ],
  StaffRole.viewer: [
    Perm.reportsView,
  ],
};

/// Thrown when the current staff member lacks a permission a write needs.
///
/// This is the LOCAL half of enforcement (CLAUDE.md architecture: the device DB
/// is the source of truth and is often the only thing present). It is an
/// in-process check on a shared laptop — honest gating, not a security boundary.
/// The security boundary is the Postgres RLS policy, and it only exists when a
/// server is reachable. docs/DECISIONS.md §24 spells the difference out.
class PermissionDenied implements Exception {
  const PermissionDenied(this.permission, {this.staffName});

  /// The [Perm] constant that was required.
  final String permission;

  /// Who was refused, when a staff member is signed in locally.
  final String? staffName;

  @override
  String toString() => 'PermissionDenied: '
      '${staffName ?? 'the current user'} lacks "$permission".';
}

/// Anything that can answer "who is doing this, and may they?".
///
/// Services depend on this narrow interface rather than on the session widget,
/// so a unit test can hand them a fixed actor. A null [staffId] means **no staff
/// is configured** — the single-user shop the app shipped as, where every action
/// is allowed and rows carry no attribution.
abstract class Actor {
  /// `staff.id` of whoever is acting, or null in single-user mode.
  String? get staffId;

  /// Display name, for error messages and the "recorded by" line.
  String? get staffName;

  /// True when [permission] is held. Always true in single-user mode.
  bool can(String permission);
}

/// The single-user actor: nobody is signed in, everything is permitted, and
/// nothing is attributed. This is what the app does today and what it keeps
/// doing for a shop that never opens the Staff screen.
class SingleUserActor implements Actor {
  const SingleUserActor();

  @override
  String? get staffId => null;

  @override
  String? get staffName => null;

  @override
  bool can(String permission) => true;
}

/// A fixed actor, for tests and for the staff-switch session's snapshot.
class StaffActor implements Actor {
  const StaffActor({
    required this.staffId,
    required this.staffName,
    required Set<String> permissions,
  }) : _permissions = permissions;

  @override
  final String? staffId;

  @override
  final String? staffName;

  final Set<String> _permissions;

  Set<String> get permissions => _permissions;

  @override
  bool can(String permission) => _permissions.contains(permission);
}

/// Throws [PermissionDenied] unless [actor] holds [permission].
///
/// Called at the top of every service method that writes something a role can be
/// refused. Keeping it a free function (rather than a mixin) means the check is
/// visible on the line where it happens.
void requirePermission(Actor actor, String permission) {
  if (!actor.can(permission)) {
    throw PermissionDenied(permission, staffName: actor.staffName);
  }
}

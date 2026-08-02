import 'package:flutter/foundation.dart';

import '../../data/local/database.dart';
import '../../features/staff/data/role_repository.dart';
import '../../features/staff/data/staff_repository.dart';
import 'permissions.dart';

/// Who is at the counter right now, and what they may do.
///
/// **Why this is separate from [SessionController].** They answer different
/// questions. `SessionController` owns the CLOUD session: is there a Supabase
/// login, should PowerSync connect. `StaffSession` owns the LOCAL one: which of
/// the four people who share this laptop is ringing up this bill. A shop
/// switches staff twenty times a day and signs into Supabase approximately
/// never, so tying the two together would mean a full sign-out/sign-in cycle per
/// bill — which is exactly the thing the shopkeeper asked us not to build.
///
/// Three states:
///   * **not configured** — no staff rows exist. [actor] is a [SingleUserActor]:
///     everything permitted, nothing attributed. This is what the app did before
///     staff existed and what it keeps doing for a shop that never opens the
///     Staff screen.
///   * **locked** — staff exist but nobody has signed in yet. The shell shows
///     the switch-user gate.
///   * **signed in** — [current] is set, [actor] carries their resolved
///     permission set.
///
/// The permission set is resolved ONCE at sign-in from the `role_permissions`
/// matrix and refreshed on [refreshPermissions], rather than queried per check:
/// a permission check happens on every keystroke-driven screen build, and a
/// database round-trip there would be felt on a cheap laptop.
class StaffSession extends ChangeNotifier implements Actor {
  StaffSession({
    required StaffRepository staff,
    required RoleRepository roles,
  })  : _staff = staff,
        _roles = roles;

  /// A session with no repositories behind it: permanently single-user. Used by
  /// tests and by any code path that has no database to hand.
  StaffSession.singleUser()
      : _staff = null,
        _roles = null;

  final StaffRepository? _staff;
  final RoleRepository? _roles;

  StaffData? _current;
  Set<String> _permissions = const {};
  bool _configured = false;

  /// The signed-in staff member, or null (single-user mode, or locked).
  StaffData? get current => _current;

  /// True when the shop has set up staff at all. Everything about gating and
  /// attribution hangs off this: false means behave exactly as before.
  bool get isConfigured => _configured;

  /// True when staff exist but nobody has signed in on this device yet.
  bool get isLocked => _configured && _current == null;

  @override
  String? get staffId => _current?.id;

  @override
  String? get staffName => _current?.name;

  /// The signed-in member's role, or null in single-user mode.
  String? get role => _current?.role;

  /// The resolved permission set. Empty while locked — a locked screen should
  /// offer nothing but the switch-user gate.
  Set<String> get permissions => _configured ? _permissions : {...Perm.all};

  /// The one question the rest of the app asks.
  ///
  /// In single-user mode this is always true, deliberately: a shop that has not
  /// told us who its staff are has not asked us to stop anyone.
  @override
  bool can(String permission) =>
      !_configured || _permissions.contains(permission);

  /// Read the roster at startup to decide which mode the app is in.
  Future<void> load() async {
    final staff = _staff;
    _configured = staff != null && await staff.isConfigured;
    if (!_configured) {
      _current = null;
      _permissions = const {};
    }
    notifyListeners();
  }

  /// Fast switch: verify the PIN and swap who is acting. No Supabase call, no
  /// sync reconnect, no app restart — the sync session belongs to the device,
  /// not to the person (docs/DECISIONS.md §24).
  Future<StaffSignInResult> signIn({
    required String staffId,
    String? pin,
  }) async {
    final staff = _staff;
    final roles = _roles;
    if (staff == null || roles == null) {
      throw StateError('This session is single-user; there is nobody to sign in.');
    }

    final result = await staff.signIn(staffId: staffId, pin: pin);
    if (!result.isOk) return result;

    _current = result.staff;
    _configured = true;
    _permissions = await roles.permissionsFor(result.staff!.role);
    notifyListeners();
    return result;
  }

  /// Step away from the counter. Staff stay configured, so the app locks rather
  /// than falling back to single-user mode.
  void signOut() {
    _current = null;
    _permissions = const {};
    notifyListeners();
  }

  /// Re-resolve the current member's permissions — after the role matrix is
  /// edited, or after their own role is changed.
  Future<void> refreshPermissions() async {
    final staff = _staff;
    final roles = _roles;
    final member = _current;
    if (staff == null || roles == null) return;
    if (member == null) {
      await load();
      return;
    }
    final fresh = await staff.getById(member.id);
    // Deactivated or deleted while signed in: drop them at the next refresh
    // rather than leaving a ghost with live permissions.
    if (fresh == null || fresh.deletedAt != null || !fresh.isActive) {
      signOut();
      return;
    }
    _current = fresh;
    _permissions = await roles.permissionsFor(fresh.role);
    notifyListeners();
  }
}

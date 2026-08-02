import 'package:drift/drift.dart';

import '../../../core/auth/pin_hasher.dart';
import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';

/// Fields the staff form edits. The PIN is handled separately ([StaffRepository.setPin])
/// so an edit of someone's phone number can never silently clear their PIN.
class StaffDraft {
  const StaffDraft({
    required this.name,
    required this.role,
    this.phone,
    this.isActive = true,
    this.authUserId,
  });

  final String name;
  final String role;
  final String? phone;
  final bool isActive;

  /// Supabase `auth.users.id`, when this person has their own cloud login.
  final String? authUserId;
}

/// Why a local sign-in attempt failed. Distinguished so the UI can say the true
/// thing — "this account is switched off" reads very differently from "wrong
/// PIN" to someone standing at a counter.
enum StaffSignInFailure { notFound, inactive, wrongPin }

/// The result of a local (PIN) sign-in attempt.
class StaffSignInResult {
  const StaffSignInResult.ok(this.staff)
      : failure = null,
        assert(staff != null);
  const StaffSignInResult.failed(this.failure) : staff = null;

  final StaffData? staff;
  final StaffSignInFailure? failure;

  bool get isOk => staff != null;
}

/// The staff master, plus the local PIN check.
///
/// "Local" is load-bearing: this authenticates a person against rows in the
/// device's own SQLite, with no network involved. On a shared shop laptop that
/// is the only thing available for the twenty user-switches a day, and it is
/// gating, not security — see docs/DECISIONS.md §24.
class StaffRepository {
  StaffRepository(this._db, {required this.storeId, PinHasher? hasher})
      : _hasher = hasher ?? const PinHasher();

  final AppDatabase _db;
  final String storeId;
  final PinHasher _hasher;

  /// Minimum PIN length. Four digits is what a shopkeeper will actually use;
  /// refusing anything shorter stops a one-digit "PIN" that is no gate at all.
  static const minPinLength = 4;

  /// True when the shop has set up any staff at all. False means the app runs in
  /// its original single-user mode: no switching, no gating, no attribution.
  Future<bool> get isConfigured async => (await activeStaff()).isNotEmpty;

  Future<List<StaffData>> activeStaff() => (_db.select(_db.staff)
        ..where((t) =>
            t.storeId.equals(storeId) &
            t.deletedAt.isNull() &
            t.isActive.equals(true))
        ..orderBy([(t) => OrderingTerm(expression: t.name)]))
      .get();

  /// Everyone, including deactivated members — the roster screen shows both.
  Stream<List<StaffData>> watchAll() => (_db.select(_db.staff)
        ..where((t) => t.storeId.equals(storeId) & t.deletedAt.isNull())
        ..orderBy([
          (t) => OrderingTerm(expression: t.isActive, mode: OrderingMode.desc),
          (t) => OrderingTerm(expression: t.name),
        ]))
      .watch();

  Stream<List<StaffData>> watchActive() => (_db.select(_db.staff)
        ..where((t) =>
            t.storeId.equals(storeId) &
            t.deletedAt.isNull() &
            t.isActive.equals(true))
        ..orderBy([(t) => OrderingTerm(expression: t.name)]))
      .watch();

  Future<StaffData?> getById(String id) =>
      (_db.select(_db.staff)..where((t) => t.id.equals(id)))
          .getSingleOrNull();

  /// Create a staff member. [pin] is optional: a shop can add someone now and
  /// give them a PIN later.
  Future<String> create(StaffDraft d, {String? pin}) async {
    final id = Ids.newId();
    final now = nowIso();
    final salt = pin == null ? null : _hasher.newSalt();

    await _db.into(_db.staff).insert(StaffCompanion.insert(
          id: id,
          storeId: storeId,
          name: d.name.trim(),
          role: d.role,
          createdAt: now,
          updatedAt: now,
          phone: Value(d.phone),
          isActive: Value(d.isActive),
          authUserId: Value(d.authUserId),
          pinSalt: Value(salt),
          pinHash: Value(pin == null ? null : _requireValidPin(pin, salt!)),
        ));
    return id;
  }

  /// Edit a staff member. Deliberately does not touch the PIN — see [setPin].
  Future<void> update(String id, StaffDraft d) async {
    await (_db.update(_db.staff)..where((t) => t.id.equals(id))).write(
      StaffCompanion(
        name: Value(d.name.trim()),
        role: Value(d.role),
        phone: Value(d.phone),
        isActive: Value(d.isActive),
        authUserId: Value(d.authUserId),
        updatedAt: Value(nowIso()),
      ),
    );
  }

  /// Set or replace someone's PIN. A fresh salt every time, so the same PIN set
  /// twice does not produce the same stored hash.
  Future<void> setPin(String id, String pin) async {
    final salt = _hasher.newSalt();
    await (_db.update(_db.staff)..where((t) => t.id.equals(id))).write(
      StaffCompanion(
        pinSalt: Value(salt),
        pinHash: Value(_requireValidPin(pin, salt)),
        updatedAt: Value(nowIso()),
      ),
    );
  }

  Future<void> clearPin(String id) async {
    await (_db.update(_db.staff)..where((t) => t.id.equals(id))).write(
      StaffCompanion(
        pinSalt: const Value(null),
        pinHash: const Value(null),
        updatedAt: Value(nowIso()),
      ),
    );
  }

  /// Deactivate rather than delete. Their name still appears on every row they
  /// ever wrote — attribution outlives employment, which is the point of
  /// recording it.
  Future<void> setActive(String id, bool active) async {
    await (_db.update(_db.staff)..where((t) => t.id.equals(id))).write(
      StaffCompanion(
        isActive: Value(active),
        updatedAt: Value(nowIso()),
      ),
    );
  }

  /// Soft-delete (master table, CLAUDE.md §6). The ledger rows they wrote keep
  /// pointing at the id; the statement falls back to showing nothing rather than
  /// a wrong name.
  Future<void> softDelete(String id) async {
    final now = nowIso();
    await (_db.update(_db.staff)..where((t) => t.id.equals(id))).write(
      StaffCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
  }

  /// Local sign-in. Returns the staff row on success, or why it failed.
  ///
  /// An INACTIVE member is refused before the PIN is even checked: switching
  /// someone off has to mean they cannot get in, whether or not they still
  /// remember the digits.
  Future<StaffSignInResult> signIn({
    required String staffId,
    String? pin,
  }) async {
    final member = await getById(staffId);
    if (member == null || member.deletedAt != null) {
      return const StaffSignInResult.failed(StaffSignInFailure.notFound);
    }
    if (!member.isActive) {
      return const StaffSignInResult.failed(StaffSignInFailure.inactive);
    }

    final hash = member.pinHash;
    final salt = member.pinSalt;
    if (hash == null || salt == null) {
      // No PIN set: selecting the name is the whole sign-in. A one-room shop
      // where the laptop never leaves the counter runs this way on purpose.
      return StaffSignInResult.ok(member);
    }
    if (pin == null ||
        !_hasher.verify(pin: pin, salt: salt, encodedHash: hash)) {
      return const StaffSignInResult.failed(StaffSignInFailure.wrongPin);
    }
    return StaffSignInResult.ok(member);
  }

  /// Names for the attribution line, keyed by staff id. One query for a whole
  /// statement or day book rather than one per row.
  Future<Map<String, String>> namesById() async {
    final rows = await (_db.select(_db.staff)
          ..where((t) => t.storeId.equals(storeId)))
        .get();
    return {for (final r in rows) r.id: r.name};
  }

  String _requireValidPin(String pin, String salt) {
    if (pin.length < minPinLength) {
      throw ArgumentError(
          'A PIN must be at least $minPinLength characters long.');
    }
    return _hasher.hash(pin, salt);
  }
}

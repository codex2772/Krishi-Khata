import 'package:drift/drift.dart';

import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../domain/licence.dart';

class LicenceDraft {
  const LicenceDraft({
    required this.type,
    required this.number,
    this.issuingAuthority,
    this.issuedDate,
    this.expiryDate,
  });

  final String type;
  final String number;
  final String? issuingAuthority;
  final String? issuedDate;
  final String? expiryDate;
}

/// A licence with its computed urgency — derived on read, never stored.
class LicenceStatus {
  const LicenceStatus({
    required this.licence,
    required this.urgency,
    required this.daysLeft,
  });

  final License licence;
  final LicenceUrgency urgency;

  /// Null when no expiry date is recorded; negative once lapsed.
  final int? daysLeft;

  bool get isExpired => urgency == LicenceUrgency.expired;
  bool get alerting => isAlerting(urgency);
  bool get hasNoExpiry => daysLeft == null;
}

/// Licence master CRUD plus the expiry read model.
///
/// The `licenses` table has existed since Phase 0 with no feature code at all;
/// this is the first thing that writes or reads it.
class LicenceRepository {
  LicenceRepository(this._db, {required this.storeId});

  final AppDatabase _db;
  final String storeId;

  Future<String> create(LicenceDraft d) async {
    final id = Ids.newId();
    final now = nowIso();
    await _db.into(_db.licenses).insert(LicensesCompanion.insert(
          id: id,
          storeId: storeId,
          type: d.type,
          number: d.number.trim(),
          createdAt: now,
          updatedAt: now,
          issuingAuthority: Value(_blank(d.issuingAuthority)),
          issuedDate: Value(_blank(d.issuedDate)),
          expiryDate: Value(_blank(d.expiryDate)),
        ));
    return id;
  }

  Future<void> update(String id, LicenceDraft d) async {
    await (_db.update(_db.licenses)..where((l) => l.id.equals(id))).write(
      LicensesCompanion(
        type: Value(d.type),
        number: Value(d.number.trim()),
        issuingAuthority: Value(_blank(d.issuingAuthority)),
        issuedDate: Value(_blank(d.issuedDate)),
        expiryDate: Value(_blank(d.expiryDate)),
        updatedAt: Value(nowIso()),
      ),
    );
  }

  /// Soft-delete (master table — CLAUDE.md §6).
  Future<void> softDelete(String id) async {
    await (_db.update(_db.licenses)..where((l) => l.id.equals(id)))
        .write(LicensesCompanion(deletedAt: Value(nowIso())));
  }

  Future<List<License>> all() => (_db.select(_db.licenses)
        ..where((l) => l.storeId.equals(storeId) & l.deletedAt.isNull())
        ..orderBy([(l) => OrderingTerm(expression: l.expiryDate)]))
      .get();

  /// Every licence with its urgency, most urgent first.
  Future<List<LicenceStatus>> statuses({String? asOf}) async {
    final today = asOf ?? todayDate();
    final list = [
      for (final l in await all())
        LicenceStatus(
          licence: l,
          urgency: licenceUrgency(l.expiryDate, asOf: today),
          daysLeft: daysUntilExpiry(l.expiryDate, asOf: today),
        ),
    ];
    // Expired first, then soonest to expire. A licence with no expiry recorded
    // sorts last — it is a data gap, not an emergency.
    list.sort((a, b) {
      final byUrgency = b.urgency.index.compareTo(a.urgency.index);
      if (byUrgency != 0) return byUrgency;
      return (a.daysLeft ?? 1 << 30).compareTo(b.daysLeft ?? 1 << 30);
    });
    return list;
  }

  /// Only the licences worth putting in front of the shopkeeper today.
  Future<List<LicenceStatus>> alerts({String? asOf}) async =>
      (await statuses(asOf: asOf)).where((s) => s.alerting).toList();

  /// Whether the shop may currently sell pesticides.
  ///
  /// Returns false only when a pesticide licence exists AND has lapsed. A shop
  /// that has recorded no pesticide licence at all is a data gap, not a proven
  /// offence — billing says nothing rather than crying wolf on every sale.
  Future<bool> pesticideLicenceExpired({String? asOf}) async {
    final today = asOf ?? todayDate();
    final pesticide =
        (await all()).where((l) => l.type == LicenceType.pesticide).toList();
    if (pesticide.isEmpty) return false;
    // Any valid one is enough.
    return pesticide.every((l) =>
        licenceUrgency(l.expiryDate, asOf: today) == LicenceUrgency.expired);
  }

  static String? _blank(String? v) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? null : t;
  }
}

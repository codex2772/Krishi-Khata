/// Licence vocabulary and the expiry-urgency rule. Values are stored as text;
/// UI labels come from ARB, never from these raw strings (CLAUDE.md §9).
library;

/// `licenses.type`. A Krishi Kendra typically holds all three.
class LicenceType {
  const LicenceType._();

  static const fertilizer = 'fertilizer';
  static const pesticide = 'pesticide';
  static const seed = 'seed';

  static const all = [fertilizer, pesticide, seed];
}

/// How close a licence is to being a problem.
///
/// Trading on a lapsed licence is an offence, so this escalates rather than
/// being a single yes/no: a shopkeeper needs warning while there is still time
/// to renew, and needs to be unmissable once there is not.
enum LicenceUrgency {
  /// More than 60 days left, or no expiry recorded.
  ok,

  /// 60 days or fewer — start the renewal paperwork.
  within60,

  /// 30 days or fewer.
  within30,

  /// 7 days or fewer — this is about to become illegal to trade on.
  within7,

  /// Past its expiry date. Trading now is an offence.
  expired,
}

/// Thresholds in days, loudest first. Kept here so the ladder is stated once.
const _ladder = <(int, LicenceUrgency)>[
  (7, LicenceUrgency.within7),
  (30, LicenceUrgency.within30),
  (60, LicenceUrgency.within60),
];

/// Urgency for a licence expiring on [expiryDate] (`YYYY-MM-DD`), as at [asOf].
///
/// Boundaries are inclusive: exactly 7 days out is [LicenceUrgency.within7],
/// exactly 60 is [LicenceUrgency.within60]. Day zero — expiring today — is
/// still `within7`, not expired: the licence is valid until the day ends.
LicenceUrgency licenceUrgency(String? expiryDate, {required String asOf}) {
  if (expiryDate == null || expiryDate.trim().isEmpty) {
    // Nothing recorded is not the same as nothing wrong; the list shows these
    // separately so the shop can fill the date in.
    return LicenceUrgency.ok;
  }
  final expiry = DateTime.tryParse(expiryDate);
  if (expiry == null) return LicenceUrgency.ok;

  final days = expiry.difference(DateTime.parse(asOf)).inDays;
  if (days < 0) return LicenceUrgency.expired;
  for (final (threshold, urgency) in _ladder) {
    if (days <= threshold) return urgency;
  }
  return LicenceUrgency.ok;
}

/// Days until expiry; negative once lapsed. Null when no expiry is recorded.
int? daysUntilExpiry(String? expiryDate, {required String asOf}) {
  if (expiryDate == null || expiryDate.trim().isEmpty) return null;
  final expiry = DateTime.tryParse(expiryDate);
  if (expiry == null) return null;
  return expiry.difference(DateTime.parse(asOf)).inDays;
}

/// True when this urgency should be shown on the dashboard rather than buried
/// in Settings. Anything inside 60 days is worth a shopkeeper's attention.
bool isAlerting(LicenceUrgency u) => u != LicenceUrgency.ok;

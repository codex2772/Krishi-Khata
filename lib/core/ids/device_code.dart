import 'dart:math';

import '../config/config_keys.dart';
import '../config/config_service.dart';

/// A short, stable per-device code for offline-safe invoice numbers (CLAUDE.md
/// §10): `<prefix>-<deviceCode>-<seq>`. Two offline devices never collide on the
/// invoice number because their `deviceCode` differs, with no coordination.
class DeviceCode {
  const DeviceCode._();

  /// Crockford-style base32 without ambiguous glyphs (no I, L, O, U), so a code
  /// read off a printed bill can't be mis-transcribed.
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  /// Generate a random 4-char code (≈ 1M space — ample for the single/low
  /// device-count reality of one shop).
  static String generate([Random? random]) {
    final r = random ?? Random.secure();
    return List.generate(4, (_) => _alphabet[r.nextInt(_alphabet.length)])
        .join();
  }
}

/// Ensures this device has a stable code for offline-safe invoice numbers (§10),
/// generating one on first run.
///
/// NOTE: for now the code lives in the synced `settings` table, following the
/// pre-existing [ConfigKeys.deviceCode] design. True multi-device operation
/// should move it to a device-local, non-synced store so two devices keep
/// distinct codes; MVP is single-device, so this is sufficient today.
Future<String> ensureDeviceCode(ConfigService config) async {
  final existing = await config.getString(ConfigKeys.deviceCode);
  if (existing != null && existing.isNotEmpty) return existing;
  final code = DeviceCode.generate();
  await config.setString(ConfigKeys.deviceCode, code);
  return code;
}

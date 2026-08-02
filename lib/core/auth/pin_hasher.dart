import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Hashes the local sign-in secret (a 4–6 digit PIN, or a longer password) with
/// **PBKDF2-HMAC-SHA256** and a per-staff random salt.
///
/// Why not a plain SHA-256: a 4-digit PIN has 10,000 possible values. An
/// unstretched hash of it is decoration — anyone with the database file tries
/// all ten thousand instantly. Iterating makes that cost real. It does not make
/// a 4-digit PIN *strong*; nothing can. It makes the stored form worth storing.
///
/// Why not bcrypt/argon2: both would be a native dependency on a Windows target
/// that has never been built (docs/STATUS.md §2). PBKDF2 rides on `crypto`,
/// which is already in the dependency graph and is pure Dart.
///
/// **What this is and is not.** This protects the PIN *at rest* on a shared shop
/// laptop. It is not authentication against a server — the server knows nothing
/// about PINs, it knows Supabase sessions and `store_users` rows. See
/// docs/DECISIONS.md §24 for where the two halves meet.
class PinHasher {
  const PinHasher({this.iterations = defaultIterations});

  /// Cost factor. Chosen for a cheap Windows laptop where a user switch must
  /// still feel instant: ~50 ms of work is unnoticeable to a shopkeeper and
  /// turns an exhaustive 10,000-PIN sweep into minutes rather than an eye-blink.
  /// Stored alongside every hash so it can be raised later without invalidating
  /// existing PINs.
  static const defaultIterations = 100000;

  static const _saltBytes = 16;
  static const _keyBytes = 32;

  final int iterations;

  static final _random = Random.secure();

  /// A fresh random salt, base64-encoded for the text column.
  String newSalt() {
    final bytes = Uint8List(_saltBytes);
    for (var i = 0; i < _saltBytes; i++) {
      bytes[i] = _random.nextInt(256);
    }
    return base64Encode(bytes);
  }

  /// Derive the stored hash for [pin] under [salt]. Encoded as
  /// `pbkdf2$sha256$<iterations>$<base64 key>` so the parameters travel with
  /// the hash and a future cost bump is a migration-free change.
  String hash(String pin, String salt) {
    final key = _pbkdf2(
      password: utf8.encode(pin),
      salt: base64Decode(salt),
      iterations: iterations,
      keyLength: _keyBytes,
    );
    return 'pbkdf2\$sha256\$$iterations\$${base64Encode(key)}';
  }

  /// True when [pin] reproduces [encodedHash] under [salt]. Re-reads the
  /// iteration count from the hash so PINs set under an older cost still verify.
  bool verify({
    required String pin,
    required String salt,
    required String encodedHash,
  }) {
    final parts = encodedHash.split(r'$');
    if (parts.length != 4 || parts[0] != 'pbkdf2' || parts[1] != 'sha256') {
      return false;
    }
    final rounds = int.tryParse(parts[2]);
    if (rounds == null || rounds <= 0) return false;

    final Uint8List expected;
    final Uint8List saltBytes;
    try {
      expected = base64Decode(parts[3]);
      saltBytes = base64Decode(salt);
    } on FormatException {
      return false;
    }

    final actual = _pbkdf2(
      password: utf8.encode(pin),
      salt: saltBytes,
      iterations: rounds,
      keyLength: expected.length,
    );
    return _constantTimeEquals(actual, expected);
  }

  /// PBKDF2 (RFC 8018) over HMAC-SHA256. Written out rather than pulled from a
  /// package because it is fifteen lines and the alternative is another
  /// dependency on the sync-critical graph.
  static Uint8List _pbkdf2({
    required List<int> password,
    required List<int> salt,
    required int iterations,
    required int keyLength,
  }) {
    final hmac = Hmac(sha256, password);
    final out = Uint8List(keyLength);
    final blockCount = (keyLength / 32).ceil();
    var offset = 0;

    for (var block = 1; block <= blockCount; block++) {
      // U1 = HMAC(password, salt || INT32BE(block))
      final blockIndex = Uint8List(4)
        ..[0] = (block >> 24) & 0xff
        ..[1] = (block >> 16) & 0xff
        ..[2] = (block >> 8) & 0xff
        ..[3] = block & 0xff;
      var u = Uint8List.fromList(hmac.convert([...salt, ...blockIndex]).bytes);
      final acc = Uint8List.fromList(u);

      for (var i = 1; i < iterations; i++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (var j = 0; j < acc.length; j++) {
          acc[j] ^= u[j];
        }
      }

      final take = (keyLength - offset).clamp(0, acc.length);
      out.setRange(offset, offset + take, acc);
      offset += take;
    }
    return out;
  }

  /// Compares without an early exit, so a wrong PIN takes the same time however
  /// many leading digits it got right.
  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

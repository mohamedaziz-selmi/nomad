import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Salted PBKDF2-HMAC-SHA256 for passwords and recovery codes.
///
/// Stored as `pbkdf2_sha256$<iterations>$<salt>$<hash>` (base64), so the cost
/// can rise later without breaking existing accounts ([needsRehash]). Work runs
/// on a background isolate so the UI never stutters while it hashes.
class PasswordHasher {
  const PasswordHasher({this.iterations = 120000, this.inBackground = true});

  /// Tests use a low count and run inline.
  const PasswordHasher.fast() : iterations = 1000, inBackground = false;

  final int iterations;
  final bool inBackground;

  static const _scheme = 'pbkdf2_sha256';
  static final _random = Random.secure();

  Future<String> hash(String secret) {
    final salt = Uint8List.fromList(List.generate(16, (_) => _random.nextInt(256)));
    final n = iterations;
    return _run(() => '$_scheme\$$n\$${base64.encode(salt)}\$${base64.encode(_derive(secret, salt, n))}');
  }

  /// Constant-time compare. Unknown formats never match.
  Future<bool> verify(String secret, String encoded) {
    final parts = encoded.split(r'$');
    if (parts.length != 4 || parts[0] != _scheme) return Future.value(false);
    final n = int.tryParse(parts[1]);
    if (n == null || n < 1) return Future.value(false);
    final salt = base64.decode(parts[2]);
    final expected = base64.decode(parts[3]);
    return _run(() => _equal(_derive(secret, salt, n), expected));
  }

  bool needsRehash(String encoded) => encoded.split(r'$').elementAtOrNull(1) != '$iterations';

  Future<T> _run<T>(T Function() work) => inBackground ? Isolate.run(work) : Future.value(work());

  static Uint8List _derive(String secret, List<int> salt, int iterations) {
    final hmac = Hmac(sha256, utf8.encode(secret));
    var block = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
    final out = Uint8List.fromList(block);
    for (var i = 1; i < iterations; i++) {
      block = hmac.convert(block).bytes;
      for (var j = 0; j < out.length; j++) {
        out[j] ^= block[j];
      }
    }
    return out;
  }

  static bool _equal(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

/// Recovery codes and temporary passwords: 12 characters from Crockford's
/// base32 (no I, L, O or U), grouped `K7QF-3MZP-X2LD`. 60 bits of randomness.
abstract final class RecoveryCodes {
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static final _random = Random.secure();

  static String generate() {
    final chars = List.generate(12, (_) => _alphabet[_random.nextInt(_alphabet.length)]).join();
    return '${chars.substring(0, 4)}-${chars.substring(4, 8)}-${chars.substring(8)}';
  }

  /// What the person typed → canonical form: case, spaces and dashes don't
  /// matter, and the look-alikes O/I/L read as 0/1.
  static String normalize(String typed) {
    final upper = typed.toUpperCase().replaceAll(RegExp('[^0-9A-Z]'), '');
    return upper.replaceAll('O', '0').replaceAll(RegExp('[IL]'), '1');
  }
}

import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';

/// Encrypts travelers, companions and travel documents at rest (AES-256-GCM).
///
/// The key is derived (HKDF-SHA256, purpose `nomad.profile.records.v1`) from
/// the phone's data key, which the Android Keystore wraps (`nomad/lock`,
/// `MedicalLock.kt`). Care uses the same root key under its own name; the
/// derived Profile key is a different key.
///
/// Without a device key (desktop, tests without one) there is no cipher and
/// the traveler wallet stays off: nothing is ever stored in plain text.
class ProfileCipher {
  ProfileCipher._(List<int> key, List<int> lookupKey) : _key = SecretKeyData(key), _lookupKey = lookupKey;

  /// [rootKey] is 32 random bytes. Tests pass their own.
  factory ProfileCipher.fromRootKey(List<int> rootKey) {
    if (rootKey.length != 32) throw ArgumentError('The root key must be 32 bytes.');
    return ProfileCipher._(_hkdf(rootKey, 'nomad.profile.records.v1'), _hkdf(rootKey, 'nomad.profile.lookup.v1'));
  }

  final SecretKeyData _key;

  /// A separate key for duplicate lookups (keyed hashes of document numbers).
  final List<int> _lookupKey;
  static final _aes = DartAesGcm.with256bits();

  static const prefix = 'penc1:';

  static Future<ProfileCipher?> fromDevice() async {
    try {
      final key = await const MethodChannel('nomad/lock').invokeMethod<Uint8List>('dataKey');
      return key == null || key.length != 32 ? null : ProfileCipher.fromRootKey(key);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// HKDF-SHA256 (RFC 5869) for one 32-byte output block.
  static List<int> _hkdf(List<int> ikm, String info) {
    final prk = crypto.Hmac(crypto.sha256, utf8.encode('nomad-profile-salt')).convert(ikm).bytes;
    return crypto.Hmac(crypto.sha256, prk).convert([...utf8.encode(info), 1]).bytes;
  }

  Uint8List sealBytes(List<int> clear) {
    final box = _aes.encryptSync(clear, secretKeyData: _key, nonce: _aes.newNonce());
    return Uint8List.fromList(box.concatenation());
  }

  Uint8List openBytes(List<int> sealed) => Uint8List.fromList(
    _aes.decryptSync(
      SecretBox.fromConcatenation(sealed, nonceLength: _aes.nonceLength, macLength: _aes.macAlgorithm.macLength),
      secretKeyData: _key,
    ),
  );

  String seal(String clear) => '$prefix${base64.encode(sealBytes(utf8.encode(clear)))}';

  /// Throws if [stored] isn't a value this cipher sealed.
  String open(String stored) {
    if (!stored.startsWith(prefix)) throw const FormatException('Not an encrypted value.');
    return utf8.decode(openBytes(base64.decode(stored.substring(prefix.length))));
  }

  /// A keyed hash for finding duplicates without storing the value itself.
  String lookup(String value) => crypto.Hmac(crypto.sha256, _lookupKey).convert(utf8.encode(value)).toString();
}

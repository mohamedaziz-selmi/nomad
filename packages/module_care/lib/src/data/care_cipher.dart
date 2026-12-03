import 'dart:convert';

import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';

/// Encrypts Care's records at rest (AES-256-GCM, cahier NFR-S3 and §21's
/// field-level encryption): free text, names, numbers, photos and Iroh's
/// conversations. Category codes the database checks (blood type, severity,
/// status) stay readable. The key comes from the Android Keystore
/// (`MedicalLock.kt`) and needs no fingerprint: the SOS screen must read the
/// card at once.
class CareCipher {
  CareCipher(List<int> key) : _key = SecretKeyData(key);

  final SecretKeyData _key;
  static final _aes = DartAesGcm.with256bits();

  /// Marks an encrypted value (older, plain rows read as they are).
  static const prefix = 'enc1:';

  /// The phone's key, or null where there is none (tests, desktop).
  static Future<CareCipher?> fromDevice() async {
    try {
      final key = await const MethodChannel('nomad/lock').invokeMethod<Uint8List>('dataKey');
      return key == null || key.length != 32 ? null : CareCipher(key);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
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

  /// Encrypted values are opened; anything else is returned as it was.
  String open(String stored) =>
      stored.startsWith(prefix) ? utf8.decode(openBytes(base64.decode(stored.substring(prefix.length)))) : stored;

  static bool isSealed(Object? v) => v is String && v.startsWith(prefix);
}

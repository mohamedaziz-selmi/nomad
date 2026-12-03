import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';

/// Encrypts receipt photos at rest (AES-256-GCM). The key is derived
/// (HKDF-SHA256, purpose `nomad.events.receipts.v1`) from the phone's
/// Keystore-wrapped data key (`nomad/lock`), so it differs from Care's and
/// Profile's keys. Sealed files start with [magic]; anything else is a plain
/// file from before encryption and is read as it is.
class ReceiptCipher {
  ReceiptCipher._(List<int> key) : _key = SecretKeyData(key);

  factory ReceiptCipher.fromRootKey(List<int> rootKey) {
    if (rootKey.length != 32) throw ArgumentError('The root key must be 32 bytes.');
    final prk = crypto.Hmac(crypto.sha256, utf8.encode('nomad-events-salt')).convert(rootKey).bytes;
    return ReceiptCipher._(
      crypto.Hmac(crypto.sha256, prk).convert([...utf8.encode('nomad.events.receipts.v1'), 1]).bytes,
    );
  }

  final SecretKeyData _key;
  static final _aes = DartAesGcm.with256bits();

  /// "NRC1": NOMAD receipt, format 1.
  static const magic = [0x4E, 0x52, 0x43, 0x31];

  /// The phone's key, or null where there is none (tests, desktop).
  static Future<ReceiptCipher?> fromDevice() async {
    try {
      final key = await const MethodChannel('nomad/lock').invokeMethod<Uint8List>('dataKey');
      return key == null || key.length != 32 ? null : ReceiptCipher.fromRootKey(key);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static bool isSealed(List<int> bytes) =>
      bytes.length > magic.length && List.generate(magic.length, (i) => bytes[i] == magic[i]).every((b) => b);

  Uint8List seal(List<int> clear) {
    final box = _aes.encryptSync(clear, secretKeyData: _key, nonce: _aes.newNonce());
    return Uint8List.fromList([...magic, ...box.concatenation()]);
  }

  Uint8List open(List<int> stored) {
    if (!isSealed(stored)) return Uint8List.fromList(stored);
    return Uint8List.fromList(
      _aes.decryptSync(
        SecretBox.fromConcatenation(
          stored.sublist(magic.length),
          nonceLength: _aes.nonceLength,
          macLength: _aes.macAlgorithm.macLength,
        ),
        secretKeyData: _key,
      ),
    );
  }
}

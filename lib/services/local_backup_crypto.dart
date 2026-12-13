import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Authenticated encryption envelope for portable local backups.
/// Format: magic/version (5), PBKDF2 salt (16), GCM nonce (12),
/// authentication tag (16), then ciphertext.
class LocalBackupCrypto {
  LocalBackupCrypto._();

  static const _magic = <int>[0x41, 0x46, 0x42, 0x4B, 0x01];
  static const _saltLength = 16;
  static const _nonceLength = 12;
  static const _tagLength = 16;
  static const minimumPasswordLength = 12;

  static bool isEncrypted(List<int> bytes) {
    if (bytes.length < _magic.length) return false;
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  static Future<Uint8List> encrypt(
    List<int> clearText, {
    required String password,
  }) async {
    if (password.length < minimumPasswordLength) {
      throw ArgumentError('كلمة مرور النسخة الاحتياطية يجب ألا تقل عن 12 محرفاً.');
    }
    final random = Random.secure();
    final salt = List<int>.generate(_saltLength, (_) => random.nextInt(256));
    final nonce = List<int>.generate(_nonceLength, (_) => random.nextInt(256));
    final key = await _deriveKey(password, salt);
    final box = await AesGcm.with256bits().encrypt(
      clearText,
      secretKey: key,
      nonce: nonce,
    );
    return Uint8List.fromList([
      ..._magic,
      ...salt,
      ...nonce,
      ...box.mac.bytes,
      ...box.cipherText,
    ]);
  }

  static Future<Uint8List> decrypt(
    List<int> encrypted, {
    required String password,
  }) async {
    final headerLength = _magic.length + _saltLength + _nonceLength + _tagLength;
    if (!isEncrypted(encrypted) || encrypted.length < headerLength) {
      throw const FormatException('صيغة النسخة الاحتياطية المشفرة غير صالحة.');
    }
    var offset = _magic.length;
    final salt = encrypted.sublist(offset, offset += _saltLength);
    final nonce = encrypted.sublist(offset, offset += _nonceLength);
    final tag = encrypted.sublist(offset, offset += _tagLength);
    final cipherText = encrypted.sublist(offset);
    final key = await _deriveKey(password, salt);
    try {
      final clearText = await AesGcm.with256bits().decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
        secretKey: key,
      );
      return Uint8List.fromList(clearText);
    } on SecretBoxAuthenticationError {
      throw const FormatException('كلمة المرور غير صحيحة أو أن النسخة تعرضت للتعديل.');
    }
  }

  static Future<SecretKey> _deriveKey(String password, List<int> salt) {
    final kdf = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 310000,
      bits: 256,
    );
    return kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
  }
}

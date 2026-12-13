import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Authenticated encryption for attachment files at rest.
///
/// Each file has its own salt and nonce. The wrapping key is derived from the
/// high-entropy database key using HKDF and a domain-separated context string.
class LocalAttachmentCrypto {
  LocalAttachmentCrypto._();

  static const _magic = <int>[0x41, 0x46, 0x41, 0x54, 0x01]; // AFAT v1
  static const _saltLength = 16;
  static const _nonceLength = 12;
  static const _tagLength = 16;
  static const _context = 'asset-flow/attachments/v1';

  static bool isEncrypted(List<int> bytes) {
    if (bytes.length < _magic.length) return false;
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  static Future<Uint8List> encrypt(
    List<int> clearText, {
    required String databaseKey,
  }) async {
    final masterKey = _decodeKey(databaseKey);
    final random = Random.secure();
    final salt = List<int>.generate(_saltLength, (_) => random.nextInt(256));
    final nonce = List<int>.generate(_nonceLength, (_) => random.nextInt(256));
    final key = await _deriveKey(masterKey, salt);
    final box = await AesGcm.with256bits().encrypt(
      clearText,
      secretKey: key,
      nonce: nonce,
      aad: _magic,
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
    required String databaseKey,
  }) async {
    final headerLength = _magic.length + _saltLength + _nonceLength + _tagLength;
    if (!isEncrypted(encrypted) || encrypted.length < headerLength) {
      throw const FormatException('صيغة المرفق المشفر غير صالحة.');
    }
    final masterKey = _decodeKey(databaseKey);
    var offset = _magic.length;
    final salt = encrypted.sublist(offset, offset += _saltLength);
    final nonce = encrypted.sublist(offset, offset += _nonceLength);
    final tag = encrypted.sublist(offset, offset += _tagLength);
    final cipherText = encrypted.sublist(offset);
    final key = await _deriveKey(masterKey, salt);
    try {
      final clear = await AesGcm.with256bits().decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
        secretKey: key,
        aad: _magic,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const FormatException('مفتاح المرفق غير صحيح أو أن الملف تعرض للتعديل.');
    }
  }

  static List<int> _decodeKey(String value) {
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) {
      throw const FormatException('مفتاح تشفير المرفقات غير صالح.');
    }
    return List<int>.generate(
      32,
      (index) => int.parse(value.substring(index * 2, index * 2 + 2), radix: 16),
    );
  }

  static Future<SecretKey> _deriveKey(List<int> masterKey, List<int> salt) {
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    return hkdf.deriveKey(
      secretKey: SecretKey(masterKey),
      nonce: salt,
      info: utf8.encode(_context),
    );
  }
}

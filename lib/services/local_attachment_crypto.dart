import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Versioned authenticated encryption format for local attachment payloads.
///
/// The database master key is never used directly for file encryption. A
/// per-file random salt derives an independent AES-256-GCM key through HKDF.
class LocalAttachmentCrypto {
  LocalAttachmentCrypto._();

  static const _magic = <int>[0x41, 0x46, 0x41, 0x54, 0x54, 0x30, 0x30, 0x31]; // AFATT001
  static const _saltLength = 16;
  static const _nonceLength = 12;
  static const _tagLength = 16;
  static const _headerLength = 8 + _saltLength + _nonceLength + _tagLength;
  static const _keyInfo = 'asset-flow/local-attachment/aes-256-gcm/v1';

  static final _random = Random.secure();
  static final _aead = AesGcm.with256bits();
  static final _hkdf = Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  );

  static bool isEncrypted(List<int> bytes) {
    if (bytes.length < _headerLength) return false;
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  static Future<Uint8List> encrypt(
    List<int> clearBytes, {
    required String databaseKey,
  }) async {
    final masterKey = _decodeDatabaseKey(databaseKey);
    final salt = _randomBytes(_saltLength);
    final nonce = _randomBytes(_nonceLength);
    final derivedKey = await _hkdf.deriveKey(
      secretKey: SecretKeyData(masterKey),
      nonce: salt,
      info: utf8.encode(_keyInfo),
    );

    final box = await _aead.encrypt(
      clearBytes,
      secretKey: derivedKey,
      nonce: nonce,
      aad: _magic + salt,
    );

    return Uint8List.fromList(<int>[
      ..._magic,
      ...salt,
      ...nonce,
      ...box.mac.bytes,
      ...box.cipherText,
    ]);
  }

  static Future<Uint8List> decrypt(
    List<int> encryptedBytes, {
    required String databaseKey,
  }) async {
    if (!isEncrypted(encryptedBytes)) {
      throw const FormatException('صيغة المرفق المشفر غير معروفة أو تالفة.');
    }

    final masterKey = _decodeDatabaseKey(databaseKey);
    final saltStart = _magic.length;
    final nonceStart = saltStart + _saltLength;
    final tagStart = nonceStart + _nonceLength;
    final cipherStart = tagStart + _tagLength;
    final salt = encryptedBytes.sublist(saltStart, nonceStart);
    final nonce = encryptedBytes.sublist(nonceStart, tagStart);
    final tag = encryptedBytes.sublist(tagStart, cipherStart);
    final cipherText = encryptedBytes.sublist(cipherStart);

    final derivedKey = await _hkdf.deriveKey(
      secretKey: SecretKeyData(masterKey),
      nonce: salt,
      info: utf8.encode(_keyInfo),
    );

    try {
      final clear = await _aead.decrypt(
        SecretBox(
          cipherText,
          nonce: nonce,
          mac: Mac(tag),
        ),
        secretKey: derivedKey,
        aad: _magic + salt,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const FormatException(
        'فشل التحقق من سلامة المرفق أو أن مفتاح قاعدة البيانات غير صحيح.',
      );
    }
  }

  static List<int> _decodeDatabaseKey(String value) {
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) {
      throw const FormatException('مفتاح قاعدة البيانات غير صالح لتشفير المرفقات.');
    }
    return List<int>.generate(
      32,
      (index) => int.parse(value.substring(index * 2, index * 2 + 2), radix: 16),
    );
  }

  static Uint8List _randomBytes(int length) =>
      Uint8List.fromList(List<int>.generate(length, (_) => _random.nextInt(256)));
}

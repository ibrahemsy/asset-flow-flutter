import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_attachment_crypto.dart';

void main() {
  const key = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  const otherKey = 'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789';

  test('encrypts attachments and decrypts with the same database key', () async {
    final clear = List<int>.generate(4096, (index) => index % 251);
    final encrypted = await LocalAttachmentCrypto.encrypt(clear, databaseKey: key);

    expect(LocalAttachmentCrypto.isEncrypted(encrypted), isTrue);
    expect(encrypted, isNot(contains(0x53))); // Not a plaintext SQLite/file header.
    expect(
      await LocalAttachmentCrypto.decrypt(encrypted, databaseKey: key),
      clear,
    );
  });

  test('uses independent random salt and nonce for each file', () async {
    final first = await LocalAttachmentCrypto.encrypt([1, 2, 3], databaseKey: key);
    final second = await LocalAttachmentCrypto.encrypt([1, 2, 3], databaseKey: key);
    expect(first, isNot(second));
  });

  test('rejects a wrong database key', () async {
    final encrypted = await LocalAttachmentCrypto.encrypt([1, 2, 3], databaseKey: key);
    await expectLater(
      LocalAttachmentCrypto.decrypt(encrypted, databaseKey: otherKey),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects modified ciphertext', () async {
    final encrypted = await LocalAttachmentCrypto.encrypt([1, 2, 3], databaseKey: key);
    encrypted[encrypted.length - 1] ^= 0x01;
    await expectLater(
      LocalAttachmentCrypto.decrypt(encrypted, databaseKey: key),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects malformed database keys', () async {
    await expectLater(
      LocalAttachmentCrypto.encrypt([1], databaseKey: 'bad'),
      throwsA(isA<FormatException>()),
    );
  });
}

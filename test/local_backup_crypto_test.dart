import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_backup_crypto.dart';

void main() {
  test('encrypted backup round-trips and does not expose the source bytes', () async {
    final source = List<int>.generate(4096, (i) => i % 251);
    final encrypted = await LocalBackupCrypto.encrypt(
      source,
      password: 'Strong-Backup-Passphrase-2026',
    );

    expect(LocalBackupCrypto.isEncrypted(encrypted), isTrue);
    expect(encrypted, isNot(equals(source)));
    expect(
      await LocalBackupCrypto.decrypt(
        encrypted,
        password: 'Strong-Backup-Passphrase-2026',
      ),
      equals(source),
    );
  });

  test('wrong password and modified ciphertext are rejected', () async {
    final encrypted = await LocalBackupCrypto.encrypt(
      [1, 2, 3, 4, 5],
      password: 'Strong-Backup-Passphrase-2026',
    );

    await expectLater(
      LocalBackupCrypto.decrypt(encrypted, password: 'Wrong-Password-2026'),
      throwsFormatException,
    );

    final modified = [...encrypted];
    modified[modified.length - 1] ^= 0x01;
    await expectLater(
      LocalBackupCrypto.decrypt(
        modified,
        password: 'Strong-Backup-Passphrase-2026',
      ),
      throwsFormatException,
    );
  });

  test('rejects weak backup passwords and recognizes legacy ZIP payloads', () async {
    await expectLater(
      LocalBackupCrypto.encrypt([1], password: 'short'),
      throwsArgumentError,
    );
    expect(LocalBackupCrypto.isEncrypted([0x50, 0x4b, 0x03, 0x04]), isFalse);
  });
}

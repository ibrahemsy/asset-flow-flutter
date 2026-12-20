import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_attachment_crypto.dart';
import 'package:asset_flow_flutter/services/local_attachment_service.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('native SQLite3MC database is encrypted and readable', (tester) async {
    final localDatabase = LocalDatabase.instance;
    expect(localDatabase.encryptionEnabled, isTrue);

    final db = await localDatabase.database;
    final cipher = await db.rawQuery('PRAGMA cipher');
    expect(cipher, isNotEmpty);

    final version = await db.rawQuery('PRAGMA user_version');
    expect(version.single.values.single, 22);

    final integrity = await db.rawQuery('PRAGMA integrity_check');
    expect(integrity.single.values.single, 'ok');
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);

    final key = await localDatabase.readEncryptionKey();
    expect(key, isNotNull);
    expect(key, matches(RegExp(r'^[0-9a-f]{64}$')));

    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('app_settings', {
      'key': 'native_encryption_smoke_test',
      'value': 'sqlite3mc-runtime-ok',
      'updated_at': now,
    });
    final saved = await db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: ['native_encryption_smoke_test'],
    );
    expect(saved.single['value'], 'sqlite3mc-runtime-ok');

    final supportDirectory = await getApplicationSupportDirectory();
    final databaseFile = File(
      p.join(supportDirectory.path, 'data', 'asset_flow.sqlite3'),
    );
    expect(await databaseFile.exists(), isTrue);
    final header = await databaseFile.openRead(0, 16).fold<List<int>>(
      <int>[],
      (bytes, chunk) => bytes..addAll(chunk),
    );
    expect(String.fromCharCodes(header), isNot(startsWith('SQLite format 3')));

    // Exercise the real local attachment vault on both Android and iOS,
    // not only the SQLite engine: files must be encrypted with a derived
    // per-file key and remain readable only through the authenticated service.
    final administrator = await LocalAuthService(database: localDatabase)
        .createFirstAdministrator(
      username: 'native.encryption.smoke',
      displayName: 'Native Encryption Smoke Test',
      password: 'StrongNativeRuntimePassword-2026!',
    );
    final attachmentService = LocalAttachmentService(
      database: localDatabase,
      supportDirectoryProvider: () async => supportDirectory,
    );
    final clearAttachment = utf8.encode(
      'Asset Flow native attachment encryption verification marker',
    );
    const attachmentId = 'a4dc8e83-9a18-45ee-9c88-98f7b86542d1';
    final attachment = await attachmentService.importBytes(
      id: attachmentId,
      entityType: 'device',
      entityId: 'native-encryption-smoke-device',
      originalName: 'encryption-probe.txt',
      mimeType: 'text/plain',
      bytes: clearAttachment,
      expectedSha256: sha256.convert(clearAttachment).toString(),
      actorId: administrator.id,
      actorUsername: administrator.username,
    );
    final storedAttachment = await File(attachment.path).readAsBytes();
    expect(LocalAttachmentCrypto.isEncrypted(storedAttachment), isTrue);
    expect(
      String.fromCharCodes(storedAttachment),
      isNot(contains('Asset Flow native attachment encryption verification marker')),
    );
    final restoredAttachment = await attachmentService.readBytes(
      attachment,
      actorId: administrator.id,
      actorUsername: administrator.username,
    );
    expect(restoredAttachment, clearAttachment);
  });
}

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:asset_flow_flutter/services/local_attachment_crypto.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_backup_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_database_key_store.dart';

class _MemorySecureKeyValueStore implements SecureKeyValueStore {
  final Map<String, String> _values = {};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late LocalDatabase database;
  late _MemorySecureKeyValueStore secureStore;
  late LocalUser administrator;
  late LocalBackupService backup;
  List<int>? backupBytes;

  const backupPassword = 'End-to-End-Backup-Passphrase-2026';

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    root = await Directory.systemTemp.createTemp('asset_flow_backup_e2e_');
    final dataDirectory = Directory(p.join(root.path, 'data'));
    await dataDirectory.create(recursive: true);
    secureStore = _MemorySecureKeyValueStore();
    database = LocalDatabase.forTesting(
      p.join(dataDirectory.path, 'asset_flow.sqlite3'),
      enableEncryption: true,
      keyStore: LocalDatabaseKeyStore(storage: secureStore),
    );
    administrator = await LocalAuthService(database: database)
        .createFirstAdministrator(
      username: 'backup.e2e.admin',
      displayName: 'Backup E2E Administrator',
      password: 'Administrator-Password-2026',
    );

    backup = LocalBackupService(
      database: database,
      supportDirectoryProvider: () async => root,
      migrateAttachments: () async {},
      saveFile: ({required fileName, required bytes}) async {
        backupBytes = List<int>.from(bytes);
        final output = File(p.join(root.path, fileName));
        await output.writeAsBytes(bytes, flush: true);
        return output.path;
      },
      pickFile: () async =>
          backupBytes == null ? null : List<int>.from(backupBytes!),
    );
  });

  tearDown(() async {
    await database.close();
    if (await root.exists()) await root.delete(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  });

  test('exports and restores SQLite records and indexed attachments end-to-end',
      () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('devices', {
      'id': 'device-before-backup',
      'name': 'Original workstation',
      'created_at': now,
      'updated_at': now,
    });

    final attachment = <int>[10, 20, 30, 40, 50, 60];
    final databaseKey = await database.readEncryptionKey();
    expect(databaseKey, isNotNull);
    final relativeAttachment = 'attachments/devices/device-before-backup/manual.bin';
    final attachmentFile = File(p.join(root.path, relativeAttachment));
    await attachmentFile.parent.create(recursive: true);
    final encryptedAttachment = await LocalAttachmentCrypto.encrypt(
      attachment,
      databaseKey: databaseKey!,
    );
    await attachmentFile.writeAsBytes(encryptedAttachment, flush: true);
    await db.insert('attachments', {
      'id': 'attachment-before-backup',
      'entity_type': 'device',
      'entity_id': 'device-before-backup',
      'original_name': 'manual.bin',
      'relative_path': relativeAttachment,
      'mime_type': 'application/octet-stream',
      'size_bytes': attachment.length,
      'sha256': sha256.convert(attachment).toString(),
      'created_at': now,
    });

    final savedPath = await backup.exportDatabase(
      password: backupPassword,
      actorId: administrator.id,
      actorUsername: administrator.username,
    );
    expect(savedPath, isNotNull);
    expect(backupBytes, isNotNull);
    expect(await File(savedPath!).exists(), isTrue);

    // Create post-snapshot changes. A successful restore must replace them
    // with the exact records and attachment bytes from the saved snapshot.
    final reopened = await database.database;
    await reopened.insert('devices', {
      'id': 'device-after-backup',
      'name': 'Must disappear after restore',
      'created_at': now,
      'updated_at': now,
    });
    final changedAttachment = await LocalAttachmentCrypto.encrypt(
      [99, 98, 97],
      databaseKey: databaseKey,
    );
    await attachmentFile.writeAsBytes(changedAttachment, flush: true);

    await expectLater(
      backup.restoreDatabase(
        password: 'Incorrect-Backup-Passphrase-2026',
        actorId: administrator.id,
        actorUsername: administrator.username,
      ),
      throwsA(isA<FormatException>()),
    );
    final afterRejectedRestore = await database.database;
    expect(
      await afterRejectedRestore.query(
        'devices',
        where: 'id = ?',
        whereArgs: ['device-after-backup'],
      ),
      hasLength(1),
    );

    // Simulate restoring this portable backup on a machine whose secure
    // store currently has a different database key. The imported key must be
    // staged and promoted only after the restored database is opened.
    await secureStore.write(
      LocalDatabaseKeyStore.activeKeyName,
      List.filled(32, 'ee').join(),
    );

    expect(
      await backup.restoreDatabase(
        password: backupPassword,
        actorId: administrator.id,
        actorUsername: administrator.username,
      ),
      isTrue,
    );

    final restored = await database.database;
    expect(await database.readEncryptionKey(), databaseKey);
    expect(await secureStore.read(LocalDatabaseKeyStore.pendingKeyName), isNull);
    final restoredDevices = await restored.query('devices', orderBy: 'id');
    expect(
      restoredDevices.map((row) => row['id']).toList(),
      ['device-before-backup'],
    );
    final restoredAttachment = File(p.join(root.path, relativeAttachment));
    final restoredStoredBytes = await restoredAttachment.readAsBytes();
    expect(LocalAttachmentCrypto.isEncrypted(restoredStoredBytes), isTrue);
    expect(
      await LocalAttachmentCrypto.decrypt(
        restoredStoredBytes,
        databaseKey: (await database.readEncryptionKey())!,
      ),
      attachment,
    );
    final attachmentRows = await restored.query(
      'attachments',
      where: 'id = ?',
      whereArgs: ['attachment-before-backup'],
    );
    expect(attachmentRows, hasLength(1));
  });

  test('cancelled restore leaves the live database untouched', () async {
    backupBytes = null;
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('devices', {
      'id': 'device-cancel-restore',
      'name': 'Keep this device',
      'created_at': now,
      'updated_at': now,
    });

    expect(
      await backup.restoreDatabase(
        actorId: administrator.id,
        actorUsername: administrator.username,
      ),
      isFalse,
    );
    final rows = await (await database.database).query('devices');
    expect(rows.map((row) => row['id']), ['device-cancel-restore']);
  });
}

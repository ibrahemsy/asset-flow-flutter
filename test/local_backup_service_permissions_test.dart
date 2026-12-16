import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_backup_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';

void main() {
  late Directory temp;
  late LocalDatabase database;
  late LocalUser technician;
  late LocalUser viewer;
  late LocalBackupService backup;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('asset_flow_backup_permissions_');
    database = LocalDatabase.forTesting('${temp.path}/backup.sqlite3');
    final auth = LocalAuthService(database: database);
    final admin = await auth.createFirstAdministrator(
      username: 'backup.admin',
      displayName: 'مدير النسخ',
      password: 'BackupAdmin123!',
    );
    technician = await auth.createUser(
      username: 'backup.tech',
      displayName: 'فني النسخ',
      password: 'BackupTech123!',
      role: 'technician',
      actingAdministratorId: admin.id,
    );
    viewer = await auth.createUser(
      username: 'backup.viewer',
      displayName: 'مشاهد النسخ',
      password: 'BackupViewer123!',
      role: 'viewer',
      actingAdministratorId: admin.id,
    );
    backup = LocalBackupService(database: database);
  });

  tearDown(() async {
    await database.close();
    await temp.delete(recursive: true);
  });

  test('only an active director can start backup export', () async {
    await expectLater(
      backup.exportDatabase(
        password: 'Strong-Backup-Passphrase-2026',
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      backup.exportDatabase(
        password: 'Strong-Backup-Passphrase-2026',
        actorId: viewer.id,
        actorUsername: viewer.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      backup.exportDatabase(
        password: 'Strong-Backup-Passphrase-2026',
        actorId: technician.id,
        actorUsername: 'forged.username',
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('only an active director can start database restore', () async {
    await expectLater(
      backup.restoreDatabase(
        password: 'Strong-Backup-Passphrase-2026',
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      backup.restoreDatabase(
        password: 'Strong-Backup-Passphrase-2026',
        actorId: viewer.id,
        actorUsername: viewer.username,
      ),
      throwsA(isA<StateError>()),
    );
  });
}

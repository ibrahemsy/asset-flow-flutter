import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late LocalDatabase database;
  late LocalAuthService auth;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('asset_flow_local_auth_');
    database = LocalDatabase.forTesting('${tempDirectory.path}/test.sqlite3');
    auth = LocalAuthService(database: database);
  });

  tearDown(() async {
    await database.close();
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  test('backup password recovers administrator access without deleting local data', () async {
    final admin = await auth.createFirstAdministrator(
      username: 'recover.admin',
      displayName: 'Recovery Administrator',
      password: 'Primary-Password-123',
      backupPassword: 'Unique-Backup-Password-2026',
    );
    final db = await database.database;
    await db.insert('devices', {
      'id': 'device-preserve-1',
      'name': 'Preserved Laptop',
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });

    await expectLater(
      auth.recoverAdministratorPassword(
        username: admin.username,
        backupPassword: 'Wrong-Backup-Password-2026',
        newPassword: 'New-Primary-Password-456',
      ),
      throwsA(isA<StateError>()),
    );
    final recovered = await auth.recoverAdministratorPassword(
      username: admin.username,
      backupPassword: 'Unique-Backup-Password-2026',
      newPassword: 'New-Primary-Password-456',
    );

    expect(recovered.id, admin.id);
    expect(await auth.signIn(admin.username, 'Primary-Password-123'), isNull);
    expect(await auth.signIn(admin.username, 'New-Primary-Password-456'), isNotNull);
    final preserved = await db.query('devices', where: 'id = ?', whereArgs: ['device-preserve-1']);
    expect(preserved, hasLength(1));
    final audit = await db.query('audit_logs',
        where: 'action = ? AND entity_id = ?',
        whereArgs: ['recover_administrator_password', admin.id]);
    expect(audit, hasLength(1));
  });

  test('backup password cannot bypass an active account lockout', () async {
    final admin = await auth.createFirstAdministrator(
      username: 'locked.recovery',
      displayName: 'Locked Recovery',
      password: 'Primary-Password-123',
      backupPassword: 'Unique-Backup-Password-2026',
    );
    final db = await database.database;
    final lockedUntil = DateTime.now().toUtc().add(const Duration(minutes: 15));
    await db.update(
      'app_users',
      {
        'failed_login_attempts': 5,
        'locked_until': lockedUntil.toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [admin.id],
    );
    final before = (await db.query(
      'app_users',
      columns: ['password_hash', 'password_salt', 'failed_login_attempts', 'locked_until'],
      where: 'id = ?',
      whereArgs: [admin.id],
    )).single;

    await expectLater(
      auth.recoverAdministratorPassword(
        username: admin.username,
        backupPassword: 'Unique-Backup-Password-2026',
        newPassword: 'New-Primary-Password-456',
      ),
      throwsA(isA<StateError>()),
    );

    final after = (await db.query(
      'app_users',
      columns: ['password_hash', 'password_salt', 'failed_login_attempts', 'locked_until'],
      where: 'id = ?',
      whereArgs: [admin.id],
    )).single;
    expect(after['password_hash'], before['password_hash']);
    expect(after['password_salt'], before['password_salt']);
    expect(after['failed_login_attempts'], 5);
    expect(after['locked_until'], before['locked_until']);
  });

  test('backup password is stored as a salted hash and must differ from login password', () async {
    final admin = await auth.createFirstAdministrator(
      username: 'backup.secure',
      displayName: 'Backup Secure',
      password: 'Primary-Password-123',
      backupPassword: 'Distinct-Backup-Password-2026',
    );
    expect(await auth.hasBackupPassword(admin.id), isTrue);
    final rows = await (await database.database).query('local_password_recovery',
        where: 'user_id = ?', whereArgs: [admin.id]);
    expect(rows.single['password_hash'], isNot('Distinct-Backup-Password-2026'));
    expect(rows.single['password_salt'], isNot('Distinct-Backup-Password-2026'));
    await expectLater(
      auth.createFirstAdministrator(
        username: 'not.used',
        displayName: 'Not Used',
        password: 'Primary-Password-123',
        backupPassword: 'Primary-Password-123',
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('first administrator can be created only once', () async {
    expect(await auth.hasAnyUser(), isFalse);
    final admin = await auth.createFirstAdministrator(
      username: 'local.admin',
      displayName: 'Local Administrator',
      password: 'Correct-Horse-9',
    );

    expect(admin.isAdministrator, isTrue);
    expect(await auth.hasAnyUser(), isTrue);
    await expectLater(
      auth.createFirstAdministrator(
        username: 'second.admin',
        displayName: 'Second Administrator',
        password: 'Another-Password-9',
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('local login accepts correct password and rejects wrong password', () async {
    await auth.createFirstAdministrator(
      username: 'offline.admin',
      displayName: 'Offline Administrator',
      password: 'Strong-Password-123',
    );

    final valid = await auth.signIn('OFFLINE.ADMIN', 'Strong-Password-123');
    final invalid = await auth.signIn('offline.admin', 'incorrect-password');

    expect(valid, isNotNull);
    expect(valid!.role, 'director');
    expect(invalid, isNull);
  });


  test('password changes are atomic, verified, and written to the audit log', () async {
    final admin = await auth.createFirstAdministrator(
      username: 'audit.admin',
      displayName: 'Audit Administrator',
      password: 'Original-Password-123',
    );

    await expectLater(
      auth.changePassword(
        userId: admin.id,
        currentPassword: 'incorrect-password',
        newPassword: 'Replacement-Password-456',
      ),
      throwsA(isA<StateError>()),
    );

    final before = await (await database.database).query(
      'audit_logs',
      where: 'action = ?',
      whereArgs: ['change_password'],
    );
    expect(before, isEmpty);

    await auth.changePassword(
      userId: admin.id,
      currentPassword: 'Original-Password-123',
      newPassword: 'Replacement-Password-456',
    );

    expect(await auth.signIn('audit.admin', 'Original-Password-123'), isNull);
    expect(await auth.signIn('audit.admin', 'Replacement-Password-456'), isNotNull);

    final after = await (await database.database).query(
      'audit_logs',
      where: 'action = ? AND entity_id = ?',
      whereArgs: ['change_password', admin.id],
    );
    expect(after, hasLength(1));
  });


  test('five failed sign-ins lock the account and administrator reset restores access', () async {
    final admin = await auth.createFirstAdministrator(
      username: 'lockout.admin',
      displayName: 'Lockout Administrator',
      password: 'Original-Password-123',
    );

    for (var attempt = 0; attempt < 5; attempt++) {
      expect(await auth.signIn('lockout.admin', 'incorrect-password'), isNull);
    }
    // Even the correct password is rejected while the account is locked.
    expect(await auth.signIn('lockout.admin', 'Original-Password-123'), isNull);

    var rows = await (await database.database).query(
      'app_users',
      where: 'id = ?',
      whereArgs: [admin.id],
    );
    expect(rows.single['failed_login_attempts'], 5);
    expect(DateTime.parse(rows.single['locked_until'] as String).isAfter(DateTime.now().toUtc()), isTrue);

    await auth.resetUserPassword(
      actingAdministratorId: admin.id,
      targetUserId: admin.id,
      newPassword: 'Recovered-Password-456',
    );
    rows = await (await database.database).query(
      'app_users',
      where: 'id = ?',
      whereArgs: [admin.id],
    );
    expect(rows.single['failed_login_attempts'], 0);
    expect(rows.single['locked_until'], isNull);
    expect(await auth.signIn('lockout.admin', 'Recovered-Password-456'), isNotNull);
  });

  test('administrator password reset requires a change at next login', () async {
    final admin = await auth.createFirstAdministrator(
      username: 'reset.admin',
      displayName: 'Reset Administrator',
      password: 'Original-Password-123',
    );
    final user = await auth.createUser(
      username: 'reset.target',
      displayName: 'Reset Target',
      password: 'Initial-Password-123',
      role: 'technician',
      actingAdministratorId: admin.id,
    );

    await auth.resetUserPassword(
      actingAdministratorId: admin.id,
      targetUserId: user.id,
      newPassword: 'Temporary-Password-456',
    );
    final signedIn = await auth.signIn('reset.target', 'Temporary-Password-456');
    expect(signedIn, isNotNull);
    expect(signedIn!.mustChangePassword, isTrue);
    expect((await auth.listUsers(actingAdministratorId: admin.id)).singleWhere((u) => u.id == user.id).mustChangePassword, isTrue);

    await auth.changePassword(
      userId: user.id,
      currentPassword: 'Temporary-Password-456',
      newPassword: 'Permanent-Password-789',
    );
    final changed = await auth.signIn('reset.target', 'Permanent-Password-789');
    expect(changed, isNotNull);
    expect(changed!.mustChangePassword, isFalse);
  });

  test('user listing requires an active administrator', () async {
    final admin = await auth.createFirstAdministrator(
      username: 'list.admin',
      displayName: 'List Administrator',
      password: 'Administrator-Password-123',
    );
    final technician = await auth.createUser(
      username: 'list.technician',
      displayName: 'List Technician',
      password: 'Technician-Password-123',
      role: 'technician',
      actingAdministratorId: admin.id,
    );

    expect(
      await auth.listUsers(actingAdministratorId: admin.id),
      hasLength(2),
    );
    await expectLater(
      auth.listUsers(actingAdministratorId: technician.id),
      throwsA(isA<StateError>()),
    );
  });

  test('successful sign-in clears earlier failed attempts', () async {
    await auth.createFirstAdministrator(
      username: 'reset.failures',
      displayName: 'Reset Failures',
      password: 'Correct-Password-123',
    );
    for (var attempt = 0; attempt < 4; attempt++) {
      expect(await auth.signIn('reset.failures', 'incorrect-password'), isNull);
    }

    expect(await auth.signIn('reset.failures', 'Correct-Password-123'), isNotNull);
    final rows = await (await database.database).query(
      'app_users',
      where: 'username = ?',
      whereArgs: ['reset.failures'],
    );
    expect(rows.single['failed_login_attempts'], 0);
    expect(rows.single['locked_until'], isNull);
  });


  test('sign-in returns the current role and rejects inactive accounts', () async {
    final admin = await auth.createFirstAdministrator(
      username: 'role.admin',
      displayName: 'Role Administrator',
      password: 'Administrator-Password-123',
    );
    final technician = await auth.createUser(
      username: 'role.user',
      displayName: 'Role User',
      password: 'Technician-Password-123',
      role: 'technician',
      actingAdministratorId: admin.id,
    );

    await auth.setUserRole(
      actingAdministratorId: admin.id,
      targetUserId: technician.id,
      role: 'viewer',
    );
    final signedIn = await auth.signIn('role.user', 'Technician-Password-123');
    expect(signedIn, isNotNull);
    expect(signedIn!.role, 'viewer');

    await auth.setUserActive(
      actingAdministratorId: admin.id,
      targetUserId: technician.id,
      active: false,
    );
    expect(await auth.signIn('role.user', 'Technician-Password-123'), isNull);
  });

  test('passwords are not stored as plaintext', () async {
    await auth.createFirstAdministrator(
      username: 'secure.admin',
      displayName: 'Secure Administrator',
      password: 'Never-Store-This-123',
    );
    final rows = await (await database.database).query('app_users');
    expect(rows.single['password_hash'], isNot('Never-Store-This-123'));
    expect(rows.single['password_salt'], isNot('Never-Store-This-123'));
    expect(rows.single['password_hash'], isNot(rows.single['password_salt']));
    expect(rows.single['password_iterations'], 600000);
  });

  test('legacy v4 password hashes are upgraded after successful login', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final path = '${tempDirectory.path}/test.sqlite3';
    final legacyDb = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 4,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE app_users (
              id TEXT PRIMARY KEY,
              username TEXT NOT NULL COLLATE NOCASE UNIQUE,
              display_name TEXT NOT NULL,
              password_hash TEXT NOT NULL,
              password_salt TEXT NOT NULL,
              role TEXT NOT NULL,
              is_active INTEGER NOT NULL DEFAULT 1,
              must_change_password INTEGER NOT NULL DEFAULT 0,
              failed_login_attempts INTEGER NOT NULL DEFAULT 0,
              locked_until TEXT,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
          await db.insert('app_users', {
            'id': 'legacy-user',
            'username': 'legacy.admin',
            'display_name': 'Legacy Administrator',
            'password_hash': 'VrPvgeaHoi7o2o4kiCjPBce/KF9xsOpgt8pYa9WrMjg=',
            'password_salt': 'AAECAwQFBgcICQoLDA0ODw==',
            'role': 'director',
            'is_active': 1,
            'must_change_password': 0,
            'failed_login_attempts': 0,
            'locked_until': null,
            'created_at': DateTime.now().toUtc().toIso8601String(),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          });
        },
      ),
    );
    await legacyDb.close();

    final signedIn = await auth.signIn('legacy.admin', 'Legacy-Password-123');
    expect(signedIn, isNotNull);
    final rows = await (await database.database).query(
      'app_users',
      where: 'id = ?',
      whereArgs: ['legacy-user'],
    );
    expect(rows.single['password_iterations'], 600000);
    expect(rows.single['password_hash'], isNot('VrPvgeaHoi7o2o4kiCjPBce/KF9xsOpgt8pYa9WrMjg='));
    expect(await auth.signIn('legacy.admin', 'Legacy-Password-123'), isNotNull);
  });
}

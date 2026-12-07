import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
  });
}

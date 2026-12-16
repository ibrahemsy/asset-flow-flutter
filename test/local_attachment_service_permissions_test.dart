import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_attachment_service.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temporaryDirectory;
  late LocalDatabase database;
  late LocalAuthService auth;
  late LocalUser director;
  late LocalUser technician;
  late LocalUser viewer;
  late LocalAttachmentService attachments;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('asset_flow_attachment_roles_');
    database = LocalDatabase.forTesting(
      '${temporaryDirectory.path}/attachments.sqlite3',
    );
    auth = LocalAuthService(database: database);
    attachments = LocalAttachmentService(database: database);
    director = await auth.createFirstAdministrator(
      username: 'attachment.director',
      displayName: 'Attachment Director',
      password: 'Director-Password-123',
    );
    technician = await auth.createUser(
      username: 'attachment.technician',
      displayName: 'Attachment Technician',
      password: 'Technician-Password-123',
      role: 'technician',
      actingAdministratorId: director.id,
    );
    viewer = await auth.createUser(
      username: 'attachment.viewer',
      displayName: 'Attachment Viewer',
      password: 'Viewer-Password-123',
      role: 'viewer',
      actingAdministratorId: director.id,
    );
  });

  tearDown(() async {
    await database.close();
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('viewer cannot add or delete local attachments through the service',
      () async {
    await expectLater(
      attachments.addFiles(
        entityType: 'device',
        entityId: 'device-1',
        actorId: viewer.id,
        actorUsername: viewer.username,
      ),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      attachments.delete(
        'attachment-1',
        actorId: viewer.id,
        actorUsername: viewer.username,
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('inactive technician cannot mutate local attachments', () async {
    await auth.setUserActive(
      actingAdministratorId: director.id,
      targetUserId: technician.id,
      active: false,
    );

    await expectLater(
      attachments.addFiles(
        entityType: 'device',
        entityId: 'device-1',
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      attachments.delete(
        'attachment-1',
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
  });
}

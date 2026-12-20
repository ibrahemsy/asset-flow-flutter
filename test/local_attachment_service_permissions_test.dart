import 'dart:io';

import 'package:crypto/crypto.dart';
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
    attachments = LocalAttachmentService(
      database: database,
      supportDirectoryProvider: () async => temporaryDirectory,
    );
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

  test('verified central bytes repair a missing or corrupted local attachment', () async {
    final bytes = List<int>.generate(128, (index) => (index * 13) % 256);
    final digest = sha256.convert(bytes).toString();
    const attachmentId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';

    final imported = await attachments.importBytes(
      id: attachmentId,
      entityType: 'device',
      entityId: 'device-repair-test',
      originalName: 'repair.bin',
      mimeType: 'application/octet-stream',
      bytes: bytes,
      expectedSha256: digest,
      actorId: director.id,
      actorUsername: director.username,
    );
    expect(await File(imported.path).exists(), isTrue);

    // A metadata row whose file was removed must be recoverable from the
    // central copy without creating a duplicate attachment record.
    await File(imported.path).delete();
    final restoredMissing = await attachments.importBytes(
      id: attachmentId,
      entityType: 'device',
      entityId: 'device-repair-test',
      originalName: 'repair.bin',
      mimeType: 'application/octet-stream',
      bytes: bytes,
      expectedSha256: digest,
      actorId: director.id,
      actorUsername: director.username,
    );
    expect(await attachments.readBytes(
      restoredMissing,
      actorId: director.id,
      actorUsername: director.username,
    ), bytes);

    // A same-ID file whose contents were corrupted is also replaced only
    // after the downloaded bytes pass the server SHA-256 check.
    await File(restoredMissing.path).writeAsBytes([1, 2, 3, 4], flush: true);
    final restoredCorrupt = await attachments.importBytes(
      id: attachmentId,
      entityType: 'device',
      entityId: 'device-repair-test',
      originalName: 'repair.bin',
      mimeType: 'application/octet-stream',
      bytes: bytes,
      expectedSha256: digest,
      actorId: director.id,
      actorUsername: director.username,
    );
    expect(await attachments.readBytes(
      restoredCorrupt,
      actorId: director.id,
      actorUsername: director.username,
    ), bytes);

    final db = await database.database;
    expect(
      await db.query('attachments', where: 'id = ?', whereArgs: [attachmentId]),
      hasLength(1),
    );
    await expectLater(
      attachments.importBytes(
        id: attachmentId,
        entityType: 'device',
        entityId: 'device-repair-test',
        originalName: 'repair.bin',
        mimeType: 'application/octet-stream',
        bytes: bytes,
        expectedSha256: List.filled(64, '0').join(),
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('local deletion persists a durable tombstone for central replay', () async {
    final bytes = <int>[10, 20, 30, 40];
    final digest = sha256.convert(bytes).toString();
    const attachmentId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

    final item = await attachments.importBytes(
      id: attachmentId,
      entityType: 'device',
      entityId: 'device-delete-test',
      originalName: 'delete-me.bin',
      mimeType: 'application/octet-stream',
      bytes: bytes,
      expectedSha256: digest,
      actorId: director.id,
      actorUsername: director.username,
    );

    await attachments.delete(
      attachmentId,
      actorId: director.id,
      actorUsername: director.username,
    );
    await attachments.delete(
      attachmentId,
      actorId: director.id,
      actorUsername: director.username,
    );

    final db = await database.database;
    expect(
      await db.query('attachments', where: 'id = ?', whereArgs: [attachmentId]),
      isEmpty,
    );
    final tombstones = await db.query(
      'attachment_deletion_outbox',
      where: 'attachment_id = ?',
      whereArgs: [attachmentId],
    );
    expect(tombstones, hasLength(1));
    expect(tombstones.single['entity_type'], 'device');
    expect(tombstones.single['entity_id'], 'device-delete-test');
    expect(tombstones.single['original_name'], 'delete-me.bin');
    expect(tombstones.single['sha256'], digest);
    expect(tombstones.single['actor_id'], director.id);
    expect(tombstones.single['actor_username'], director.username);
    expect(await File(item.path).exists(), isFalse);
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

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_approval_service.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late LocalDatabase database;
  late LocalAuthService auth;
  late LocalApprovalService approvals;
  late LocalUser admin;
  late LocalUser technician;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('asset_flow_approvals_');
    database = LocalDatabase.forTesting('${temp.path}/approvals.sqlite3');
    auth = LocalAuthService(database: database);
    approvals = LocalApprovalService(database: database);
    admin = await auth.createFirstAdministrator(
      username: 'approval.admin',
      displayName: 'Approval Admin',
      password: 'Admin-Password-123',
    );
    technician = await auth.createUser(
      username: 'approval.tech',
      displayName: 'Approval Technician',
      password: 'Tech-Password-1234',
      role: 'technician',
      actingAdministratorId: admin.id,
    );
  });

  tearDown(() async {
    await database.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('technician request is applied atomically when director approves', () async {
    final id = await approvals.submit(
      actorId: technician.id,
      actorUsername: technician.username,
      table: 'devices',
      action: 'upsert',
      entityId: 'approval-device',
      values: {'name': 'Approved laptop', 'status': 'متاح', 'data_json': '{}'},
      details: 'إضافة حاسوب محمول',
    );

    final db = await database.database;
    expect(await db.query('devices', where: 'id = ?', whereArgs: ['approval-device']), isEmpty);
    await approvals.review(
      requestId: id,
      administratorId: admin.id,
      administratorUsername: admin.username,
      approve: true,
    );

    final device = await db.query('devices', where: 'id = ?', whereArgs: ['approval-device']);
    expect(device.single['name'], 'Approved laptop');
    final request = await db.query('pending_requests', where: 'id = ?', whereArgs: [id]);
    expect(request.single['status'], 'approved');
    expect(request.single['reviewed_by'], admin.id);
  });

  test('rejected request does not mutate the target record', () async {
    final id = await approvals.submit(
      actorId: technician.id,
      actorUsername: technician.username,
      table: 'devices',
      action: 'upsert',
      entityId: 'rejected-device',
      values: {'name': 'Rejected laptop', 'status': 'متاح', 'data_json': '{}'},
    );
    await approvals.review(
      requestId: id,
      administratorId: admin.id,
      administratorUsername: admin.username,
      approve: false,
      reason: 'البيانات غير مكتملة',
    );
    final db = await database.database;
    expect(await db.query('devices', where: 'id = ?', whereArgs: ['rejected-device']), isEmpty);
    expect((await db.query('pending_requests', where: 'id = ?', whereArgs: [id])).single['status'], 'rejected');
  });

  test('technician cannot review a request', () async {
    final id = await approvals.submit(
      actorId: technician.id,
      actorUsername: technician.username,
      table: 'devices',
      action: 'upsert',
      entityId: 'restricted-device',
      values: {'name': 'Restricted laptop', 'status': 'متاح', 'data_json': '{}'},
    );
    await expectLater(
      approvals.review(
        requestId: id,
        administratorId: technician.id,
        administratorUsername: technician.username,
        approve: true,
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('required values are validated before request creation', () async {
    await expectLater(
      approvals.submit(
        actorId: technician.id,
        actorUsername: technician.username,
        table: 'devices',
        action: 'upsert',
        entityId: 'missing-name',
        values: {'status': 'متاح'},
      ),
      throwsArgumentError,
    );
  });

  test('director revalidates stored payload before applying it', () async {
    final id = await approvals.submit(
      actorId: technician.id,
      actorUsername: technician.username,
      table: 'devices',
      action: 'upsert',
      entityId: 'tampered-device',
      values: {'name': 'Safe device', 'status': 'متاح'},
    );
    final db = await database.database;
    await db.update(
      'pending_requests',
      {'data_json': '{"action":"upsert","table":"devices","values":{"role":"director"}}'},
      where: 'id = ?',
      whereArgs: [id],
    );
    await expectLater(
      approvals.review(
        requestId: id,
        administratorId: admin.id,
        administratorUsername: admin.username,
        approve: true,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await db.query('devices', where: 'id = ?', whereArgs: ['tampered-device']), isEmpty);
    expect((await db.query('pending_requests', where: 'id = ?', whereArgs: [id])).single['status'], 'pending');
  });

  test('approved deletion removes only the requested record', () async {
    final db = await database.database;
    await db.insert('devices', {
      'id': 'delete-me',
      'name': 'Device to delete',
      'status': 'متاح',
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    final id = await approvals.submit(
      actorId: technician.id,
      actorUsername: technician.username,
      table: 'devices',
      action: 'delete',
      entityId: 'delete-me',
    );
    await approvals.review(
      requestId: id,
      administratorId: admin.id,
      administratorUsername: admin.username,
      approve: true,
    );
    expect(await db.query('devices', where: 'id = ?', whereArgs: ['delete-me']), isEmpty);
  });

  test('manual movement history requests are rejected', () async {
    await expectLater(
      approvals.submit(
        actorId: technician.id,
        actorUsername: technician.username,
        table: 'movements',
        action: 'upsert',
        entityId: 'forged-movement',
        values: {'type': 'handover', 'date': DateTime.now().toUtc().toIso8601String()},
      ),
      throwsArgumentError,
    );
  });

  test('unsafe table and columns are rejected', () async {
    await expectLater(
      approvals.submit(
        actorId: technician.id,
        actorUsername: technician.username,
        table: 'app_users',
        action: 'upsert',
        entityId: 'target',
        values: {'role': 'director'},
      ),
      throwsArgumentError,
    );
    await expectLater(
      approvals.submit(
        actorId: technician.id,
        actorUsername: technician.username,
        table: 'devices',
        action: 'upsert',
        entityId: 'target',
        values: {'role': 'director'},
      ),
      throwsArgumentError,
    );
  });
  test('approved deletion fails closed for a non-available device with no assignee', () async {
    final db = await database.database;
    await db.insert('devices', {
      'id': 'legacy-custody-device',
      'name': 'Legacy custody device',
      'status': 'بعهدة موظف',
      'assigned_employee': null,
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    final id = await approvals.submit(
      actorId: technician.id,
      actorUsername: technician.username,
      table: 'devices',
      action: 'delete',
      entityId: 'legacy-custody-device',
    );

    await expectLater(
      approvals.review(
        requestId: id,
        administratorId: admin.id,
        administratorUsername: admin.username,
        approve: true,
      ),
      throwsA(isA<StateError>()),
    );

    expect(
      await db.query('devices', where: 'id = ?', whereArgs: ['legacy-custody-device']),
      isNotEmpty,
    );
    expect(
      (await db.query('pending_requests', where: 'id = ?', whereArgs: [id])).single['status'],
      'pending',
    );
  });
}
